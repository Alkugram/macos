import Foundation
import ImageIO
import CoreGraphics
import SwiftSignalKit
import TelegramCore

/// AlkuGram: market prices and the backdrop colour of a collectible gift. Ported from the iOS app
/// (GiftViewScreen/AlkuGramGiftMarket.swift, build 328); the sheet's rows are in StarsUI's StarGiftNftLoomLibrary.
///
/// Portals and MRKT answer the way their own mini apps do. AlkuGram does not open those apps on screen: it asks
/// Telegram for the main web view (`messages.requestMainWebView`, the same call that fetches the toncenter key from
/// @tonapibot) and uses the signed `tgWebAppData` from that URL. Portals takes it as `Authorization: tma …`. MRKT
/// exchanges it at `POST /auth` and then wants that token together with the cookie and the page origin Telegram
/// returned. The estimate ("Value") is `alkuGramValuate`: both markets' sales (Portals' `/market/actions/`, MRKT's
/// `/feed`) and Portals' listings. A listed gift's price comes from whichever market holds it. Prices are TON. Off unless Settings ▸ AlkuGram ▸ "Цены с маркетов" (`giftMarketPrices`) is on.
public struct AlkuGramGiftBackdropColors: Equatable {
    public var center: UInt32
    public var edge: UInt32
}

public struct AlkuGramGiftMarketInfo: Equatable {
    /// Cheapest listing of this model in the collection (the lower of Portals and MRKT).
    public var modelFloor: Double?
    /// Cheapest listing with this backdrop in the collection.
    public var backdropFloor: Double?
    /// Cheapest other listing with both this model and this backdrop (Portals).
    public var modelBackdropFloor: Double?
    /// This very gift's price, when it is listed on Portals or MRKT; `listedMarket` says where.
    public var listedPrice: Double?
    public var listedMarket: AlkuGramGiftMarketplace?
    /// What the gift would sell for, from both markets' sales and Portals' listings (`alkuGramValuate`).
    public var valuation: AlkuGramGiftValuation?
    /// Median and count of the last 7 days' sales on Portals and MRKT the estimate leans on: gifts with this backdrop
    /// when the backdrop carries a premium, gifts of this model otherwise. `salesAreOfBackdrop` says which.
    public var salesMedian: Double?
    public var salesCount: Int = 0
    public var salesAreOfBackdrop: Bool = false
    /// The coin's price in USD now (KuCoin `GRAM-USDT`).
    public var usdRate: Double?
    /// Cheapest gift of the collection, any model.
    public var collectionFloor: Double?
    /// Backdrop colours from MRKT (center and edge), the same RGB the gift card paints.
    public var backdropColors: AlkuGramGiftBackdropColors?
    /// The market whose listing gave `modelFloor` (the cheaper one when both have the model).
    public var modelFloorMarket: AlkuGramGiftMarketplace?
    /// Portals' id of the collection, for its deep link.
    public var portalsCollectionId: String?

    /// The market to open from the gift sheet: where this very gift is listed, else where its model is cheapest,
    /// Portals when neither is known. A gift on sale on MRKT opens MRKT even when the model is cheaper on Portals.
    public var marketToOpen: AlkuGramGiftMarketplace {
        return self.listedMarket ?? self.modelFloorMarket ?? .portals
    }

    /// Deep link into that market. Portals opens the gift's collection (`startapp=collection-<id>`, the only
    /// filter its links carry); MRKT's links name a single listing or nothing, so it opens on its main screen.
    public var marketUrl: String {
        return alkuGramMarketUrl(self.marketToOpen, portalsCollectionId: self.portalsCollectionId)
    }

    /// What the gift would fetch: the valuation, else the higher of the two floors.
    public var estimate: Double? {
        if let valuation {
            return valuation.value
        }
        switch (self.modelFloor, self.backdropFloor) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    public var isEmpty: Bool {
        return self.modelFloor == nil && self.backdropFloor == nil && self.modelBackdropFloor == nil && self.listedPrice == nil && self.valuation == nil && self.collectionFloor == nil && self.backdropColors == nil
    }
}

/// AlkuGram: a gift's estimated sale price. Calibrated on Portals sales of December 2026 (7188 with a Black backdrop,
/// 2409 with Onyx Black): a gift of an ordinary model sells at the median of the backdrop's recent sales (5 % median
/// error); a model's premium carries over as `max(1, modelFloor / collectionFloor / 1.25)`, since model floors are
/// asks and sit about a quarter above sales; an achromatic model on Black sold 1.67 times above that (1.3 on Onyx
/// Black). The error grows with the model's rarity (10 % up to 1.5x, 32 % up to 2x, 60 % above), hence the range.
public struct AlkuGramGiftValuation: Equatable {
    public var value: Double
    /// Set when the estimate is uncertain enough to show (a rare model, a monochrome, or no sales to lean on).
    public var range: ClosedRange<Double>?
    public var lowConfidence: Bool
}

struct AlkuGramGiftSale {
    var price: Double
    var timestamp: Double
    var number: Int
    var model: String?
    var backdrop: String?
}

/// How much of a model's premium over the collection floor shows up in sale prices.
func alkuGramModelPremium(modelFloor: Double?, collectionFloor: Double) -> Double {
    guard let modelFloor, collectionFloor > 0.0 else {
        return 1.0
    }
    return min(4.0, max(1.0, modelFloor / collectionFloor / 1.25))
}

private func alkuGramMedian(_ values: [Double]) -> Double? {
    guard !values.isEmpty else {
        return nil
    }
    let sorted = values.sorted()
    if sorted.count % 2 == 1 {
        return sorted[sorted.count / 2]
    }
    return (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2.0
}

/// - `backdropAsk`, `comboAsk`: the cheapest other listing with this backdrop / with this model and backdrop.
/// - `backdropSales`: latest sales with this backdrop in the collection; `comboSales`: of this model and backdrop;
///   `modelSales`: of this model. Newest first.
/// - `modelFloors`: every model's floor in the collection, to bring a backdrop sale of a rare model down to the
///   ordinary one's price.
func alkuGramValuate(collectionFloor: Double?, modelFloor: Double?, backdrop: String?, backdropAsk: Double?, comboAsk: Double?, backdropSales: [AlkuGramGiftSale], comboSales: [AlkuGramGiftSale], modelSales: [AlkuGramGiftSale], modelFloors: [String: Double], monochrome: Bool, now: Double) -> AlkuGramGiftValuation? {
    guard let floor = collectionFloor ?? modelFloor ?? backdropAsk, floor > 0.0 else {
        return nil
    }
    let day = 86400.0
    let modelRatio = max(1.0, (modelFloor ?? floor) / floor)
    let premium = alkuGramModelPremium(modelFloor: modelFloor, collectionFloor: floor)
    let backdropKey = alkuGramNormalizeMarketName(backdrop ?? "")

    // The backdrop's own price: its last sales, each brought to an ordinary model.
    let recentBackdrop = backdropSales.filter { now - $0.timestamp <= 7.0 * day }.prefix(5).map { sale -> Double in
        return sale.price / alkuGramModelPremium(modelFloor: sale.model.flatMap { modelFloors[alkuGramNormalizeMarketName($0)] }, collectionFloor: floor)
    }
    var backdropBase: Double?
    var baseFromSales = false
    if recentBackdrop.count >= 3, let median = alkuGramMedian(Array(recentBackdrop)) {
        backdropBase = backdropAsk.map { min($0, median) } ?? median
        baseFromSales = true
    } else if let backdropAsk {
        backdropBase = backdropAsk * 0.95
    }

    var value: Double
    var error: Double
    var lowConfidence = false
    var monochromeApplied = false
    if let backdropBase, backdropBase / floor >= 1.3 {
        value = backdropBase * premium
        if monochrome {
            if backdropKey == "black" {
                value *= 1.5
                monochromeApplied = true
            } else if backdropKey == "onyxblack" {
                value *= 1.25
                monochromeApplied = true
            }
        }
        error = modelRatio < 1.15 ? 0.06 : (modelRatio < 1.5 ? 0.12 : (modelRatio < 2.0 ? 0.3 : 0.5))
        if monochromeApplied {
            error = max(error, 0.5)
        }
        // Earlier sales of the very combination predict the next one twice as well as the formula.
        let recentCombo = comboSales.filter { now - $0.timestamp <= 14.0 * day }.prefix(3).map { $0.price }
        if let comboMedian = alkuGramMedian(Array(recentCombo)), comboMedian > 0.0 {
            let weight = Double(recentCombo.count) / Double(recentCombo.count + 1)
            value = exp(log(value) * (1.0 - weight) + log(comboMedian) * weight)
            if recentCombo.count >= 2 {
                error = min(error, 0.15)
            }
        } else if monochromeApplied || modelRatio >= 5.0 {
            lowConfidence = true
        }
        if !baseFromSales {
            lowConfidence = true
            error = max(error, 0.15)
        }
        if let comboAsk, value > comboAsk {
            value = comboAsk
        }
    } else {
        // An ordinary backdrop: the model's floor, pulled to what the model sold for lately (a rare model's floor is
        // an ask that sales undercut by about 15 %).
        let base = modelFloor ?? floor
        value = base
        let recentModel = modelSales.filter { sale in
            let key = alkuGramNormalizeMarketName(sale.backdrop ?? "")
            return now - sale.timestamp <= 7.0 * day && key != "black" && key != "onyxblack"
        }.prefix(5).map { $0.price }
        if recentModel.count >= 3, let median = alkuGramMedian(Array(recentModel)) {
            value = max(floor, min(base, median * 1.05))
            error = modelRatio < 1.3 ? 0.05 : 0.15
        } else if modelRatio >= 1.3 {
            value = max(floor, base * 0.85)
            error = 0.3
            lowConfidence = modelRatio >= 2.0
        } else {
            error = 0.05
        }
    }
    guard value.isFinite, value > 0.0 else {
        return nil
    }
    var range: ClosedRange<Double>?
    if error >= 0.25 || lowConfidence {
        var upper = value * (1.0 + error)
        if let comboAsk, comboAsk >= value {
            upper = min(upper, comboAsk)
        }
        range = (value / (1.0 + error)) ... max(upper, value)
    }
    return AlkuGramGiftValuation(value: value, range: range, lowConfidence: lowConfidence)
}

public enum AlkuGramGiftMarketplace: Equatable {
    case portals
    case mrkt

    public var title: String {
        switch self {
        case .portals: return "Portals"
        case .mrkt: return "MRKT"
        }
    }
}

public func alkuGramMarketUrl(_ market: AlkuGramGiftMarketplace, portalsCollectionId: String?) -> String {
    switch market {
    case .portals:
        if let portalsCollectionId, !portalsCollectionId.isEmpty {
            return "https://t.me/portals?startapp=collection-\(portalsCollectionId)"
        }
        return "https://t.me/portals?startapp"
    case .mrkt:
        return "https://t.me/mrkt?startapp"
    }
}

/// "~$39.80" for a TON amount at `rate` dollars a coin.
public func alkuGramFormatUsd(_ ton: Double, rate: Double) -> String {
    let usd = ton * rate
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = Locale(identifier: "en_US")
    formatter.minimumFractionDigits = usd < 100.0 ? 2 : 0
    formatter.maximumFractionDigits = usd < 100.0 ? 2 : 0
    formatter.usesGroupingSeparator = true
    return "~$" + (formatter.string(from: NSNumber(value: usd)) ?? String(format: "%.2f", usd))
}

/// "44–58 TON".
public func alkuGramFormatTonRange(_ range: ClosedRange<Double>) -> String {
    func number(_ value: Double) -> String {
        let text = alkuGramFormatTon(value)
        return String(text.dropLast(4))
    }
    return number(range.lowerBound) + "–" + alkuGramFormatTon(range.upperBound)
}

public func alkuGramFormatTon(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = value < 10.0 ? 2 : (value < 1000.0 ? 1 : 0)
    formatter.usesGroupingSeparator = true
    return (formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)) + " TON"
}

private struct AlkuGramMiniAppLaunch {
    var initData: String
    var origin: String?
}

private struct AlkuGramMarketCredentials {
    var portalsInitData: String?
    var portalsOrigin: String?
    var mrktToken: String?
    var mrktOrigin: String?
}

private let alkuGramPortalsApi = "https://portal-market.com/api"
private let alkuGramMrktApi = "https://api.tgmrkt.io/api/v1"
private let alkuGramMarketUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

public final class AlkuGramGiftMarket {
    public static let shared = AlkuGramGiftMarket()

    public static var isEnabled: Bool {
        return AlkuGramSettingsStore.shared.current.giftMarketPrices
    }

    private let queue = Queue(name: "AlkuGramGiftMarket")
    private let session: URLSession
    private let mrktSession: URLSession
    private var collections: (Double, [[String: Any]])?
    private var mrktCollections: (Double, [[String: Any]])?
    private var cache: [String: (Double, AlkuGramGiftMarketInfo)] = [:]
    private var lastPortalsRequest: Double = 0.0
    /// Per collection: every model's floor (10 min). Per query: sales (5 min). Per model: whether it is achromatic.
    private var modelFloorsCache: [String: (Double, [String: Double])] = [:]
    private var salesCache: [String: (Double, [AlkuGramGiftSale])] = [:]
    private var monochromeCache: [String: Bool] = [:]
    private var usdRate: (Double, Double)?
    private var lastMrktRequest: Double = 0.0
    /// Per query: MRKT's sales (5 min). `/gifts/saling` may refuse clients other than MRKT's page: after a refusal it
    /// is left alone for 10 minutes.
    private var mrktSalesCache: [String: (Double, [AlkuGramGiftSale])] = [:]
    private var mrktSalingRefusedAt: Double?

    /// Time and value. A nil value is a failed sign-in, remembered for 45 s so a down bot is not asked on every gift.
    private var portalsLaunch: (Double, AlkuGramMiniAppLaunch?)?
    private var mrktToken: (Double, (String, String?)?)?
    private var credentialsPipe: Promise<AlkuGramMarketCredentials>?
    private let credentialsLock = NSLock()

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15.0
        configuration.httpCookieStorage = nil
        self.session = URLSession(configuration: configuration)

        let mrktConfiguration = URLSessionConfiguration.ephemeral
        mrktConfiguration.timeoutIntervalForRequest = 15.0
        mrktConfiguration.httpShouldSetCookies = true
        mrktConfiguration.httpCookieAcceptPolicy = .always
        mrktConfiguration.httpCookieStorage = HTTPCookieStorage()
        self.mrktSession = URLSession(configuration: mrktConfiguration)
    }

    /// Market prices of the gift `collection` #`number` with `model` and `backdrop`. Nil when neither market knows it.
    /// The first call in a while signs in to @portals and @mrkt through their main web views; later calls reuse that.
    public func info(engine: TelegramEngine, collection: String, number: Int32, model: String?, backdrop: String?) -> Signal<AlkuGramGiftMarketInfo?, NoError> {
        let key = "\(collection)#\(number)"
        return self.cached(key)
        |> mapToSignal { cached -> Signal<AlkuGramGiftMarketInfo?, NoError> in
            if let cached {
                return .single(cached)
            }
            return self.credentials(engine: engine)
            |> mapToSignal { credentials in
                return Signal { subscriber in
                    var cancelled = false
                    let lock = NSLock()
                    self.queue.async {
                        if let (time, cached) = self.cache[key], CFAbsoluteTimeGetCurrent() - time < 120.0 {
                            subscriber.putNext(cached)
                            subscriber.putCompletion()
                            return
                        }
                        let isCancelled: () -> Bool = {
                            lock.lock()
                            defer { lock.unlock() }
                            return cancelled
                        }
                        let result = self.load(collection: collection, number: number, model: model, backdrop: backdrop, credentials: credentials, isCancelled: isCancelled)
                        if let result {
                            self.cache[key] = (CFAbsoluteTimeGetCurrent(), result)
                        }
                        subscriber.putNext(result.flatMap { $0.isEmpty ? nil : $0 })
                        subscriber.putCompletion()
                    }
                    return ActionDisposable {
                        lock.lock()
                        cancelled = true
                        lock.unlock()
                    }
                }
            }
        }
    }

    private func cached(_ key: String) -> Signal<AlkuGramGiftMarketInfo?, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let (time, cached) = self.cache[key], CFAbsoluteTimeGetCurrent() - time < 120.0 {
                    subscriber.putNext(cached)
                } else {
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    private func credentials(engine: TelegramEngine) -> Signal<AlkuGramMarketCredentials, NoError> {
        let now = CFAbsoluteTimeGetCurrent()
        self.credentialsLock.lock()
        let portalsCached = alkuGramFresh(self.portalsLaunch, now: now)
        let mrktCached = alkuGramFresh(self.mrktToken, now: now)
        if let portalsCached, let mrktCached {
            let mrkt = mrktCached ?? nil
            let credentials = AlkuGramMarketCredentials(portalsInitData: portalsCached?.initData, portalsOrigin: portalsCached?.origin, mrktToken: mrkt?.0, mrktOrigin: mrkt?.1)
            self.credentialsLock.unlock()
            return .single(credentials)
        }
        if let pipe = self.credentialsPipe {
            self.credentialsLock.unlock()
            return pipe.get() |> take(1)
        }
        let pipe = Promise<AlkuGramMarketCredentials>()
        self.credentialsPipe = pipe
        self.credentialsLock.unlock()

        let portalsSignal: Signal<AlkuGramMiniAppLaunch?, NoError>
        if let portalsCached {
            portalsSignal = .single(portalsCached)
        } else {
            portalsSignal = alkuGramMiniAppLaunch(engine: engine, username: "portals")
        }
        let mrktSignal: Signal<AlkuGramMiniAppLaunch?, NoError>
        if mrktCached != nil {
            mrktSignal = .single(nil)
        } else {
            mrktSignal = alkuGramMiniAppLaunch(engine: engine, username: "mrkt")
        }

        let signal = combineLatest(portalsSignal, mrktSignal)
        |> mapToSignal { [weak self] portals, mrkt -> Signal<AlkuGramMarketCredentials, NoError> in
            guard let self else {
                return .single(AlkuGramMarketCredentials())
            }
            return Signal { subscriber in
                self.queue.async {
                    let remembered = mrktCached ?? nil
                    var credentials = AlkuGramMarketCredentials(portalsInitData: portals?.initData, portalsOrigin: portals?.origin, mrktToken: remembered?.0, mrktOrigin: remembered?.1)
                    if credentials.mrktToken == nil, let mrkt {
                        let origin = mrkt.origin ?? "https://www.mrkt.land"
                        credentials.mrktToken = self.mrktAuthenticate(initData: mrkt.initData, origin: origin)
                        credentials.mrktOrigin = origin
                    }
                    let now = CFAbsoluteTimeGetCurrent()
                    self.credentialsLock.lock()
                    if portalsCached == nil {
                        self.portalsLaunch = (now, portals)
                    }
                    if mrktCached == nil {
                        self.mrktToken = (now, credentials.mrktToken.map { ($0, credentials.mrktOrigin) })
                    }
                    self.credentialsPipe = nil
                    self.credentialsLock.unlock()
                    subscriber.putNext(credentials)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
        pipe.set(signal)
        return pipe.get() |> take(1)
    }

    // Runs on `queue`, one gift at a time.
    private func load(collection: String, number: Int32, model: String?, backdrop: String?, credentials: AlkuGramMarketCredentials, isCancelled: () -> Bool) -> AlkuGramGiftMarketInfo? {
        let resolved = self.collection(name: collection, credentials: credentials)
        var info = AlkuGramGiftMarketInfo()
        info.collectionFloor = resolved?.floor
        info.portalsCollectionId = resolved?.id

        func search(_ extra: [String: String], limit: Int = 1, status: String = "listed") -> [[String: Any]] {
            guard let resolved else {
                return []
            }
            var params: [String: String] = [
                "offset": "0", "limit": "\(limit)", "status": status, "sort_by": "price asc",
                "collection_ids": resolved.id, "exclude_bundled": "true", "premarket_status": "all"
            ]
            for (key, value) in extra {
                params[key] = value
            }
            return (self.portalsGet("/nfts/search", params, credentials: credentials) as? [String: Any])?["results"] as? [[String: Any]] ?? []
        }

        func price(_ item: [String: Any]) -> Double? {
            return alkuGramParseNumber(item["price"])
        }
        func isOther(_ item: [String: Any]) -> Bool {
            return (item["external_collection_number"] as? NSNumber)?.int32Value != number
        }

        if isCancelled() { return nil }
        if let listed = search(["external_collection_number": "\(number)"]).first, let listedPrice = price(listed) {
            info.listedPrice = listedPrice
            info.listedMarket = .portals
        }
        var modelFloors: [String: Double] = [:]
        if let resolved {
            if isCancelled() { return nil }
            modelFloors = self.modelFloors(collection: resolved, credentials: credentials)
        }
        if let model {
            info.modelFloor = modelFloors[alkuGramNormalizeMarketName(model)]
            if info.modelFloor == nil {
                if isCancelled() { return nil }
                info.modelFloor = search(["filter_by_models": model]).first.flatMap(price)
            }
            if info.modelFloor != nil {
                info.modelFloorMarket = .portals
            }
        }
        // Asks other than this gift's own, so a listed gift is not valued by its own price tag.
        var backdropAsk: Double?
        if let backdrop {
            if isCancelled() { return nil }
            let cheapest = search(["filter_by_backdrops": backdrop], limit: 5)
            info.backdropFloor = cheapest.first.flatMap(price)
            backdropAsk = cheapest.first(where: isOther).flatMap(price)
        }

        // MRKT, when signed in: its name of the collection, and this gift's own listing there.
        var mrkt: (token: String, origin: String, collection: String)?
        if let token = credentials.mrktToken, !isCancelled() {
            let origin = credentials.mrktOrigin ?? "https://www.mrkt.land"
            if let name = self.mrktCollectionName(collection, token: token, origin: origin) {
                mrkt = (token, origin, name)
            }
        }
        if info.listedPrice == nil, let mrkt, !isCancelled(), let listedPrice = self.mrktListedPrice(collection: mrkt.collection, number: number, token: mrkt.token, origin: mrkt.origin) {
            info.listedPrice = listedPrice
            info.listedMarket = .mrkt
        }

        // Sales on both markets, newest first: a sale happens on one of them, so the two feeds add up.
        func sales(model: String?, backdrop: String?) -> [AlkuGramGiftSale] {
            var result: [AlkuGramGiftSale] = []
            if let resolved, !isCancelled() {
                result.append(contentsOf: self.sales(collection: resolved, model: model, backdrop: backdrop, credentials: credentials))
            }
            if let mrkt, !isCancelled() {
                result.append(contentsOf: self.mrktSales(collection: mrkt.collection, model: model, backdrop: backdrop, token: mrkt.token, origin: mrkt.origin))
            }
            return alkuGramMergeSales(result)
        }

        var backdropSales: [AlkuGramGiftSale] = []
        var comboSales: [AlkuGramGiftSale] = []
        var modelSales: [AlkuGramGiftSale] = []
        var monochrome = false
        if resolved != nil || mrkt != nil {
            let backdropKey = alkuGramNormalizeMarketName(backdrop ?? "")
            let floor = resolved?.floor ?? 0.0
            let premiumBackdrop = backdrop != nil && (backdropKey == "black" || backdropKey == "onyxblack" || (floor > 0.0 && (backdropAsk ?? 0.0) / floor >= 1.3))
            if premiumBackdrop, let backdrop {
                if isCancelled() { return nil }
                backdropSales = sales(model: nil, backdrop: backdrop)
                if let model {
                    if isCancelled() { return nil }
                    if resolved != nil {
                        info.modelBackdropFloor = search(["filter_by_models": model, "filter_by_backdrops": backdrop], limit: 5).first(where: isOther).flatMap(price)
                    }
                    if isCancelled() { return nil }
                    comboSales = sales(model: model, backdrop: backdrop)
                    if let resolved, backdropKey == "black" || backdropKey == "onyxblack" {
                        monochrome = self.isMonochrome(collection: resolved, model: model)
                    }
                }
            } else if let model {
                if isCancelled() { return nil }
                modelSales = sales(model: model, backdrop: nil)
                if resolved != nil, let backdrop, let backdropAsk, let modelFloor = info.modelFloor, backdropAsk <= modelFloor * 1.5 {
                    if isCancelled() { return nil }
                    info.modelBackdropFloor = search(["filter_by_models": model, "filter_by_backdrops": backdrop], limit: 5).first(where: isOther).flatMap(price)
                }
            }
            let now = Date().timeIntervalSince1970
            let shown = (premiumBackdrop ? backdropSales : modelSales).filter { now - $0.timestamp <= 7.0 * 86400.0 }
            info.salesMedian = alkuGramMedian(shown.map { $0.price })
            info.salesCount = shown.count
            info.salesAreOfBackdrop = premiumBackdrop
        }
        if !isCancelled(), let mrkt {
            self.fillFromMrkt(&info, collection: collection, mrktCollection: mrkt.collection, model: model, backdrop: backdrop, token: mrkt.token, origin: mrkt.origin)
        }
        // Portals' own floors for the valuation: its sales are compared with its asks, not with MRKT's.
        info.valuation = alkuGramValuate(collectionFloor: resolved?.floor ?? info.collectionFloor, modelFloor: model.flatMap { modelFloors[alkuGramNormalizeMarketName($0)] } ?? info.modelFloor, backdrop: backdrop, backdropAsk: backdropAsk, comboAsk: info.modelBackdropFloor, backdropSales: backdropSales, comboSales: comboSales, modelSales: modelSales, modelFloors: modelFloors, monochrome: monochrome, now: Date().timeIntervalSince1970)
        if info.valuation != nil, !isCancelled() {
            info.usdRate = self.currentUsdRate()
        }
        return info
    }

    /// Every model's floor in the collection, by normalized name (`/collections/filters`).
    private func modelFloors(collection: CollectionRef, credentials: AlkuGramMarketCredentials) -> [String: Double] {
        let now = CFAbsoluteTimeGetCurrent()
        if let (time, cached) = self.modelFloorsCache[collection.id], now - time < 600.0 {
            return cached
        }
        guard let json = self.portalsGet("/collections/filters", ["short_names": collection.shortName], credentials: credentials) as? [String: Any], let models = ((json["collections"] as? [String: Any])?[collection.shortName] as? [String: Any])?["models"] as? [[String: Any]] else {
            return [:]
        }
        var result: [String: Double] = [:]
        for item in models {
            if let name = item["name"] as? String, let floor = alkuGramParseNumber(item["floor_price"]), floor > 0.0 {
                result[alkuGramNormalizeMarketName(name)] = floor
            }
        }
        self.modelFloorsCache[collection.id] = (now, result)
        return result
    }

    /// The 20 latest purchases in the collection with this model and / or backdrop, newest first (`/market/actions/`,
    /// which answers only to a signed-in mini app). Bundles are left out: their price is for several gifts.
    private func sales(collection: CollectionRef, model: String?, backdrop: String?, credentials: AlkuGramMarketCredentials) -> [AlkuGramGiftSale] {
        let key = "\(collection.id)|\(model ?? "")|\(backdrop ?? "")"
        let now = CFAbsoluteTimeGetCurrent()
        if let (time, cached) = self.salesCache[key], now - time < 300.0 {
            return cached
        }
        var params: [String: String] = ["offset": "0", "limit": "20", "action_types": "buy", "collection_ids": collection.id]
        if let model {
            params["filter_by_models"] = model
        }
        if let backdrop {
            params["filter_by_backdrops"] = backdrop
        }
        guard let actions = (self.portalsGet("/market/actions/", params, credentials: credentials) as? [String: Any])?["actions"] as? [[String: Any]] else {
            return []
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var result: [AlkuGramGiftSale] = []
        for action in actions {
            guard (action["type"] as? String) == "purchase", !(action["bundle"] is [String: Any]), let nft = action["nft"] as? [String: Any], (nft["collection_id"] as? String) == collection.id else {
                continue
            }
            guard let amount = alkuGramParseNumber(action["amount"]), amount > 0.0, let created = action["created_at"] as? String, created.count >= 19, let date = formatter.date(from: String(created.prefix(19))) else {
                continue
            }
            var sale = AlkuGramGiftSale(price: amount, timestamp: date.timeIntervalSince1970, number: (nft["external_collection_number"] as? NSNumber)?.intValue ?? 0, model: nil, backdrop: nil)
            for attribute in nft["attributes"] as? [[String: Any]] ?? [] {
                switch attribute["type"] as? String {
                case "model": sale.model = attribute["value"] as? String
                case "backdrop": sale.backdrop = attribute["value"] as? String
                default: break
                }
            }
            result.append(sale)
        }
        result.sort(by: { $0.timestamp > $1.timestamp })
        self.salesCache[key] = (now, result)
        return result
    }

    /// Whether the model is black, grey or white: 70 % of its picture (Portals' own thumbnail) has almost no colour.
    /// Such models sold well above the others on a Black backdrop.
    private func isMonochrome(collection: CollectionRef, model: String) -> Bool {
        let key = "\(collection.shortName)|\(alkuGramNormalizeMarketName(model))"
        if let cached = self.monochromeCache[key] {
            return cached
        }
        guard let url = URL(string: "https://storage.portal-market.com/portals-market/gifts/\(collection.shortName)/models/png/\(alkuGramNormalizeMarketName(model)).png"), let data = self.plainGet(url), let imageSource = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            return false
        }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else {
            return false
        }
        var opaque = 0
        var achromatic = 0
        for index in 0 ..< side * side {
            let alpha = Double(pixels[index * 4 + 3])
            if alpha < 128.0 {
                continue
            }
            let red = Double(pixels[index * 4]) / alpha
            let green = Double(pixels[index * 4 + 1]) / alpha
            let blue = Double(pixels[index * 4 + 2]) / alpha
            // Chroma: saturation times brightness, the spread between the channels.
            let chroma = max(red, green, blue) - min(red, green, blue)
            opaque += 1
            if chroma < 0.15 {
                achromatic += 1
            }
        }
        guard opaque >= 50 else {
            return false
        }
        let result = Double(achromatic) / Double(opaque) >= 0.7
        self.monochromeCache[key] = result
        return result
    }

    /// The coin's dollar price now, from KuCoin's `GRAM-USDT` ticker; kept for 5 minutes.
    private func currentUsdRate() -> Double? {
        let now = CFAbsoluteTimeGetCurrent()
        if let (time, rate) = self.usdRate, now - time < 300.0 {
            return rate
        }
        guard let url = URL(string: "https://api.kucoin.com/api/v1/market/orderbook/level1?symbol=GRAM-USDT"), let data = self.plainGet(url), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rate = alkuGramParseNumber((json["data"] as? [String: Any])?["price"]), rate > 0.0 else {
            return self.usdRate?.1
        }
        self.usdRate = (now, rate)
        return rate
    }

    /// A GET with no sign-in, for the hosts that are not a market's API.
    private func plainGet(_ url: URL) -> Data? {
        var request = URLRequest(url: url)
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8.0
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        self.session.dataTask(with: request, completionHandler: { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                result = data
            }
            semaphore.signal()
        }).resume()
        semaphore.wait()
        return result
    }

    private struct CollectionRef {
        var id: String
        var shortName: String
        var floor: Double?
    }

    private func collection(name: String, credentials: AlkuGramMarketCredentials) -> CollectionRef? {
        let now = CFAbsoluteTimeGetCurrent()
        if self.collections == nil || now - self.collections!.0 > 600.0 {
            if let list = (self.portalsGet("/collections", ["limit": "500", "offset": "0"], credentials: credentials) as? [String: Any])?["collections"] as? [[String: Any]] {
                self.collections = (now, list)
            }
        }
        let key = alkuGramNormalizeMarketName(name)
        for item in self.collections?.1 ?? [] {
            if alkuGramNormalizeMarketName(item["name"] as? String ?? "") == key || alkuGramNormalizeMarketName(item["short_name"] as? String ?? "") == key {
                guard let id = item["id"] as? String else {
                    continue
                }
                return CollectionRef(id: id, shortName: item["short_name"] as? String ?? "", floor: alkuGramParseNumber(item["floor_price"]))
            }
        }
        return nil
    }

    private func portalsGet(_ path: String, _ params: [String: String], credentials: AlkuGramMarketCredentials) -> Any? {
        var components = URLComponents(string: alkuGramPortalsApi + path)!
        components.queryItems = params.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("tma \(credentials.portalsInitData ?? "")", forHTTPHeaderField: "Authorization")
        if let origin = credentials.portalsOrigin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        }

        for attempt in 0 ..< 3 {
            let wait = 0.6 - (CFAbsoluteTimeGetCurrent() - self.lastPortalsRequest)
            if wait > 0.0 {
                Thread.sleep(forTimeInterval: wait)
            }
            self.lastPortalsRequest = CFAbsoluteTimeGetCurrent()

            let semaphore = DispatchSemaphore(value: 0)
            var result: (Data?, Int) = (nil, 0)
            self.session.dataTask(with: request, completionHandler: { data, response, _ in
                result = (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
                semaphore.signal()
            }).resume()
            semaphore.wait()

            if result.1 == 429 {
                Thread.sleep(forTimeInterval: 1.5 * Double(attempt + 1))
                continue
            }
            guard result.1 == 200, let data = result.0 else {
                return nil
            }
            return try? JSONSerialization.jsonObject(with: data)
        }
        return nil
    }

    /// `POST /auth` with the mini app's init data. MRKT rejects any other origin, so the header is the page Telegram
    /// just opened (and `www.mrkt.land` when that page's host is not the one the API allows).
    private func mrktAuthenticate(initData: String, origin: String) -> String? {
        var origins = [origin]
        if origin != "https://www.mrkt.land" {
            origins.append("https://www.mrkt.land")
        }
        for candidate in origins {
            self.mrktWarm(origin: candidate)
            let json = self.mrktCall("/auth", body: ["data": initData, "appId": NSNull()], origin: candidate, token: nil)
            if let token = (json as? [String: Any])?["token"] as? String, !token.isEmpty {
                return token
            }
        }
        return nil
    }

    private func mrktWarm(origin: String) {
        guard let url = URL(string: origin + "/") else {
            return
        }
        var request = URLRequest(url: url)
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        let semaphore = DispatchSemaphore(value: 0)
        self.mrktSession.dataTask(with: request, completionHandler: { _, _, _ in
            semaphore.signal()
        }).resume()
        semaphore.wait()
    }

    /// The 20 latest MRKT sales in the collection with this model and / or backdrop, newest first (`POST /feed`).
    private func mrktSales(collection: String, model: String?, backdrop: String?, token: String, origin: String) -> [AlkuGramGiftSale] {
        let key = "\(collection)|\(model ?? "")|\(backdrop ?? "")"
        let now = CFAbsoluteTimeGetCurrent()
        if let (time, cached) = self.mrktSalesCache[key], now - time < 300.0 {
            return cached
        }
        let body: [String: Any] = [
            "count": 20, "cursor": "", "collectionNames": [collection],
            "modelNames": model.map { [$0] } ?? [], "backdropNames": backdrop.map { [$0] } ?? [],
            "number": NSNull(), "type": ["Sale"], "minPrice": NSNull(), "maxPrice": NSNull(),
            "ordering": "Latest", "lowToHigh": false
        ]
        guard let json = self.mrktCall("/feed", body: body, origin: origin, token: token) as? [String: Any], let items = json["items"] as? [[String: Any]] else {
            return []
        }
        let collectionKey = alkuGramNormalizeMarketName(collection)
        var result: [AlkuGramGiftSale] = []
        for item in items {
            if let type = item["type"] as? String, type.lowercased() != "sale" {
                continue
            }
            guard let gift = item["gift"] as? [String: Any], let amount = alkuGramMrktTon(item["amount"]), let timestamp = alkuGramParseDate(item["date"]) else {
                continue
            }
            // The feed filters by collection, but its gifts name theirs too: skip any other.
            if let giftCollection = (gift["collectionName"] as? String) ?? (gift["collectionTitle"] as? String), alkuGramNormalizeMarketName(giftCollection) != collectionKey {
                continue
            }
            result.append(AlkuGramGiftSale(price: amount, timestamp: timestamp, number: (gift["number"] as? NSNumber)?.intValue ?? 0, model: gift["modelName"] as? String, backdrop: gift["backdropName"] as? String))
        }
        result.sort(by: { $0.timestamp > $1.timestamp })
        self.mrktSalesCache[key] = (now, result)
        return result
    }

    /// This gift's price when it is for sale on MRKT (`POST /gifts/saling` by its number). One attempt: that call may
    /// answer 429 to anything but MRKT's own page, and then it is not asked again for 10 minutes.
    private func mrktListedPrice(collection: String, number: Int32, token: String, origin: String) -> Double? {
        let now = CFAbsoluteTimeGetCurrent()
        if let refusedAt = self.mrktSalingRefusedAt, now - refusedAt < 600.0 {
            return nil
        }
        let body: [String: Any] = [
            "count": 5, "cursor": "", "collectionNames": [collection], "modelNames": [], "backdropNames": [],
            "symbolNames": [], "number": Int(number), "minPrice": NSNull(), "maxPrice": NSNull(),
            "ordering": "Price", "lowToHigh": true, "query": NSNull()
        ]
        guard let json = self.mrktCall("/gifts/saling", body: body, origin: origin, token: token, attempts: 1) as? [String: Any] else {
            self.mrktSalingRefusedAt = now
            return nil
        }
        self.mrktSalingRefusedAt = nil
        for gift in json["gifts"] as? [[String: Any]] ?? [] {
            guard (gift["number"] as? NSNumber)?.int32Value == number else {
                continue
            }
            if let price = alkuGramMrktTon(gift["salePrice"] ?? gift["salePriceNanoTons"]) {
                return price
            }
        }
        return nil
    }

    private func fillFromMrkt(_ info: inout AlkuGramGiftMarketInfo, collection: String, mrktCollection collectionName: String, model: String?, backdrop: String?, token: String, origin: String) {
        if let list = self.mrktCollections?.1 {
            let key = alkuGramNormalizeMarketName(collection)
            for item in list {
                if alkuGramNormalizeMarketName(item["name"] as? String ?? "") == key || alkuGramNormalizeMarketName(item["title"] as? String ?? "") == key {
                    info.collectionFloor = alkuGramLowerPrice(info.collectionFloor, alkuGramMrktTon(item["floorPriceNanoTons"]))
                }
            }
        }
        if let model {
            let models = alkuGramJsonObjects(self.mrktCall("/gifts/models", body: ["collections": [collectionName]], origin: origin, token: token))
            for item in models {
                let name = (item["modelName"] as? String) ?? (item["name"] as? String) ?? ""
                if alkuGramNormalizeMarketName(name) == alkuGramNormalizeMarketName(model) {
                    let mrktFloor = alkuGramMrktTon(item["floorPriceNanoTons"])
                    if let mrktFloor, info.modelFloor.map({ mrktFloor < $0 }) ?? true {
                        info.modelFloorMarket = .mrkt
                    }
                    info.modelFloor = alkuGramLowerPrice(info.modelFloor, mrktFloor)
                }
            }
        }
        let backdrops = alkuGramJsonObjects(self.mrktCall("/gifts/backdrops", body: ["collections": [collectionName]], origin: origin, token: token))
        for item in backdrops {
            let name = (item["backdropName"] as? String) ?? (item["name"] as? String) ?? ""
            guard let backdrop, alkuGramNormalizeMarketName(name) == alkuGramNormalizeMarketName(backdrop) else {
                continue
            }
            info.backdropFloor = alkuGramLowerPrice(info.backdropFloor, alkuGramMrktTon(item["floorNanoTons"] ?? item["floorPriceNanoTons"]))
            if let colors = alkuGramBackdropColors(item) {
                info.backdropColors = colors
            }
        }
    }

    private func mrktCollectionName(_ name: String, token: String, origin: String) -> String? {
        let now = CFAbsoluteTimeGetCurrent()
        if self.mrktCollections == nil || now - self.mrktCollections!.0 > 600.0 {
            let json = self.mrktCall("/gifts/collections", body: nil, origin: origin, token: token)
            let list = alkuGramJsonObjects(json)
            if !list.isEmpty {
                self.mrktCollections = (now, list)
            }
        }
        let key = alkuGramNormalizeMarketName(name)
        for item in self.mrktCollections?.1 ?? [] {
            if alkuGramNormalizeMarketName(item["name"] as? String ?? "") == key || alkuGramNormalizeMarketName(item["title"] as? String ?? "") == key {
                return (item["name"] as? String) ?? name
            }
        }
        return name
    }

    private func mrktCall(_ path: String, body: Any?, origin: String, token: String?, attempts: Int = 3) -> Any? {
        guard let url = URL(string: alkuGramMrktApi + path) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil && path == "/gifts/collections" ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        if let token {
            request.setValue(token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        for attempt in 0 ..< attempts {
            let wait = 0.8 - (CFAbsoluteTimeGetCurrent() - self.lastMrktRequest)
            if wait > 0.0 {
                Thread.sleep(forTimeInterval: wait)
            }
            self.lastMrktRequest = CFAbsoluteTimeGetCurrent()

            let semaphore = DispatchSemaphore(value: 0)
            var result: (Data?, Int) = (nil, 0)
            self.mrktSession.dataTask(with: request, completionHandler: { data, response, _ in
                result = (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
                semaphore.signal()
            }).resume()
            semaphore.wait()

            if result.1 == 429 {
                if attempt + 1 < attempts {
                    Thread.sleep(forTimeInterval: 1.5 * Double(attempt + 1))
                }
                continue
            }
            guard result.1 == 200, let data = result.0 else {
                return nil
            }
            return try? JSONSerialization.jsonObject(with: data)
        }
        return nil
    }
}

private func alkuGramMiniAppLaunch(engine: TelegramEngine, username: String) -> Signal<AlkuGramMiniAppLaunch?, NoError> {
    let resolved = engine.peers.resolvePeerByName(name: username, referrer: nil)
    |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
        if case let .result(peer) = result {
            return .single(peer)
        }
        return .complete()
    }
    |> take(1)
    |> map { peer -> EnginePeer?? in
        return peer
    }
    |> then(.single(nil))
    |> take(1)

    return resolved
    |> mapToSignal { wrapped -> Signal<AlkuGramMiniAppLaunch?, NoError> in
        guard let peer = wrapped.flatMap({ $0 }), case .user = peer else {
            return .single(nil)
        }
        return engine.messages.requestMainWebView(peerId: peer.id, botId: peer.id, source: .generic, themeParams: nil, compact: false, fullscreen: false)
        |> map { result -> AlkuGramMiniAppLaunch? in
            guard let initData = alkuGramGiftMarketInitData(url: result.url), !initData.isEmpty else {
                return nil
            }
            return AlkuGramMiniAppLaunch(initData: initData, origin: alkuGramWebAppPageOrigin(url: result.url))
        }
        |> `catch` { (_: RequestWebViewError) -> Signal<AlkuGramMiniAppLaunch?, NoError> in
            return .single(nil)
        }
    }
    |> timeout(12.0, queue: Queue.mainQueue(), alternate: .single(nil))
}

/// `tgWebAppData` from a main-web-view URL's fragment. Kept here: the same parser in TelegramCore is internal to that module.
private func alkuGramGiftMarketInitData(url: String) -> String? {
    guard let fragmentStart = url.firstIndex(of: "#") else {
        return nil
    }
    var components = URLComponents()
    components.percentEncodedQuery = String(url[url.index(after: fragmentStart)...])
    return components.queryItems?.first(where: { $0.name == "tgWebAppData" })?.value
}

private func alkuGramWebAppPageOrigin(url: String) -> String? {
    let base = url.split(separator: "#", maxSplits: 1).first.map(String.init) ?? url
    guard let components = URLComponents(string: base), let scheme = components.scheme, let host = components.host else {
        return nil
    }
    if let port = components.port {
        return "\(scheme)://\(host):\(port)"
    }
    return "\(scheme)://\(host)"
}

/// nil when missing or expired. `.some(nil)` is a failure still inside its 45 s pause; `.some(value)` lasts 20 min.
private func alkuGramFresh<T>(_ entry: (Double, T?)?, now: Double) -> T?? {
    guard let entry else {
        return nil
    }
    let lifetime = entry.1 == nil ? 45.0 : 1200.0
    if now - entry.0 >= lifetime {
        return nil
    }
    return .some(entry.1)
}

private func alkuGramParseNumber(_ value: Any?) -> Double? {
    if let string = value as? String {
        return Double(string)
    } else if let number = value as? NSNumber {
        return number.doubleValue
    }
    return nil
}

/// A market's timestamp: ISO 8601 with or without fractions and zone (UTC when it has none), or Unix seconds / ms.
func alkuGramParseDate(_ value: Any?) -> Double? {
    if let number = value as? NSNumber {
        let raw = number.doubleValue
        return raw > 1e11 ? raw / 1000.0 : raw
    }
    guard let string = value as? String, !string.isEmpty else {
        return nil
    }
    if let raw = Double(string) {
        return raw > 1e11 ? raw / 1000.0 : raw
    }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = iso.date(from: string) {
        return date.timeIntervalSince1970
    }
    iso.formatOptions = [.withInternetDateTime]
    if let date = iso.date(from: string) {
        return date.timeIntervalSince1970
    }
    guard string.count >= 19 else {
        return nil
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return formatter.date(from: String(string.prefix(19)))?.timeIntervalSince1970
}

/// Both markets' sales, newest first; a sale both feeds report (same gift, price and minute) counts once.
func alkuGramMergeSales(_ sales: [AlkuGramGiftSale]) -> [AlkuGramGiftSale] {
    var result: [AlkuGramGiftSale] = []
    for sale in sales.sorted(by: { $0.timestamp > $1.timestamp }) {
        let duplicate = result.contains(where: { other in
            return sale.number != 0 && other.number == sale.number && abs(other.timestamp - sale.timestamp) < 120.0 && abs(other.price - sale.price) <= 0.01 * max(other.price, sale.price)
        })
        if !duplicate {
            result.append(sale)
        }
    }
    return result
}

private func alkuGramMrktTon(_ value: Any?) -> Double? {
    guard let number = alkuGramParseNumber(value), number > 0.0 else {
        return nil
    }
    if number >= 1000.0 {
        return number / 1_000_000_000.0
    }
    return number
}

private func alkuGramLowerPrice(_ first: Double?, _ second: Double?) -> Double? {
    switch (first, second) {
    case let (first?, second?):
        return min(first, second)
    case let (first?, nil):
        return first
    case let (nil, second?):
        return second
    default:
        return nil
    }
}

public func alkuGramNormalizeMarketName(_ string: String) -> String {
    return String(string.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
}

private func alkuGramJsonObjects(_ value: Any?) -> [[String: Any]] {
    if let list = value as? [[String: Any]] {
        return list
    }
    if let object = value as? [String: Any] {
        for key in ["collections", "models", "backdrops", "gifts", "items"] {
            if let list = object[key] as? [[String: Any]] {
                return list
            }
        }
    }
    return []
}

private func alkuGramColor(_ object: [String: Any], _ keys: [String]) -> UInt32? {
    for key in keys {
        guard let number = object[key] as? NSNumber else {
            continue
        }
        return number.uint32Value & 0x00ff_ffff
    }
    return nil
}

private func alkuGramBackdropColors(_ object: [String: Any]) -> AlkuGramGiftBackdropColors? {
    let center = alkuGramColor(object, ["colorsCenterColor", "centerColor", "colors_center_color"])
    let edge = alkuGramColor(object, ["colorsEdgeColor", "edgeColor", "colors_edge_color"])
    let resolvedCenter = center ?? edge
    let resolvedEdge = edge ?? center
    guard let resolvedCenter, let resolvedEdge else {
        return nil
    }
    return AlkuGramGiftBackdropColors(center: resolvedCenter, edge: resolvedEdge)
}

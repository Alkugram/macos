import Foundation
import SwiftSignalKit
import TelegramCore

/// AlkuGram: who holds an anonymous +888 number on chain. Fragment names the NFT's owner address; an ordinary wallet
/// there means the number is the user's own, while a non-wallet contract (no wallet code, just a balance and the
/// number) is how rental services hold numbers they lend out, so the account behind it can be taken back.
///
/// Services that rent numbers by handing out login codes leave the NFT on their own wallet, so a wallet is also
/// judged by what else it holds: many anonymous numbers mark a number farm, unless the user's own username NFT sits on
/// the same wallet (or it is the wallet linked to the user's account), which makes the number the user's.
///
/// A number up for sale is not rented: on GetGems it sits on a sale contract, on Fragment its page says "For sale" or
/// "On auction" (and names no owner), and on Marketapp it sits on a listing contract until someone rents it.
public enum AlkuGramNumberOwnership: Equatable {
    /// A regular wallet (or an address not deployed yet, which only a wallet key can control). `numberCount` is how
    /// many anonymous numbers it holds (nil if unknown), `usernames` the Fragment usernames on it, lowercased.
    case wallet(address: String, numberCount: Int?, usernames: Set<String>)
    /// A smart contract that is not a wallet: the number is rented.
    case contract(address: String)
    /// Up for sale; `address` is the sale contract (nil on Fragment, which names no owner then).
    case onSale(address: String?, venue: AlkuGramNftSaleVenue)
    /// On its Marketapp listing contract: offered there, not rented out right now.
    case marketappListing(address: String)
    
    public var address: String? {
        switch self {
        case let .wallet(address, _, _), let .contract(address), let .marketappListing(address):
            return address
        case let .onSale(address, _):
            return address
        }
    }
    
    public enum Verdict: Equatable {
        /// The user's username NFT or linked wallet is on the same wallet.
        case ownedConfirmed
        case owned
        /// On a rental contract (count nil) or on a wallet holding `count` numbers.
        case rented(farmCount: Int?)
        case onSale(AlkuGramNftSaleVenue)
        case marketappListing
    }
    
    /// Numbers on one wallet from which it counts as a farm.
    public static let farmThreshold = 5
    
    public func verdict(usernames: [String], linkedWallet: String?) -> Verdict {
        switch self {
        case .contract:
            return .rented(farmCount: nil)
        case let .onSale(_, venue):
            return .onSale(venue)
        case .marketappListing:
            return .marketappListing
        case let .wallet(address, numberCount, walletUsernames):
            if usernames.contains(where: { walletUsernames.contains($0.lowercased()) }) {
                return .ownedConfirmed
            }
            if let linkedWallet, let lhs = alkuGramRawTonAddress(linkedWallet), let rhs = alkuGramRawTonAddress(address), lhs == rhs {
                return .ownedConfirmed
            }
            if let numberCount, numberCount >= AlkuGramNumberOwnership.farmThreshold {
                return .rented(farmCount: numberCount)
            }
            return .owned
        }
    }
}

/// `workchain:hex` of a TON address given in user-friendly (base64/base64url) or raw form, for comparing addresses
/// that differ only in their bounceable/testnet flags.
public func alkuGramRawTonAddress(_ address: String) -> String? {
    if address.contains(":") {
        return address.lowercased()
    }
    var base64 = address.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 {
        base64 += "="
    }
    guard let data = Data(base64Encoded: base64), data.count == 36 else {
        return nil
    }
    let workchain = Int8(bitPattern: data[1])
    let hash = data[2 ..< 34].map { String(format: "%02x", $0) }.joined()
    return "\(workchain):\(hash)"
}

private let alkuGramFragmentNumbersCollection = "0:0E41DC1DC3C9067ED24248580E12B3359818D83DEE0304FABCF80845EAFAFDB2"
private let alkuGramFragmentUsernamesCollection = "0:80D78A35F955A14B679FAA887FF4CD5BFC0F43B4A4EEA2A7E6927F3701B273C2"

/// The anonymous numbers count and the Fragment usernames held by a wallet (one page of up to 1000 each).
private func alkuGramWalletFragmentHoldings(address: String) -> Signal<(numberCount: Int?, usernames: Set<String>), NoError> {
    let numbers = alkuGramToncenterRequest(path: "/api/v3/nft/items", query: ["owner_address": address, "collection_address": alkuGramFragmentNumbersCollection, "limit": "1000"])
    |> map { json -> Int? in
        return (json?["nft_items"] as? [[String: Any]])?.count
    }
    let usernames = alkuGramToncenterRequest(path: "/api/v3/nft/items", query: ["owner_address": address, "collection_address": alkuGramFragmentUsernamesCollection, "limit": "1000"])
    |> map { json -> Set<String> in
        var result = Set<String>()
        for item in (json?["nft_items"] as? [[String: Any]]) ?? [] {
            // Content is "https://nft.fragment.com/username/<name>.json".
            if let content = item["content"] as? [String: Any], let uri = content["uri"] as? String, let range = uri.range(of: "/username/") {
                let name = uri[range.upperBound...].replacingOccurrences(of: ".json", with: "")
                if !name.isEmpty {
                    result.insert(name.lowercased())
                }
            }
        }
        return result
    }
    return combineLatest(numbers, usernames)
    |> map { numberCount, usernames in
        return (numberCount, usernames)
    }
}

private final class AlkuGramNumberOwnershipCache {
    static let shared = AlkuGramNumberOwnershipCache()

    private let lock = NSLock()
    private var values: [String: (value: AlkuGramNumberOwnership?, timestamp: Double)] = [:]

    func get(_ number: String) -> AlkuGramNumberOwnership?? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let entry = self.values[number], CFAbsoluteTimeGetCurrent() - entry.timestamp < 10.0 * 60.0 else {
            return nil
        }
        return .some(entry.value)
    }

    func set(_ number: String, value: AlkuGramNumberOwnership?) {
        self.lock.lock()
        self.values[number] = (value, CFAbsoluteTimeGetCurrent())
        self.lock.unlock()
    }
}

/// The cached owner of a +888 number (digits only): nil when not looked up (or expired), .some(nil) when unknown.
public func alkuGramCachedNumberOwnership(number: String) -> AlkuGramNumberOwnership?? {
    return AlkuGramNumberOwnershipCache.shared.get(number)
}

/// The on-chain owner of a +888 number (digits only, e.g. "88804175353"), or nil when it is not an anonymous number
/// or could not be read. Results are cached for ten minutes, since the profile rebuilds its data on every peer update.
public func alkuGramNumberOwnership(engine: TelegramEngine, phone: String) -> Signal<AlkuGramNumberOwnership?, NoError> {
    let number = phone.filter(\.isNumber)
    guard number.hasPrefix("888"), number.count > 3 else {
        return .single(nil)
    }
    if let cached = AlkuGramNumberOwnershipCache.shared.get(number) {
        return .single(cached)
    }
    return alkuGramFragmentLot(path: "number/\(number)")
    |> mapToSignal { lot -> Signal<AlkuGramNumberOwnership?, NoError> in
        if let sale = lot?.sale {
            return .single(.onSale(address: nil, venue: sale))
        }
        guard let address = lot?.owner else {
            return .single(nil)
        }
        return alkuGramIsWalletAddress(engine: engine, address: address)
        |> mapToSignal { isWallet -> Signal<AlkuGramNumberOwnership?, NoError> in
            guard let isWallet else {
                return .single(nil)
            }
            if !isWallet {
                // A sale or Marketapp listing contract is not a rental.
                return alkuGramNftHolderKind(address: address)
                |> map { kind -> AlkuGramNumberOwnership? in
                    switch kind {
                    case let .onSale(venue):
                        return .onSale(address: address, venue: venue)
                    case .marketappListing:
                        return .marketappListing(address: address)
                    default:
                        return .contract(address: address)
                    }
                }
            }
            return alkuGramWalletFragmentHoldings(address: address)
            |> map { holdings -> AlkuGramNumberOwnership? in
                return .wallet(address: address, numberCount: holdings.numberCount, usernames: holdings.usernames)
            }
        }
    }
    |> afterNext { value in
        if value != nil {
            AlkuGramNumberOwnershipCache.shared.set(number, value: value)
        }
    }
}

/// A lot's page on Fragment: the owner address it shows for a sold number or username (the first wallet link after the
/// "Owner" column), or the sale it is in — "For sale" (a buy-now price) or "On auction", which name no owner.
private struct AlkuGramFragmentLot {
    var owner: String?
    var sale: AlkuGramNftSaleVenue?
}

/// The Fragment page of a number or username (`number/<digits>`, `username/<name>`).
private func alkuGramFragmentLot(path: String) -> Signal<AlkuGramFragmentLot?, NoError> {
    return Signal { subscriber in
        guard let url = URL(string: "https://fragment.com/\(path)") else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.dataTask(with: request, completionHandler: { data, _, _ in
            var address: String?
            var sale: AlkuGramNftSaleVenue?
            let html = data.flatMap { String(data: $0, encoding: .utf8) }
            if let html, let statusRange = html.range(of: "tm-section-header-status") {
                let status = html[statusRange.upperBound...].drop(while: { $0 != ">" }).dropFirst().prefix(while: { $0 != "<" }).trimmingCharacters(in: .whitespaces).lowercased()
                if status == "for sale" {
                    sale = .fragmentSale
                } else if status == "on auction" {
                    sale = .fragmentAuction
                }
            }
            if let html, let ownerRange = html.range(of: ">Owner</th>") {
                let tail = html[ownerRange.upperBound...]
                if let walletRange = tail.range(of: "class=\"tm-wallet\"") {
                    let before = tail[..<walletRange.lowerBound]
                    if let hrefRange = before.range(of: "href=\"", options: .backwards) {
                        let link = before[hrefRange.upperBound...].prefix(while: { $0 != "\"" })
                        if let last = link.split(separator: "/").last, last.count >= 48 {
                            address = String(last)
                        }
                    }
                }
            }
            subscriber.putNext(html == nil ? nil : AlkuGramFragmentLot(owner: address, sale: sale))
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

/// Whether an address is a wallet (`getWalletInformation`): true for wallet code or an undeployed address, false for
/// any other active contract, nil when unknown. Telegram's TON API proxy first, toncenter.com as a fallback.
private func alkuGramIsWalletAddress(engine: TelegramEngine, address: String) -> Signal<Bool?, NoError> {
    func parse(_ response: String) -> Bool? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any], let result = json["result"] as? [String: Any] else {
            return nil
        }
        if let isWallet = result["wallet"] as? Bool, isWallet {
            return true
        }
        let state = (result["account_state"] as? String) ?? ""
        if state == "active" {
            return false
        }
        if state == "uninitialized" || state == "uninit" || state == "nonexist" {
            return true
        }
        return nil
    }

    var components = URLComponents()
    components.queryItems = [URLQueryItem(name: "address", value: address)]
    let query = components.percentEncodedQuery

    let direct: Signal<Bool?, NoError> = Signal { subscriber in
        guard let query, let url = URL(string: "https://toncenter.com/api/v2/getWalletInformation?\(query)") else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let task = URLSession.shared.dataTask(with: url, completionHandler: { data, _, _ in
            subscriber.putNext(data.flatMap { String(data: $0, encoding: .utf8) }.flatMap(parse))
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }

    return engine.wallet.performGetRequest(endpoint: "/api/v2/getWalletInformation", query: query)
    |> map { response -> Bool? in
        return parse(response)
    }
    |> `catch` { _ -> Signal<Bool?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { value -> Signal<Bool?, NoError> in
        if let value {
            return .single(value)
        }
        return direct
    }
}

/// AlkuGram: who holds each collectible username of a user. Rental services put a rented username on a fresh
/// highload wallet (or a contract) holding nothing else; a wallet holding several of the user's usernames is theirs.
/// A username up for sale (a sale contract, Fragment's "For sale"/"On auction", a Marketapp listing) is not rented.
public struct AlkuGramUsernameOwnership: Equatable {
    public enum Holder: Equatable {
        case wallet
        case rental
        case onSale(AlkuGramNftSaleVenue)
        case marketappListing
    }
    
    public enum Verdict: Equatable {
        case owned
        case unknown
        case rented
        case onSale(AlkuGramNftSaleVenue)
        case marketappListing
    }
    
    /// Owner address (empty when Fragment names none, during its sale) and holder kind for each collectible username
    /// (lowercased); plain usernames are absent.
    public var owners: [String: (address: String, holder: Holder)]
    
    public static func ==(lhs: AlkuGramUsernameOwnership, rhs: AlkuGramUsernameOwnership) -> Bool {
        return lhs.owners.mapValues { "\($0.address)|\($0.holder)" } == rhs.owners.mapValues { "\($0.address)|\($0.holder)" }
    }
    
    /// `ownWallets`: addresses known to be the user's (the linked wallet, the wallet of their own +888 number).
    public func verdicts(ownWallets: [String]) -> [String: Verdict] {
        let ownRaw = Set(ownWallets.compactMap(alkuGramRawTonAddress))
        var perWallet: [String: Int] = [:]
        for (_, owner) in self.owners where owner.holder == .wallet {
            if let raw = alkuGramRawTonAddress(owner.address) {
                perWallet[raw, default: 0] += 1
            }
        }
        var result: [String: Verdict] = [:]
        for (username, owner) in self.owners {
            switch owner.holder {
            case .rental:
                result[username] = .rented
            case let .onSale(venue):
                result[username] = .onSale(venue)
            case .marketappListing:
                result[username] = .marketappListing
            case .wallet:
                let raw = alkuGramRawTonAddress(owner.address) ?? owner.address
                if ownRaw.contains(raw) || (perWallet[raw] ?? 0) >= 2 {
                    result[username] = .owned
                } else {
                    result[username] = .unknown
                }
            }
        }
        return result
    }
}

private final class AlkuGramUsernameOwnershipCache {
    static let shared = AlkuGramUsernameOwnershipCache()
    
    private let lock = NSLock()
    private var values: [String: (value: AlkuGramUsernameOwnership, timestamp: Double)] = [:]
    
    func get(_ key: String) -> AlkuGramUsernameOwnership? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let entry = self.values[key], CFAbsoluteTimeGetCurrent() - entry.timestamp < 10.0 * 60.0 else {
            return nil
        }
        return entry.value
    }
    
    func set(_ key: String, value: AlkuGramUsernameOwnership) {
        self.lock.lock()
        self.values[key] = (value, CFAbsoluteTimeGetCurrent())
        self.lock.unlock()
    }
}

/// The holder kind of an account from toncenter: a standard wallet (or an undeployed address) is a wallet; a sale
/// contract or a Marketapp listing is a sale; a highload v2 wallet, a known rental contract or any other contract is a
/// rental.
private func alkuGramHolderKind(address: String) -> Signal<AlkuGramUsernameOwnership.Holder?, NoError> {
    return alkuGramNftHolderKind(address: address)
    |> map { kind -> AlkuGramUsernameOwnership.Holder? in
        switch kind {
        case .none:
            return nil
        case .wallet:
            return .wallet
        case .rental, .contract:
            return .rental
        case let .onSale(venue):
            return .onSale(venue)
        case .marketappListing:
            return .marketappListing
        }
    }
}

public func alkuGramUsernameOwnership(usernames: [String]) -> Signal<AlkuGramUsernameOwnership?, NoError> {
    let names = Array(Set(usernames.map { $0.lowercased() })).sorted()
    if names.isEmpty {
        return .single(nil)
    }
    let key = names.joined(separator: ",")
    if let cached = AlkuGramUsernameOwnershipCache.shared.get(key) {
        return .single(cached)
    }
    return combineLatest(names.map { name in
        return alkuGramFragmentLot(path: "username/\(name)") |> map { (name, $0) }
    })
    |> mapToSignal { pairs -> Signal<AlkuGramUsernameOwnership?, NoError> in
        var addressByName: [String: String] = [:]
        var saleByName: [String: AlkuGramNftSaleVenue] = [:]
        for (name, lot) in pairs {
            if let sale = lot?.sale {
                saleByName[name] = sale
            } else if let address = lot?.owner {
                addressByName[name] = address
            }
        }
        if addressByName.isEmpty && saleByName.isEmpty {
            return .single(nil)
        }
        if addressByName.isEmpty {
            return .single(AlkuGramUsernameOwnership(owners: saleByName.mapValues { ("", .onSale($0)) }))
        }
        let addresses = Array(Set(addressByName.values))
        return combineLatest(addresses.map { address in
            return alkuGramHolderKind(address: address) |> map { (address, $0) }
        })
        |> map { kinds -> AlkuGramUsernameOwnership? in
            var holderByAddress: [String: AlkuGramUsernameOwnership.Holder] = [:]
            for (address, kind) in kinds {
                if let kind {
                    holderByAddress[address] = kind
                }
            }
            var owners: [String: (address: String, holder: AlkuGramUsernameOwnership.Holder)] = [:]
            for (name, address) in addressByName {
                if let holder = holderByAddress[address] {
                    owners[name] = (address, holder)
                }
            }
            for (name, sale) in saleByName {
                owners[name] = ("", .onSale(sale))
            }
            if owners.isEmpty {
                return nil
            }
            return AlkuGramUsernameOwnership(owners: owners)
        }
    }
    |> afterNext { value in
        if let value {
            AlkuGramUsernameOwnershipCache.shared.set(key, value: value)
        }
    }
}

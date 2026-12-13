import Foundation
import CommonCrypto
import HiddenSpaceArgon2
import SwiftSignalKit
import TelegramCore

/// AlkuGram: which Telegram users use AlkuGram, from AlkuGram's registry on the push relay's server (the same registry
/// as iOS and Android).
///
/// The list holds an Argon2id hash of each registered user id (password "alkugram-presence-v2:<id>", salt
/// "alkugram-presence-v2", 19 MiB, 2 iterations, 32 bytes as 64 hex characters). Clients download the whole list,
/// refreshed at most every few hours and answered with 304 when unchanged, and check people on the device, so showing
/// a badge never costs a request and the server never learns whose profile is open.
///
/// Registry v3 (the relay's presence.mjs, as on iOS since build 311): every request is signed with AlkuGram's client
/// key (`X-Alk-Sig`, `AlkuGramClientKey`, a git-ignored file written by scripts/alkugram-secrets.sh), and an account
/// proves who it is with signed @AlkuHelperbot web view data (the hidden messages' proof), traded for a token at
/// POST /presence/session. The server derives the hash from that proven id, so an account can only add or remove
/// itself; reading the list needs the token.
public final class AlkuGramPresence {
    public static let shared = AlkuGramPresence()
    public static let didChangeNotification = Notification.Name("AlkuGramPresenceDidChange")
    /// The iOS setting's key: whether this user's accounts are registered (and so marked for others).
    public static let enabledKey = "alkugram.showAlkuGramPresence"

    private static let registryUrl = "https://push.alkugram.lol/presence"
    private static let refreshInterval: TimeInterval = 3.0 * 60.0 * 60.0
    private static let registrationInterval: TimeInterval = 24.0 * 60.0 * 60.0

    private let defaults = UserDefaults.standard
    private let hashes = Atomic<Set<String>>(value: Set())
    private let queue = DispatchQueue(label: "alkugram.presence")
    private var isRefreshing = false
    private var activeObserver: NSObjectProtocol?
    private static let hashLock = NSLock()
    private static var hashCache: [Int64: String] = [:]
    /// This Mac's signed-in accounts seen this launch. On `queue`.
    private var accounts: [Int64: TelegramEngine] = [:]
    private let sessionDisposables = DisposableSet()

    private enum Key {
        static let list = "alkugram.presence.list"
        static let etag = "alkugram.presence.etag"
        static let fetchedAt = "alkugram.presence.fetchedAt"
        static let registered = "alkugram.presence.registered"
        static let registeredV3 = "alkugram.presence.registeredV3"
        static let token = "alkugram.presence.token"
        static let tokenExpires = "alkugram.presence.tokenExpires"
    }

    private init() {
        if let list = self.defaults.array(forKey: Key.list) as? [String] {
            let _ = self.hashes.swap(Set(list.filter(AlkuGramPresence.isPresenceHash)))
        }
    }

    public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            AlkuGramPresence.shared.queue.async {
                AlkuGramPresence.shared.updateRegistration(enabled: newValue)
            }
        }
    }

    /// An account became active: registered when the setting allows, and the list read with its token.
    public func accountStarted(userId: Int64, engine: TelegramEngine) {
        self.setup()
        self.queue.async {
            self.accounts[userId] = engine
            self.updateRegistration(enabled: AlkuGramPresence.isEnabled)
        }
    }

    /// Refreshes the list now and whenever the app becomes active.
    public func setup() {
        DispatchQueue.main.async {
            guard self.activeObserver == nil else { return }
            self.refreshIfNeeded()
            self.activeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("NSApplicationDidBecomeActiveNotification"), object: nil, queue: .main, using: { [weak self] _ in
                self?.refreshIfNeeded()
            })
        }
    }

    /// 64 lowercase hex characters, Argon2id. Nil if the hash itself fails. Cached per id.
    public static func presenceHash(userId: Int64) -> String? {
        self.hashLock.lock()
        if let cached = self.hashCache[userId] {
            self.hashLock.unlock()
            return cached
        }
        self.hashLock.unlock()
        let password = Array("alkugram-presence-v2:\(userId)".utf8)
        let salt = Array("alkugram-presence-v2".utf8)
        var output = [UInt8](repeating: 0, count: 32)
        let status = argon2id_hash_raw(2, 19456, 1, password, password.count, salt, salt.count, &output, output.count)
        guard status == 0 else {
            return nil
        }
        let hex = self.hexBytes(output)
        self.hashLock.lock()
        self.hashCache[userId] = hex
        self.hashLock.unlock()
        return hex
    }

    private static func hexBytes(_ bytes: [UInt8]) -> String {
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func isPresenceHash(_ value: String) -> Bool {
        guard value.count == 64 else {
            return false
        }
        return value.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }

    /// Whether this Telegram user uses AlkuGram. Safe from any thread; the first call for an id takes the
    /// memory-hard hash (tens of milliseconds).
    public func isAlkuGramUser(userId: Int64) -> Bool {
        guard self.hashes.with({ !$0.isEmpty }), let hash = AlkuGramPresence.presenceHash(userId: userId) else {
            return false
        }
        return self.hashes.with { $0.contains(hash) }
    }

    /// The cached answer only: false until the id was hashed once (then `didChangeNotification` is posted).
    public func isKnownAlkuGramUser(userId: Int64) -> Bool {
        AlkuGramPresence.hashLock.lock()
        let hash = AlkuGramPresence.hashCache[userId]
        AlkuGramPresence.hashLock.unlock()
        guard let hash else {
            self.queue.async {
                if AlkuGramPresence.presenceHash(userId: userId) != nil {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: AlkuGramPresence.didChangeNotification, object: nil)
                    }
                }
            }
            return false
        }
        return self.hashes.with { $0.contains(hash) }
    }

    /// Downloads the registry when the cached copy is older than a few hours (or always, with `force`). Needs a token.
    public func refreshIfNeeded(force: Bool = false) {
        self.queue.async {
            let fetchedAt = self.defaults.double(forKey: Key.fetchedAt)
            guard !self.isRefreshing, force || Date().timeIntervalSince1970 - fetchedAt > AlkuGramPresence.refreshInterval, let url = URL(string: AlkuGramPresence.registryUrl), let token = self.validToken() else {
                return
            }
            self.isRefreshing = true
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
            AlkuGramPresence.sign(&request, method: "GET", path: "/presence")
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            if let etag = self.defaults.string(forKey: Key.etag), self.hashes.with({ !$0.isEmpty }) {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
                self.queue.async {
                    self.isRefreshing = false
                    guard let response = response as? HTTPURLResponse else {
                        return
                    }
                    if response.statusCode == 304 {
                        self.defaults.set(Date().timeIntervalSince1970, forKey: Key.fetchedAt)
                        return
                    }
                    if response.statusCode == 401 {
                        // The token expired or the server's secret changed: the next registration pass gets a new one.
                        self.defaults.removeObject(forKey: Key.token)
                        self.defaults.removeObject(forKey: Key.tokenExpires)
                        return
                    }
                    guard response.statusCode == 200, let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = object["h"] as? [String] else {
                        return
                    }
                    let accepted = list.filter(AlkuGramPresence.isPresenceHash)
                    let updated = Set(accepted)
                    self.defaults.set(accepted, forKey: Key.list)
                    self.defaults.set(response.value(forHTTPHeaderField: "Etag"), forKey: Key.etag)
                    self.defaults.set(Date().timeIntervalSince1970, forKey: Key.fetchedAt)
                    let previous = self.hashes.swap(updated)
                    if previous != updated {
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: AlkuGramPresence.didChangeNotification, object: nil)
                        }
                    }
                }
            }).resume()
        }
    }

    /// The token from the last session, unless it expires within a day.
    private func validToken() -> String? {
        guard let token = self.defaults.string(forKey: Key.token), self.defaults.double(forKey: Key.tokenExpires) - Date().timeIntervalSince1970 > 24.0 * 60.0 * 60.0 else {
            return nil
        }
        return token
    }

    /// `X-Alk-Sig: <unix time>.<hex HMAC-SHA256(client key, "<METHOD>\n<path>\n<unix time>")>`.
    private static func sign(_ request: inout URLRequest, method: String, path: String) {
        let time = String(Int(Date().timeIntervalSince1970))
        let message = Array("\(method)\n\(path)\n\(time)".utf8)
        let key = AlkuGramClientKey.bytes
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), key, key.count, message, message.count, &mac)
        request.setValue(time + "." + self.hexBytes(mac), forHTTPHeaderField: "X-Alk-Sig")
    }

    private enum SessionAction {
        case register
        case unregister
        case tokenOnly

        var body: [String: Any] {
            switch self {
            case .register:
                return ["register": true]
            case .unregister:
                return ["unregister": true]
            case .tokenOnly:
                return [:]
            }
        }
    }

    /// Trades the account's signed web view data for a token, registering or removing the account on the way.
    /// Completes on `queue` with whether the server took it.
    private func session(engine: TelegramEngine, action: SessionAction, completion: @escaping (Bool) -> Void) -> Disposable {
        let initDataSignal: Signal<String?, NoError>
        if #available(macOS 10.15, *) {
            initDataSignal = AlkuGramHidden.shared.signedInitData(engine: engine, startParam: nil)
        } else {
            initDataSignal = .single(nil)
        }
        return (initDataSignal |> take(1)).start(next: { initData in
            guard let initData, let url = URL(string: AlkuGramPresence.registryUrl + "/session") else {
                self.queue.async {
                    completion(false)
                }
                return
            }
            var body = action.body
            body["initData"] = initData
            var request = URLRequest(url: url, timeoutInterval: 30.0)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            AlkuGramPresence.sign(&request, method: "POST", path: "/presence/session")
            URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
                self.queue.async {
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let token = object["token"] as? String else {
                        completion(false)
                        return
                    }
                    let lifetime = (object["expires"] as? Double) ?? 0.0
                    self.defaults.set(token, forKey: Key.token)
                    self.defaults.set(Date().timeIntervalSince1970 + lifetime, forKey: Key.tokenExpires)
                    completion(true)
                }
            }).resume()
        })
    }

    /// On `queue`. Registers this Mac's accounts (when `enabled`) or removes them, proving each with Telegram's
    /// signature. A registration is renewed at most once a day; an account turned off is removed once while it is
    /// still signed in. With nothing to register, one account still fetches a token, so the list can be read.
    private func updateRegistration(enabled: Bool) {
        // Hashes registered by builds before v3 are dropped by the server; forget them.
        self.defaults.removeObject(forKey: Key.registered)
        var registered = (self.defaults.dictionary(forKey: Key.registeredV3) as? [String: Double]) ?? [:]
        let now = Date().timeIntervalSince1970
        var tasks: [(String, TelegramEngine, SessionAction)] = []
        for (userId, engine) in self.accounts {
            let key = String(userId)
            if enabled {
                if now - (registered[key] ?? 0.0) > AlkuGramPresence.registrationInterval {
                    tasks.append((key, engine, .register))
                    // Not asked again while this pass is in flight; a failure clears it below.
                    registered[key] = now
                }
            } else if registered[key] != nil {
                tasks.append((key, engine, .unregister))
            }
        }
        self.defaults.set(registered, forKey: Key.registeredV3)
        if tasks.isEmpty, self.validToken() == nil, let first = self.accounts.first {
            tasks.append((String(first.key), first.value, .tokenOnly))
        }
        for (key, engine, action) in tasks {
            self.sessionDisposables.add(self.session(engine: engine, action: action, completion: { success in
                var registered = (self.defaults.dictionary(forKey: Key.registeredV3) as? [String: Double]) ?? [:]
                switch action {
                case .register:
                    registered[key] = success ? Date().timeIntervalSince1970 : nil
                case .unregister:
                    if success {
                        registered[key] = nil
                    }
                case .tokenOnly:
                    break
                }
                self.defaults.set(registered, forKey: Key.registeredV3)
                if success {
                    self.refreshIfNeeded(force: true)
                }
            }))
        }
    }
}

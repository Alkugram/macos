import Foundation
import HiddenSpaceArgon2
import SwiftSignalKit

/// AlkuGram: which Telegram users use AlkuGram, from AlkuGram's registry on the push relay's server (the same registry
/// as iOS and Android).
///
/// An account that allows it registers an Argon2id hash of its user id (password "alkugram-presence-v2:<id>", salt
/// "alkugram-presence-v2", 19 MiB, 2 iterations, 32 bytes as 64 hex characters). Clients download the whole list of
/// hashes, refreshed at most every few hours and answered with 304 when unchanged, and check people on the device, so
/// showing a badge never costs a request and the server never learns whose profile is open.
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

    private enum Key {
        static let list = "alkugram.presence.list"
        static let etag = "alkugram.presence.etag"
        static let fetchedAt = "alkugram.presence.fetchedAt"
        static let registered = "alkugram.presence.registered"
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
            AlkuGramPresence.shared.updateRegistration(userIds: AlkuGramPresence.shared.accountUserIds.with { Array($0) }, enabled: newValue)
        }
    }

    /// This Mac's signed-in accounts that were registered this launch.
    public let accountUserIds = Atomic<Set<Int64>>(value: Set())

    /// An account became active: registered when the setting allows.
    public func accountStarted(userId: Int64) {
        let _ = self.accountUserIds.modify { var value = $0; value.insert(userId); return value }
        self.setup()
        self.updateRegistration(userIds: [userId], enabled: AlkuGramPresence.isEnabled)
    }

    /// Refreshes the list now and whenever the app becomes active.
    public func setup() {
        guard self.activeObserver == nil else { return }
        self.refreshIfNeeded()
        self.activeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("NSApplicationDidBecomeActiveNotification"), object: nil, queue: .main, using: { [weak self] _ in
            self?.refreshIfNeeded()
        })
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
        let hex = output.map { String(format: "%02x", $0) }.joined()
        self.hashLock.lock()
        self.hashCache[userId] = hex
        self.hashLock.unlock()
        return hex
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

    /// Downloads the registry when the cached copy is older than a few hours (or always, with `force`).
    public func refreshIfNeeded(force: Bool = false) {
        self.queue.async {
            let fetchedAt = self.defaults.double(forKey: Key.fetchedAt)
            guard !self.isRefreshing, force || Date().timeIntervalSince1970 - fetchedAt > AlkuGramPresence.refreshInterval, let url = URL(string: AlkuGramPresence.registryUrl) else {
                return
            }
            self.isRefreshing = true
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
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

    /// Registers these accounts (when enabled) or removes the ones registered before. A registration is repeated at
    /// most once a day.
    public func updateRegistration(userIds: [Int64], enabled: Bool) {
        self.queue.async {
            var registered = (self.defaults.dictionary(forKey: Key.registered) as? [String: Double]) ?? [:]
            let now = Date().timeIntervalSince1970
            let wanted = enabled ? Set(userIds.compactMap { AlkuGramPresence.presenceHash(userId: $0) }) : Set()
            var requests: [(String, String)] = []
            for hash in wanted where now - (registered[hash] ?? 0.0) > AlkuGramPresence.registrationInterval {
                requests.append(("PUT", hash))
                registered[hash] = now
            }
            // Only this Mac's own accounts are retracted here: an account signed in on another device stays.
            if !enabled {
                for hash in registered.keys {
                    requests.append(("DELETE", hash))
                    registered[hash] = nil
                }
            }
            guard !requests.isEmpty else {
                return
            }
            self.defaults.set(registered, forKey: Key.registered)
            for (method, hash) in requests {
                guard let url = URL(string: AlkuGramPresence.registryUrl + "/" + hash) else {
                    continue
                }
                var request = URLRequest(url: url, timeoutInterval: 20.0)
                request.httpMethod = method
                URLSession.shared.dataTask(with: request, completionHandler: { _, response, _ in
                    if (response as? HTTPURLResponse)?.statusCode != 204 {
                        self.queue.async {
                            var registered = (self.defaults.dictionary(forKey: Key.registered) as? [String: Double]) ?? [:]
                            registered[hash] = method == "PUT" ? nil : 0.0
                            self.defaults.set(registered, forKey: Key.registered)
                        }
                    } else if method == "PUT" {
                        self.refreshIfNeeded(force: true)
                    }
                }).resume()
            }
        }
    }
}

import Foundation
import Security
import CryptoKit
import SwiftSignalKit
import TelegramCore

/// AlkuGram hidden messages on the app side: this device's key pair per account (Keychain), its publication in the
/// key directory (`push.alkugram.lol/keys`, proven by @AlkuHelperbot's signed web view data), lookups of other users'
/// keys, the keys seen first per user (to warn when they change) and the chats that are in hidden mode.
/// The format itself is `AlkuGramHiddenCrypto`.
@available(macOS 10.15, *)
public final class AlkuGramHidden {
    public static let shared = AlkuGramHidden()
    public static let didChangeNotification = Notification.Name("AlkuGramHiddenDidChange")

    static let directoryUrl = "https://push.alkugram.lol/keys"
    static let botUsername = "AlkuHelperbot"
    private static let registrationInterval: TimeInterval = 3.0 * 24.0 * 60.0 * 60.0
    private static let lookupTtl: TimeInterval = 10.0 * 60.0

    private let defaults = UserDefaults.standard
    private let queue = Queue(name: "alkugram.hidden")
    private let privateKeysCache = Atomic<[Int64: [Curve25519.KeyAgreement.PrivateKey]]>(value: [:])
    private let lookupCache = Atomic<[Int64: (keys: [Data], time: Double)]>(value: [:])
    private let revealCache = Atomic<[String: String?]>(value: [:])
    private let hiddenModePeers = Atomic<Set<Int64>>(value: Set())
    private var registering = Set<Int64>()
    private let lastCovers = Atomic<[Int64: String]>(value: [:])

    private enum Key {
        static let enabled = "alkugram.hidden.enabled"
        static let revealOnHold = "alkugram.hidden.revealOnHold"
        static let registeredAt = "alkugram.hidden.registeredAt."
        static let pinned = "alkugram.hidden.pinned."
        static let modePeers = "alkugram.hidden.modePeers"
        static let coverPools = "alkugram.hidden.coverPools"
        static let matchCovers = "alkugram.hidden.matchCovers"
    }

    private init() {
        if let list = self.defaults.array(forKey: Key.modePeers) as? [String] {
            let _ = self.hiddenModePeers.swap(Set(list.compactMap { Int64($0) }))
        }
    }

    // MARK: Settings

    /// Off removes this device's keys from the directory: nobody can send it hidden messages any more.
    public var isEnabled: Bool {
        get { self.defaults.object(forKey: Key.enabled) as? Bool ?? true }
        set {
            self.defaults.set(newValue, forKey: Key.enabled)
            NotificationCenter.default.post(name: AlkuGramHidden.didChangeNotification, object: nil)
        }
    }

    /// Hidden texts are drawn blurred until held, against someone looking at the screen.
    public var revealOnHold: Bool {
        get { self.defaults.bool(forKey: Key.revealOnHold) }
        set {
            self.defaults.set(newValue, forKey: Key.revealOnHold)
            NotificationCenter.default.post(name: AlkuGramHidden.didChangeNotification, object: nil)
        }
    }

    // MARK: Cover text

    /// What everyone else sees instead of a hidden text. With `matchCovers` on, the pool is chosen by what the hidden
    /// text roughly is (a question gets "хм", a greeting "привет"), so the cover fits the conversation a little.
    public enum CoverMood: String, CaseIterable {
        case question, laugh, agree, refuse, greeting, farewell, thanks, long, neutral

        public var title: String {
            switch self {
            case .question: return alkuL("На вопрос", "Question", "问题", "سؤال")
            case .laugh: return alkuL("На смешное", "Something funny", "搞笑的", "شيء مضحك")
            case .agree: return alkuL("Согласие", "Agreeing", "同意", "موافقة")
            case .refuse: return alkuL("Отказ", "Refusing", "拒绝", "رفض")
            case .greeting: return alkuL("Приветствие", "Greeting", "问候", "تحية")
            case .farewell: return alkuL("Прощание", "Goodbye", "告别", "وداع")
            case .thanks: return alkuL("Благодарность", "Thanks", "感谢", "شكراً")
            case .long: return alkuL("Длинный текст", "Long text", "长文本", "نص طويل")
            case .neutral: return alkuL("Остальное", "Everything else", "其他", "كل ما عدا ذلك")
            }
        }

        public var defaultWords: [String] {
            let words: String
            switch self {
            case .question: words = alkuL("хм|🤔|не знаю|сейчас гляну|а что?|дай подумать", "hmm|🤔|not sure|let me check|why?|let me think", "嗯|🤔|不确定|我看看|为什么？|让我想想", "همم|🤔|مو متأكد|خلني أشوف|ليش؟|خلني أفكر")
            case .laugh: words = alkuL("😂|ахах|🤣|ну ты даёшь|смешно", "😂|haha|🤣|lol|funny", "😂|哈哈|🤣|绝了|好笑", "😂|ههه|🤣|لول|مضحك")
            case .agree: words = alkuL("👍|ок|да|ага|договорились|хорошо", "👍|ok|yes|yeah|deal|sure", "👍|行|好|嗯|成交|没问题", "👍|تمام|نعم|آه|اتفقنا|أكيد")
            case .refuse: words = alkuL("не|неа|не сейчас|посмотрим|потом", "no|nah|not now|we'll see|later", "不|不了|现在不行|再看看|以后", "لا|لأ|ليس الآن|نشوف|لاحقًا")
            case .greeting: words = alkuL("привет|хай|👋|здарова|приветик", "hi|hey|👋|hello|yo", "嗨|嘿|👋|你好|哟", "مرحبا|أهلا|👋|سلام|يا")
            case .farewell: words = alkuL("пока|до связи|👋|спокойной|давай", "bye|talk later|👋|night|see ya", "拜|回头聊|👋|晚安|再见", "باي|نتواصل|👋|تصبح على خير|يلا")
            case .thanks: words = alkuL("спасибо|🙏|благодарю|спс", "thanks|🙏|thank you|thx", "谢谢|🙏|感谢|谢了", "شكرًا|🙏|أشكرك|ثانكس")
            case .long: words = alkuL("потом расскажу|долго объяснять|понял|ладно", "tell you later|long story|got it|alright", "回头说|说来话长|懂了|好吧", "أقول لك لاحقًا|قصة طويلة|فهمت|تمام")
            case .neutral: words = alkuL("ок|понял|ладно|норм|ага|хорошо", "ok|got it|alright|fine|yeah|sure", "行|懂了|好吧|还行|嗯|没问题", "تمام|فهمت|حسنًا|ماشي|آه|أكيد")
            }
            return words.components(separatedBy: "|")
        }

        /// A rough guess from keywords in both Russian and English; anything unrecognised is `.neutral`.
        public static func of(_ text: String) -> CoverMood {
            let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let words = lower.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
            let first = words.first ?? ""
            let firstTwo = words.prefix(2).joined(separator: " ")
            func starts(_ list: [String]) -> Bool {
                return list.contains(where: { $0.contains(" ") ? firstTwo == $0 : first == $0 || (first.hasPrefix($0) && $0.count >= 6) })
            }
            func has(_ list: [String]) -> Bool {
                return list.contains(where: { lower.contains($0) })
            }
            if starts(["привет", "приветик", "здравствуй", "здравствуйте", "здарова", "здорово", "хай", "салют", "добрый день", "добрый вечер", "доброе утро", "hi", "hello", "hey", "yo", "good morning", "good evening"]) || has(["你好", "您好", "مرحبا", "أهلا", "السلام"]) {
                return .greeting
            }
            if has(["спокойной ночи", "до завтра", "до встречи", "до связи", "good night", "see you", "goodbye", "再见", "晚安", "مع السلامة", "إلى اللقاء"]) || starts(["пока", "споки", "bye"]) {
                return .farewell
            }
            if has(["спасиб", "благодар", "thank", "thx", "谢谢", "感谢", "شكرا"]) || starts(["спс"]) {
                return .thanks
            }
            // Short slang only as whole words: "ору" is inside "которую", "ржу" inside "держу", "lol" inside "lollipop".
            if has(["😂", "🤣", "😆", "😹", "ахах", "хаха", "аха-ха", "哈哈", "هههه"]) || words.contains(where: { ["lol", "lmao", "ржу", "ору", "ржака", "орнул", "угар"].contains($0) }) {
                return .laugh
            }
            if lower.contains("?") || lower.contains("？") || lower.contains("؟") || lower.contains("吗") || starts(["кто", "что", "чё", "че", "где", "когда", "почему", "зачем", "как", "сколько", "какой", "какая", "какое", "какие", "чей", "куда", "откуда", "можно", "who", "what", "where", "when", "why", "how", "can", "could", "would", "should", "do", "does", "did", "is", "are"]) {
                return .question
            }
            if starts(["нет", "неа", "no", "nope", "nah"]) || has(["не могу", "не буду", "не хочу", "не получится", "can't", "cannot", "won't", "不行", "不要", "لا أريد", "لن"]) {
                return .refuse
            }
            if starts(["да", "ок", "окей", "ага", "угу", "конечно", "согласен", "согласна", "давай", "го", "хорошо", "yes", "yeah", "yep", "ok", "okay", "sure", "deal"]) || has(["👍", "👌", "好的", "可以", "نعم", "حاضر"]) {
                return .agree
            }
            if text.count > 160 {
                return .long
            }
            return .neutral
        }
    }

    /// On (the default), the cover pool follows what the hidden text roughly is; off, every pool is one list.
    public var matchCovers: Bool {
        get { self.defaults.object(forKey: Key.matchCovers) as? Bool ?? true }
        set {
            self.defaults.set(newValue, forKey: Key.matchCovers)
            NotificationCenter.default.post(name: AlkuGramHidden.didChangeNotification, object: nil)
        }
    }

    public func coverWords(_ mood: CoverMood) -> [String] {
        let stored = (self.defaults.dictionary(forKey: Key.coverPools) as? [String: [String]])?[mood.rawValue]?.filter { !$0.isEmpty } ?? []
        return stored.isEmpty ? mood.defaultWords : stored
    }

    public func isCustomCoverWords(_ mood: CoverMood) -> Bool {
        return (self.defaults.dictionary(forKey: Key.coverPools) as? [String: [String]])?[mood.rawValue] != nil
    }

    /// An empty list restores the default words.
    public func setCoverWords(_ mood: CoverMood, _ words: [String]) {
        var pools = (self.defaults.dictionary(forKey: Key.coverPools) as? [String: [String]]) ?? [:]
        let words = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        pools[mood.rawValue] = words.isEmpty ? nil : words
        self.defaults.set(pools, forKey: Key.coverPools)
        NotificationCenter.default.post(name: AlkuGramHidden.didChangeNotification, object: nil)
    }

    public func resetCoverWords() {
        self.defaults.removeObject(forKey: Key.coverPools)
        NotificationCenter.default.post(name: AlkuGramHidden.didChangeNotification, object: nil)
    }

    /// A cover for `hiddenText` in chat `peerId`, never the one sent there just before (unless the pool has one word).
    public func cover(for hiddenText: String, peerId: EnginePeer.Id) -> String {
        var pool: [String]
        if self.matchCovers {
            pool = self.coverWords(CoverMood.of(hiddenText))
        } else {
            pool = []
            for mood in CoverMood.allCases {
                for word in self.coverWords(mood) where !pool.contains(word) {
                    pool.append(word)
                }
            }
        }
        let key = peerId.toInt64()
        let previous = self.lastCovers.with { $0[key] }
        if pool.count > 1, let previous {
            pool.removeAll(where: { $0 == previous })
        }
        let cover = pool.randomElement() ?? "ок"
        let _ = self.lastCovers.modify { var value = $0; value[key] = cover; return value }
        return cover
    }

    // MARK: Hidden mode per chat

    private func modeKey(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) -> Int64 {
        // One account's chat with id X and another account's chat with id X stay separate.
        return peerId.toInt64() ^ (accountPeerId.id._internalGetInt64Value() &* Int64(bitPattern: 0x9E3779B97F4A7C15))
    }

    public func isHiddenMode(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) -> Bool {
        let key = self.modeKey(accountPeerId: accountPeerId, peerId: peerId)
        return self.hiddenModePeers.with { $0.contains(key) }
    }

    public func setHiddenMode(_ value: Bool, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) {
        let key = self.modeKey(accountPeerId: accountPeerId, peerId: peerId)
        let updated = self.hiddenModePeers.modify { current in
            var current = current
            if value {
                current.insert(key)
            } else {
                current.remove(key)
            }
            return current
        }
        self.defaults.set(updated.map { String($0) }, forKey: Key.modePeers)
        NotificationCenter.default.post(name: AlkuGramHidden.didChangeNotification, object: nil)
    }

    // MARK: This device's keys

    private static let keychainService = "alkugram.hidden.identity"

    private func loadPrivateKey(accountUserId: Int64) -> Curve25519.KeyAgreement.PrivateKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AlkuGramHidden.keychainService,
            kSecAttrAccount as String: "\(accountUserId)",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
    }

    private func storePrivateKey(_ key: Curve25519.KeyAgreement.PrivateKey, accountUserId: Int64) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AlkuGramHidden.keychainService,
            kSecAttrAccount as String: "\(accountUserId)"
        ]
        SecItemDelete(base as CFDictionary)
        var item = base
        item[kSecValueData as String] = key.rawRepresentation
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// The account's private key on this device, made on first use.
    public func identity(accountPeerId: EnginePeer.Id) -> Curve25519.KeyAgreement.PrivateKey? {
        let userId = accountPeerId.id._internalGetInt64Value()
        if let cached = self.privateKeysCache.with({ $0[userId]?.first }) {
            return cached
        }
        var key = self.loadPrivateKey(accountUserId: userId)
        if key == nil {
            let created = Curve25519.KeyAgreement.PrivateKey()
            if self.storePrivateKey(created, accountUserId: userId) {
                key = created
            }
        }
        if let key {
            let _ = self.privateKeysCache.modify { current in
                var current = current
                current[userId] = [key]
                return current
            }
        }
        return key
    }

    /// The keys this device can open payloads with. Never creates one: opening runs during message layout.
    public func privateKeys(accountPeerId: EnginePeer.Id) -> [Curve25519.KeyAgreement.PrivateKey] {
        let userId = accountPeerId.id._internalGetInt64Value()
        if let cached = self.privateKeysCache.with({ $0[userId] }) {
            return cached
        }
        let keys = self.loadPrivateKey(accountUserId: userId).map { [$0] } ?? []
        let _ = self.privateKeysCache.modify { current in
            var current = current
            current[userId] = keys
            return current
        }
        return keys
    }

    // MARK: Reading

    /// The hidden text of a message this device can read, or nil. Cached per text, cheap to call from layout.
    public func reveal(text: String, accountPeerId: EnginePeer.Id) -> (cover: String, hidden: String)? {
        guard AlkuGramHiddenCrypto.containsPayload(text) else {
            return nil
        }
        let cacheKey = "\(accountPeerId.toInt64()):\(text)"
        if let cached = self.revealCache.with({ $0[cacheKey] }) {
            guard let hidden = cached else {
                return nil
            }
            return (AlkuGramHiddenCrypto.coverOnly(text), hidden)
        }
        let result = AlkuGramHiddenCrypto.reveal(text, privateKeys: self.privateKeys(accountPeerId: accountPeerId))
        let _ = self.revealCache.modify { current in
            var current = current
            if current.count > 2000 {
                current.removeAll()
            }
            current[cacheKey] = .some(result?.hidden)
            return current
        }
        return result
    }

    /// Like `reveal(text:accountPeerId:)` with the keys of every account this Mac has loaded (the Mac's message rows
    /// don't know their account).
    public func revealAny(text: String) -> (cover: String, hidden: String)? {
        guard AlkuGramHiddenCrypto.containsPayload(text) else {
            return nil
        }
        let cacheKey = "any:\(text)"
        if let cached = self.revealCache.with({ $0[cacheKey] }) {
            guard let hidden = cached else {
                return nil
            }
            return (AlkuGramHiddenCrypto.coverOnly(text), hidden)
        }
        let keys = self.privateKeysCache.with { $0.values.flatMap { $0 } }
        let result = AlkuGramHiddenCrypto.reveal(text, privateKeys: keys)
        let _ = self.revealCache.modify { current in
            var current = current
            if current.count > 2000 {
                current.removeAll()
            }
            current[cacheKey] = .some(result?.hidden)
            return current
        }
        return result
    }

    // MARK: Writing

    /// The message text to send: `cover` with `hiddenText` sealed for `recipients` after it. Nil when it would not
    /// fit into one message or a key is malformed.
    public func compose(cover: String, hiddenText: String, recipients: [Data]) -> String? {
        if AlkuGramHiddenCrypto.composedLength(cover: cover, hiddenText: hiddenText, recipientCount: recipients.count) > 4000 {
            return nil
        }
        return try? AlkuGramHiddenCrypto.compose(cover: cover, hiddenText: hiddenText, recipients: recipients)
    }

    public static var maxRecipients: Int {
        return AlkuGramHiddenCrypto.maxRecipients
    }

    public static func coverOnly(_ text: String) -> String {
        return AlkuGramHiddenCrypto.coverOnly(text)
    }

    public static func containsPayload(_ text: String) -> Bool {
        return AlkuGramHiddenCrypto.containsPayload(text)
    }

    // MARK: Directory

    private func post(_ path: String, body: [String: Any], completion: @escaping (Int, Any?) -> Void) {
        guard let url = URL(string: AlkuGramHidden.directoryUrl + path), let data = try? JSONSerialization.data(withJSONObject: body) else {
            completion(0, nil)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            completion(status, json)
        }).resume()
    }

    /// Lowercase hex of a raw 32-byte key. Telegram signs this as the web view's start parameter.
    private static func keyStartParam(_ key: Data) -> String {
        return key.map { String(format: "%02x", $0) }.joined()
    }

    /// Signed @AlkuHelperbot web view data for the account, which the directory accepts as proof of the user id.
    /// `startParam` is the hex of the public key being registered, so the signature cannot be reused for another key.
    /// Also the "Alk" registry's proof (`AlkuGramPresence`), with no start parameter.
    func signedInitData(engine: TelegramEngine, startParam: String?) -> Signal<String?, NoError> {
        return engine.peers.resolvePeerByName(name: AlkuGramHidden.botUsername, referrer: nil)
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            if case let .result(peer) = result {
                return .single(peer)
            }
            return .complete()
        }
        |> take(1)
        |> mapToSignal { peer -> Signal<String?, NoError> in
            guard let peer, case .user = peer else {
                return .single(nil)
            }
            // A keyboard-button ("simple") web view carries no init data; an inline-button one does.
            return engine.messages.requestWebView(peerId: peer.id, botId: peer.id, url: AlkuGramHidden.directoryUrl + "/auth", payload: startParam, themeParams: nil, fromMenu: false, replyToMessageId: nil, threadId: nil)
            |> map { result -> String? in
                let initData = alkuGramHiddenInitData(url: result.url)
                Logger.shared.log("AlkuGramHidden", "web view: init data \(initData == nil ? "missing" : "present")")
                return initData
            }
            |> `catch` { error -> Signal<String?, NoError> in
                Logger.shared.log("AlkuGramHidden", "web view failed: \(error)")
                return .single(nil)
            }
        }
    }

    /// Publishes this device's key, at most every few days (or now, with `force`). Completes with whether the
    /// directory has it.
    public func registerIfNeeded(engine: TelegramEngine, force: Bool = false) -> Signal<Bool, NoError> {
        let accountPeerId = engine.account.peerId
        let userId = accountPeerId.id._internalGetInt64Value()
        let registeredKey = Key.registeredAt + "\(userId)"
        return Signal { subscriber in
            guard self.isEnabled, let identity = self.identity(accountPeerId: accountPeerId) else {
                Logger.shared.log("AlkuGramHidden", "register skipped: enabled \(self.isEnabled)")
                subscriber.putNext(false)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let publicKey = identity.publicKey.rawRepresentation.base64EncodedString()
            let startParam = AlkuGramHidden.keyStartParam(identity.publicKey.rawRepresentation)
            if !force, let stored = self.defaults.dictionary(forKey: registeredKey), stored["key"] as? String == publicKey, let time = stored["time"] as? Double, Date().timeIntervalSince1970 - time < AlkuGramHidden.registrationInterval {
                subscriber.putNext(true)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let disposable = (self.signedInitData(engine: engine, startParam: startParam)
            |> take(1)).start(next: { initData in
                guard let initData else {
                    subscriber.putNext(false)
                    subscriber.putCompletion()
                    return
                }
                self.post("/register", body: ["initData": initData, "publicKey": publicKey], completion: { status, _ in
                    Logger.shared.log("AlkuGramHidden", "register status \(status)")
                    if status == 204 {
                        self.defaults.set(["key": publicKey, "time": Date().timeIntervalSince1970], forKey: registeredKey)
                        let _ = self.lookupCache.modify { current in
                            var current = current
                            current.removeValue(forKey: userId)
                            return current
                        }
                    }
                    subscriber.putNext(status == 204)
                    subscriber.putCompletion()
                })
            })
            return disposable
        }
    }

    /// Removes this device's key from the directory (hidden messages turned off).
    public func unregister(engine: TelegramEngine) -> Signal<Bool, NoError> {
        let accountPeerId = engine.account.peerId
        let userId = accountPeerId.id._internalGetInt64Value()
        return Signal { subscriber in
            guard let identity = self.privateKeys(accountPeerId: accountPeerId).first else {
                subscriber.putNext(true)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let publicKey = identity.publicKey.rawRepresentation.base64EncodedString()
            let startParam = AlkuGramHidden.keyStartParam(identity.publicKey.rawRepresentation)
            let disposable = (self.signedInitData(engine: engine, startParam: startParam)
            |> take(1)).start(next: { initData in
                guard let initData else {
                    subscriber.putNext(false)
                    subscriber.putCompletion()
                    return
                }
                self.post("/remove", body: ["initData": initData, "publicKey": publicKey], completion: { status, _ in
                    if status == 204 {
                        self.defaults.removeObject(forKey: Key.registeredAt + "\(userId)")
                    }
                    subscriber.putNext(status == 204)
                    subscriber.putCompletion()
                })
            })
            return disposable
        }
    }

    /// Published device keys of these users (raw 32-byte keys). Users without AlkuGram hidden messages are absent.
    public func lookup(userIds: [Int64], force: Bool = false) -> Signal<[Int64: [Data]], NoError> {
        return Signal { subscriber in
            let now = Date().timeIntervalSince1970
            var result: [Int64: [Data]] = [:]
            var missing: [Int64] = []
            self.lookupCache.with { cache in
                for id in Set(userIds) {
                    if !force, let entry = cache[id], now - entry.time < AlkuGramHidden.lookupTtl {
                        if !entry.keys.isEmpty {
                            result[id] = entry.keys
                        }
                    } else {
                        missing.append(id)
                    }
                }
            }
            if missing.isEmpty {
                subscriber.putNext(result)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let chunks = stride(from: 0, to: missing.count, by: 200).map { Array(missing[$0 ..< min($0 + 200, missing.count)]) }
            var pending = chunks.count
            let lock = NSLock()
            for chunk in chunks {
                self.post("/lookup", body: ["ids": chunk.map { String($0) }], completion: { status, json in
                    lock.lock()
                    if status == 200, let json = json as? [String: [String]] {
                        let now = Date().timeIntervalSince1970
                        var found: [Int64: [Data]] = [:]
                        for (id, keys) in json {
                            if let id = Int64(id) {
                                found[id] = keys.compactMap { Data(base64Encoded: $0) }.filter { $0.count == 32 }
                            }
                        }
                        let _ = self.lookupCache.modify { current in
                            var current = current
                            for id in chunk {
                                current[id] = (found[id] ?? [], now)
                            }
                            return current
                        }
                        for (id, keys) in found where !keys.isEmpty {
                            result[id] = keys
                        }
                    }
                    pending -= 1
                    let done = pending == 0
                    lock.unlock()
                    if done {
                        subscriber.putNext(result)
                        subscriber.putCompletion()
                    }
                })
            }
            return EmptyDisposable
        }
    }

    // MARK: Key changes

    /// Compares a user's keys with the ones pinned on first sight. Returns the keys that were never seen for them
    /// before (empty on first sight, which pins them).
    public func newKeys(userId: Int64, keys: [Data], accountPeerId: EnginePeer.Id) -> [Data] {
        let storageKey = Key.pinned + "\(accountPeerId.toInt64())"
        var pinned = self.defaults.dictionary(forKey: storageKey) as? [String: [String]] ?? [:]
        let known = Set(pinned["\(userId)"] ?? [])
        let encoded = keys.map { $0.base64EncodedString() }
        if known.isEmpty {
            pinned["\(userId)"] = encoded
            self.defaults.set(pinned, forKey: storageKey)
            return []
        }
        return keys.filter { !known.contains($0.base64EncodedString()) }
    }

    /// Accepts a user's current keys as known (after the user was told about the change, or verified them).
    public func trust(userId: Int64, keys: [Data], accountPeerId: EnginePeer.Id) {
        let storageKey = Key.pinned + "\(accountPeerId.toInt64())"
        var pinned = self.defaults.dictionary(forKey: storageKey) as? [String: [String]] ?? [:]
        pinned["\(userId)"] = keys.map { $0.base64EncodedString() }
        self.defaults.set(pinned, forKey: storageKey)
    }

    /// Four emoji both people compare to be sure no key was substituted.
    public func fingerprint(accountPeerId: EnginePeer.Id, ownKeys: [Data], peerKeys: [Data]) -> [String] {
        var own = ownKeys
        if let identity = self.privateKeys(accountPeerId: accountPeerId).first, !own.contains(identity.publicKey.rawRepresentation) {
            own.append(identity.publicKey.rawRepresentation)
        }
        return AlkuGramHiddenCrypto.fingerprint(own, peerKeys)
    }
}

/// The raw `tgWebAppData` of a mini app URL's fragment.
func alkuGramHiddenInitData(url: String) -> String? {
    guard let fragmentStart = url.firstIndex(of: "#") else {
        return nil
    }
    var components = URLComponents()
    components.percentEncodedQuery = String(url[url.index(after: fragmentStart)...])
    return components.queryItems?.first(where: { $0.name == "tgWebAppData" })?.value
}

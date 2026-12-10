import Foundation
import CommonCrypto
import SwiftSignalKit
import Postbox
import TelegramCore

/// AlkuGram: exteraGram-style `.plugin` files (Python) on macOS, run by `AlkuGramPythonRuntime` (pocketpy), as on iOS.
/// Each plugin is a module `plugin_<id>` in one interpreter; the shared host module keeps the registered hooks, menu
/// items and settings. `AlkuGramPluginManager` owns the files and the enabled list and calls in here for `py-` plugins.
///
/// Not on the Mac (yet): `send_request` (the Telegram API calls answer with an error), Android-style peer records,
/// the visual effects (`alkugram_ui`) and the music player.
public final class AlkuGramPythonPlugins {
    public static let shared = AlkuGramPythonPlugins()

    var account: Account?
    var ui: AlkuGramPluginUI? { AlkuGramPluginManager.shared.ui }

    private let runtime = AlkuGramPythonRuntime.shared
    /// Guarded by the runtime's queue.
    private var errors: [String: String] = [:]
    private var loadedIds = Set<String>()
    private var hasSendHooks = false

    private let settingsKeyPrefix = "alkugram.plugins.storage."
    private let sendHookTimeoutMs: Int64 = 2000
    private let defaultTimeoutMs: Int64 = 5000

    private init() {
        self.runtime.logHandler = { text in
            Logger.shared.log("AlkuGramPython", text)
        }
        self.runtime.appHandler = { [weak self] command, payload in
            return self?.handle(command: command, payload: payload)
        }
    }

    func error(id: String) -> String? {
        return self.runtime.queue.sync { self.errors[id] }
    }

    func reload(id: String, source: String?, completion: @escaping () -> Void) {
        self.runtime.queue.async {
            self.runtime.ensureInitialized()
            if self.loadedIds.contains(id) {
                _ = self.runtime.call("unload_plugin", payload: id, timeoutMs: self.defaultTimeoutMs)
                self.loadedIds.remove(id)
            }
            self.errors.removeValue(forKey: id)
            if let initializationError = self.runtime.initializationError {
                self.errors[id] = initializationError
            } else if let source {
                let module = "plugin_" + id.replacingOccurrences(of: "-", with: "_")
                if let error = self.runtime.exec(module: module, source: AlkuGramPythonSources.prepare(source), timeoutMs: self.defaultTimeoutMs) {
                    self.errors[id] = self.explain(error, source: source)
                } else {
                    switch self.runtime.call("load_plugin", payload: alkuGramJSONString(["id": id, "module": module]), timeoutMs: self.defaultTimeoutMs) {
                    case .success:
                        self.loadedIds.insert(id)
                    case let .failure(error):
                        self.errors[id] = self.explain(error.text, source: source)
                        _ = self.runtime.call("unload_plugin", payload: id, timeoutMs: self.defaultTimeoutMs)
                    }
                }
            }
            if case let .success(value) = self.runtime.call("has_send_hooks", payload: "", timeoutMs: 1000) {
                self.hasSendHooks = !value.isEmpty
            }
            if let error = self.errors[id] {
                Logger.shared.log("AlkuGramPython", "\(id): \(error)")
            }
            DispatchQueue.main.async(execute: completion)
        }
    }

    /// Keeps the last lines of a traceback and names Android-only imports, which can't work here.
    private func explain(_ error: String, source: String) -> String {
        let lines = error.split(separator: "\n").map(String.init)
        if let usage = AlkuGramPythonPlugins.androidUsage(source) {
            return alkuL("Плагин использует Android-API (\(usage)), на Mac он не работает.", "The plugin uses an Android API (\(usage)) that doesn't exist on Mac.")
        }
        if let importLine = lines.last(where: { $0.hasPrefix("ImportError") }) {
            for prefix in AlkuGramPythonSources.androidOnlyPrefixes where importLine.contains("'\(prefix)") {
                return alkuL("Плагин использует Android-API (\(prefix)), на Mac он не работает.", "The plugin uses an Android API (\(prefix)) that doesn't exist on Mac.")
            }
        }
        if lines.contains(where: { $0.contains("finally clause is not supported") }) {
            return alkuL("В плагине есть try/finally, его интерпретатор AlkuGram пока не поддерживает.", "The plugin uses try/finally, which AlkuGram's interpreter doesn't support yet.")
        }
        return lines.suffix(3).joined(separator: "\n")
    }

    /// The first Android-only module or Java bridge a plugin imports, if any.
    static func androidUsage(_ source: String) -> String? {
        for line in source.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("from ") || trimmed.hasPrefix("import ") else {
                continue
            }
            let module = trimmed.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            if module == "android" || module.hasPrefix("android.") || module.hasPrefix("androidx") || module == "hook_utils" || module.hasPrefix("com.exteragram") || module.hasPrefix("org.telegram.ui") || module.hasPrefix("org.telegram.messenger") {
                return module
            }
            if module == "java", trimmed.contains("jclass") || trimmed.contains("dynamic_proxy") {
                return "java"
            }
        }
        return nil
    }

    // MARK: - Hooks

    var hasOutgoingHooks: Bool {
        return self.runtime.queue.sync { self.hasSendHooks }
    }

    /// Runs the Python send hooks (main queue). Nil when a hook cancelled the send.
    func processOutgoing(text: String, peerId: PeerId) -> String? {
        guard self.hasOutgoingHooks else {
            return text
        }
        let payload = alkuGramJSONString(["account": 0, "peer": AlkuGramPythonPlugins.dialogId(peerId), "text": text])
        let result = self.runtime.queue.sync { self.runtime.call("on_send", payload: payload, timeoutMs: self.sendHookTimeoutMs) }
        guard case let .success(value) = result, let reply = alkuGramJSONObject(value) else {
            return text
        }
        if reply["action"] as? String == "cancel" {
            return nil
        }
        return reply["text"] as? String ?? text
    }

    func messageActions() -> [(title: String, run: (Message) -> Void)] {
        let result = self.runtime.queue.sync { () -> String? in
            guard !self.loadedIds.isEmpty, case let .success(value) = self.runtime.call("menu_items", payload: "MESSAGE_CONTEXT_MENU", timeoutMs: 1000) else {
                return nil
            }
            return value
        }
        guard let result, let items = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [[String: Any]] else {
            return []
        }
        return items.compactMap { item in
            guard let id = item["id"] as? String, let text = item["text"] as? String else {
                return nil
            }
            return (text, { [weak self] message in
                guard let self else {
                    return
                }
                let payload = alkuGramJSONString(["id": id, "message": AlkuGramPythonPlugins.messageObject(message)])
                self.runtime.queue.async {
                    _ = self.runtime.call("menu_click", payload: payload, timeoutMs: self.defaultTimeoutMs)
                }
            })
        }
    }

    // MARK: - Settings pages

    public func settingsRows(id: String) -> [[String: Any]] {
        let result = self.runtime.queue.sync { () -> String? in
            guard self.loadedIds.contains(id), case let .success(value) = self.runtime.call("settings", payload: id, timeoutMs: self.defaultTimeoutMs) else {
                return nil
            }
            return value
        }
        return result.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [[String: Any]] } ?? []
    }

    public func setSetting(id: String, key: String, value: Any) {
        let payload = alkuGramJSONString(["id": id, "key": key, "value": value])
        self.runtime.queue.async {
            _ = self.runtime.call("settings_set", payload: payload, timeoutMs: self.defaultTimeoutMs)
        }
    }

    public func clickSetting(id: String, index: Int) {
        let payload = alkuGramJSONString(["id": id, "index": index])
        self.runtime.queue.async {
            _ = self.runtime.call("settings_click", payload: payload, timeoutMs: self.defaultTimeoutMs)
        }
    }

    // MARK: - Commands from Python (on the runtime queue)

    private func handle(command: String, payload: String) -> String? {
        let request = alkuGramJSONObject(payload) ?? [:]
        switch command {
        case "log":
            let id = request["id"] as? String ?? ""
            Logger.shared.log("AlkuGramPython", "\(id) [\(request["level"] as? String ?? "info")]: \(request["text"] as? String ?? "")")
            return nil
        case "hash":
            let bytes = (request["bytes"] as? [NSNumber] ?? []).map { UInt8(truncatingIfNeeded: $0.intValue) }
            return AlkuGramPythonPlugins.digest(bytes, algorithm: (request["algorithm"] as? String ?? "").lowercased())
        case "toast":
            let text = request["text"] as? String ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.ui?.toast(text)
            }
            return nil
        case "copy":
            let text = request["text"] as? String ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.ui?.copy(text)
            }
            return nil
        case "send":
            guard let peer = (request["peer"] as? NSNumber)?.int64Value, let text = request["text"] as? String, !text.isEmpty else {
                return nil
            }
            let reply = (request["reply"] as? NSNumber)?.int32Value
            DispatchQueue.main.async { [weak self] in
                self?.send(dialogId: peer, text: text, replyToId: reply)
            }
            return nil
        case "settings_load":
            let id = request["id"] as? String ?? ""
            let values = UserDefaults.standard.dictionary(forKey: self.settingsKeyPrefix + id) ?? [:]
            return alkuGramJSONString(values)
        case "settings_save":
            let id = request["id"] as? String ?? ""
            if let values = request["values"] as? [String: Any] {
                UserDefaults.standard.set(values, forKey: self.settingsKeyPrefix + id)
            }
            return nil
        case "api":
            // send_request: the Telegram API from plugins is not on the Mac yet; the callback gets an error.
            let token = (request["token"] as? NSNumber)?.intValue ?? 0
            let text = alkuGramJSONString(["token": token, "error": "send_request is not supported on macOS yet"])
            self.runtime.queue.async {
                _ = self.runtime.call("api_result", payload: text, timeoutMs: 20000)
            }
            return nil
        case "schedule":
            guard let token = request["token"] as? Int else {
                return nil
            }
            let delay = max(0, request["delay"] as? Int ?? 0)
            self.runtime.queue.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                _ = self.runtime.call("run_scheduled", payload: "\(token)", timeoutMs: 20000)
            }
            return nil
        default:
            // Visual effects, the player, Android peer records: not on the Mac.
            return nil
        }
    }

    private static func digest(_ bytes: [UInt8], algorithm: String) -> String {
        var output: [UInt8]
        switch algorithm {
        case "md5":
            output = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
            _ = CC_MD5(bytes, CC_LONG(bytes.count), &output)
        case "sha1":
            output = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
            _ = CC_SHA1(bytes, CC_LONG(bytes.count), &output)
        case "sha256":
            output = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            _ = CC_SHA256(bytes, CC_LONG(bytes.count), &output)
        case "sha512":
            output = [UInt8](repeating: 0, count: Int(CC_SHA512_DIGEST_LENGTH))
            _ = CC_SHA512(bytes, CC_LONG(bytes.count), &output)
        default:
            return ""
        }
        return output.map { String(format: "%02x", $0) }.joined()
    }

    private func send(dialogId: Int64, text: String, replyToId: Int32?) {
        guard let account = self.account, let peerId = AlkuGramPythonPlugins.peerId(dialogId: dialogId) else {
            return
        }
        let reply = replyToId.flatMap { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0), quote: nil, innerSubject: nil) }
        let _ = enqueueMessages(account: account, peerId: peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    // MARK: - Telegram API identifiers

    /// The dialog id the Telegram API (and so exteraGram plugins) uses: a user's id, a group's negated id, and
    /// -100… for channels and supergroups.
    static func dialogId(_ peerId: PeerId) -> Int64 {
        let id = peerId.id._internalGetInt64Value()
        switch peerId.namespace {
        case Namespaces.Peer.CloudGroup:
            return -id
        case Namespaces.Peer.CloudChannel:
            return -1000000000000 - id
        default:
            return id
        }
    }

    static func peerId(dialogId: Int64) -> PeerId? {
        if dialogId > 0 {
            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(dialogId))
        } else if dialogId <= -1000000000000 {
            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(-dialogId - 1000000000000))
        } else if dialogId < 0 {
            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(-dialogId))
        }
        return nil
    }

    static func messageObject(_ message: Message) -> [String: Any] {
        return [
            "id": Int(message.id.id),
            "text": message.text,
            "dialog_id": AlkuGramPythonPlugins.dialogId(message.id.peerId),
            "date": Int(message.timestamp),
            "outgoing": !message.flags.contains(.Incoming),
            "from_id": message.author.map { AlkuGramPythonPlugins.dialogId($0.id) } ?? 0
        ]
    }
}

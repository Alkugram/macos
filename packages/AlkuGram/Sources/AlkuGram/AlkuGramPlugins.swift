import Foundation
import JavaScriptCore
import UserNotifications
import SwiftSignalKit
import Postbox
import TelegramCore

/// AlkuGram plugins on macOS: the iOS plugin API (JavaScript here; Python `.plugin` files in `AlkuGramPythonPlugins`) (`docs/alkugram-plugins/PLUGIN_API.md` in the
/// iOS tree), one isolated JavaScriptCore context per plugin. Port of iOS `AlkuGramPlugins.swift`, without Loom
/// screens, the music player, keepAlive and `sendRequest`, which are no-ops here.
///
/// The app wires it up: `setup(account:engine:)` once an account is ready, `ui` for toasts and dialogs, the chat on
/// screen registers its composer, and the send path runs `processOutgoing`.
public struct AlkuGramPluginInfo: Equatable {
    public var id: String
    public var name: String
    public var version: String
    public var description: String
    public var author: String
    public var isEnabled: Bool
    public var lastError: String?
    public var isPython: Bool = false
}

/// What the plugin host asks of the app's UI (set by the app, main queue).
public struct AlkuGramPluginUI {
    public var toast: (String) -> Void
    /// kind: "alert" | "confirm" | "prompt"; the completion gets nil (cancelled), true/false or the entered text.
    public var dialog: (_ kind: String, _ title: String, _ text: String, _ initial: String?, _ completion: @escaping (Any?) -> Void) -> Void
    public var copy: (String) -> Void

    public init(toast: @escaping (String) -> Void, dialog: @escaping (String, String, String, String?, @escaping (Any?) -> Void) -> Void, copy: @escaping (String) -> Void) {
        self.toast = toast
        self.dialog = dialog
        self.copy = copy
    }
}

private final class LoadedPlugin {
    let info: AlkuGramPluginInfo
    let context: JSContext
    var outgoing: [(handler: JSValue, timeout: Double)] = []
    var incoming: [JSValue] = []
    var actions: [(title: String, handler: JSValue)] = []
    var nextTimerId = 0
    var activeTimers = Set<Int>()

    init(info: AlkuGramPluginInfo, context: JSContext) {
        self.info = info
        self.context = context
    }
}

private final class WeakBox {
    weak var value: AnyObject?
    init(_ value: AnyObject) { self.value = value }
}

public final class AlkuGramPluginManager {
    public static let shared = AlkuGramPluginManager()

    /// All JavaScript runs here; native calls made by plugins hop to the main queue asynchronously, so the
    /// synchronous outgoing hook (called on the main queue) cannot deadlock.
    private let jsQueue = DispatchQueue(label: "AlkuGramPlugins")
    private var loaded: [String: LoadedPlugin] = [:]
    private var errors: [String: String] = [:]
    private var account: Account?
    private var engine: TelegramEngine?
    private let incomingDisposable = MetaDisposable()
    private var composer: (owner: WeakBox, chatId: Int64, get: () -> String, set: (String) -> Void)?
    private var didLoad = false

    public var ui: AlkuGramPluginUI?
    public let pluginsUpdated = ValuePipe<Void>()

    private let enabledKey = "alkugram.plugins.enabled"
    private let storageKeyPrefix = "alkugram.plugins.storage."

    private init() {
    }

    // MARK: - Files

    public var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("AlkuGram", isDirectory: true).appendingPathComponent("plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fileUrl(id: String) -> URL {
        let python = self.directory.appendingPathComponent("\(id).plugin")
        if FileManager.default.fileExists(atPath: python.path) {
            return python
        }
        return self.directory.appendingPathComponent("\(id).js")
    }

    private var enabledIds: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: self.enabledKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: self.enabledKey) }
    }

    public static func parseInfo(source: String) -> AlkuGramPluginInfo? {
        if let info = parsePythonInfo(source: source) {
            return info
        }
        var fields: [String: String] = [:]
        for line in source.split(separator: "\n", omittingEmptySubsequences: false).prefix(40) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("//") else { continue }
            let body = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@"), let space = body.firstIndex(of: " ") else { continue }
            let key = String(body[body.index(after: body.startIndex) ..< space])
            fields[key] = body[space...].trimmingCharacters(in: .whitespaces)
        }
        guard let name = fields["name"], !name.isEmpty else { return nil }
        var id = fields["id"] ?? name
        id = id.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
        if id.isEmpty {
            id = "plugin-\(abs(name.hashValue))"
        }
        return AlkuGramPluginInfo(id: id, name: name, version: fields["version"] ?? "1.0", description: fields["description"] ?? "", author: fields["author"] ?? "", isEnabled: false, lastError: nil)
    }

    /// exteraGram metadata (`__id__ = "…"`): recognised so such a file is listed, but it does not run on macOS.
    static func parsePythonInfo(source: String) -> AlkuGramPluginInfo? {
        guard source.contains("BasePlugin") else { return nil }
        var fields: [String: String] = [:]
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("__"), let equals = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
            guard key.hasPrefix("__"), key.hasSuffix("__"), key.count > 4 else { continue }
            var value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'", let close = value.dropFirst().firstIndex(of: quote) {
                value = String(value[value.index(after: value.startIndex) ..< close])
            } else {
                continue
            }
            fields[String(key.dropFirst(2).dropLast(2))] = value
        }
        guard let name = fields["name"], !name.isEmpty, let rawId = fields["id"], !rawId.isEmpty else { return nil }
        let id = "py-" + rawId.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
        return AlkuGramPluginInfo(id: id, name: name, version: fields["version"] ?? "1.0", description: fields["description"] ?? "", author: fields["author"] ?? "", isEnabled: false, lastError: nil, isPython: true)
    }

    public func installedPlugins() -> [AlkuGramPluginInfo] {
        let enabled = self.enabledIds
        let files = (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? []
        var result: [AlkuGramPluginInfo] = []
        for url in files where url.pathExtension == "js" || url.pathExtension == "plugin" {
            guard let source = try? String(contentsOf: url, encoding: .utf8), var info = AlkuGramPluginManager.parseInfo(source: source) else { continue }
            info.id = url.deletingPathExtension().lastPathComponent
            info.isEnabled = enabled.contains(info.id)
            if info.isPython {
                info.lastError = AlkuGramPythonPlugins.shared.error(id: info.id)
            } else {
                info.lastError = self.jsQueue.sync { self.errors[info.id] }
            }
            result.append(info)
        }
        return result.sorted(by: { $0.name.lowercased() < $1.name.lowercased() })
    }

    /// Installs (or replaces) a plugin and enables it. Nil for a file without `@name` / `__name__`.
    @discardableResult
    public func install(source: String) -> AlkuGramPluginInfo? {
        guard let info = AlkuGramPluginManager.parseInfo(source: source) else { return nil }
        let target = self.directory.appendingPathComponent(info.id + (info.isPython ? ".plugin" : ".js"))
        do {
            try source.write(to: target, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        var enabled = self.enabledIds
        enabled.insert(info.id)
        self.enabledIds = enabled
        self.reload(id: info.id)
        return info
    }

    public func remove(id: String) {
        try? FileManager.default.removeItem(at: self.fileUrl(id: id))
        var enabled = self.enabledIds
        enabled.remove(id)
        self.enabledIds = enabled
        UserDefaults.standard.removeObject(forKey: self.storageKeyPrefix + id)
        self.reload(id: id)
    }

    public func setEnabled(id: String, isEnabled: Bool) {
        var enabled = self.enabledIds
        if isEnabled {
            enabled.insert(id)
        } else {
            enabled.remove(id)
        }
        self.enabledIds = enabled
        self.reload(id: id)
    }

    public func source(id: String) -> String? {
        return try? String(contentsOf: self.fileUrl(id: id), encoding: .utf8)
    }

    // MARK: - Lifecycle

    /// Called on the main queue whenever the active account changes.
    public func setup(account: Account?, engine: TelegramEngine?) {
        self.account = account
        self.engine = engine
        AlkuGramPythonPlugins.shared.account = account
        if let account {
            // Every new incoming message, muted chats included: notificationMessages drops what would not notify.
            self.incomingDisposable.set((account.stateManager.allIncomingMessages
            |> deliverOnMainQueue).start(next: { [weak self] messages in
                guard let self else { return }
                for message in messages where message.flags.contains(.Incoming) {
                    self.dispatchIncoming(message)
                }
            }))
        } else {
            self.incomingDisposable.set(nil)
        }
        if !self.didLoad {
            self.didLoad = true
            for info in self.installedPlugins() where info.isEnabled {
                self.reload(id: info.id)
            }
        }
    }

    private func reload(id: String) {
        let enabled = self.enabledIds.contains(id)
        // A Python plugin is a .plugin file, whatever its name (one copied in by hand may lack the "py-" prefix).
        if id.hasPrefix("py-") || self.fileUrl(id: id).pathExtension == "plugin" {
            AlkuGramPythonPlugins.shared.reload(id: id, source: enabled ? self.source(id: id) : nil) { [weak self] in
                self?.pluginsUpdated.putNext(Void())
            }
            return
        }
        let source = enabled ? self.source(id: id) : nil
        self.jsQueue.async {
            self.loaded[id]?.activeTimers.removeAll()
            self.loaded.removeValue(forKey: id)
            self.errors.removeValue(forKey: id)
            if let source, var info = AlkuGramPluginManager.parseInfo(source: source) {
                info.id = id
                info.isEnabled = true
                let plugin = LoadedPlugin(info: info, context: JSContext())
                self.installAPI(plugin: plugin)
                plugin.context.evaluateScript(source)
                if self.errors[id] == nil {
                    self.loaded[id] = plugin
                }
            }
            DispatchQueue.main.async {
                self.pluginsUpdated.putNext(Void())
            }
        }
    }

    // MARK: - API exposed to JavaScript

    private func installAPI(plugin: LoadedPlugin) {
        let context = plugin.context
        let id = plugin.info.id
        context.exceptionHandler = { [weak self] _, exception in
            let text = exception?.toString() ?? alkuL("Ошибка", "Error")
            self?.errors[id] = text
            Logger.shared.log("AlkuGramPlugins", "\(id): \(text)")
        }

        let api = JSValue(newObjectIn: context)!

        let onOutgoing: @convention(block) (JSValue, JSValue) -> Void = { [weak plugin] fn, options in
            var timeout = 15.0
            if options.isObject, let value = options.objectForKeyedSubscript("timeout"), value.isNumber {
                timeout = min(60.0, max(1.0, value.toDouble() / 1000.0))
            }
            plugin?.outgoing.append((fn, timeout))
        }
        let onIncoming: @convention(block) (JSValue) -> Void = { [weak plugin] fn in
            plugin?.incoming.append(fn)
        }
        let addMessageAction: @convention(block) (String, JSValue) -> Void = { [weak plugin] title, fn in
            plugin?.actions.append((title, fn))
        }
        let sendMessage: @convention(block) (JSValue, String, JSValue) -> Void = { [weak self] chatId, text, replyTo in
            let peerValue = chatId.toNumber().int64Value
            let replyValue = replyTo.isNumber ? replyTo.toInt32() : nil
            DispatchQueue.main.async {
                self?.sendMessage(peerValue: peerValue, text: text, replyToId: replyValue)
            }
        }
        let react: @convention(block) (JSValue, JSValue, String) -> Void = { [weak self] chatId, messageId, emoji in
            let peerValue = chatId.toNumber().int64Value
            let messageValue = messageId.toInt32()
            DispatchQueue.main.async {
                self?.react(peerValue: peerValue, messageId: messageValue, emoji: emoji)
            }
        }
        let notify: @convention(block) (String, String) -> Void = { title, text in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = text
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alkugram-plugin-\(UUID().uuidString)", content: content, trigger: nil))
        }
        let toast: @convention(block) (String) -> Void = { [weak self] text in
            DispatchQueue.main.async {
                self?.ui?.toast(text)
            }
        }
        let copy: @convention(block) (String) -> Void = { [weak self] text in
            DispatchQueue.main.async {
                self?.ui?.copy(text)
            }
        }
        let unsupported: @convention(block) () -> Void = {
            Logger.shared.log("AlkuGramPlugins", "\(id): a call not supported on macOS was ignored")
        }
        let nativeFetch: @convention(block) (JSValue, JSValue) -> Void = { [weak self] request, callback in
            self?.performFetch(request: request, callback: callback)
        }
        context.setObject(nativeFetch, forKeyedSubscript: "__alkuNativeFetch" as NSString)
        let getInputText: @convention(block) (JSValue) -> Void = { [weak self] callback in
            DispatchQueue.main.async {
                let composer = self?.activeComposer()
                let text = composer?.get() ?? ""
                let chatId = composer?.chatId
                self?.jsQueue.async {
                    callback.call(withArguments: [text, chatId.map { NSNumber(value: $0) } ?? NSNull()])
                }
            }
        }
        context.setObject(getInputText, forKeyedSubscript: "__alkuGetInputText" as NSString)
        let setTimeout: @convention(block) (JSValue, JSValue) -> Int = { [weak self, weak plugin] fn, delay in
            guard let self, let plugin else { return 0 }
            plugin.nextTimerId += 1
            let timerId = plugin.nextTimerId
            plugin.activeTimers.insert(timerId)
            let milliseconds = delay.isNumber ? max(0.0, delay.toDouble()) : 0.0
            let extra = Array((JSContext.currentArguments() ?? []).dropFirst(2))
            self.jsQueue.asyncAfter(deadline: .now() + milliseconds / 1000.0) { [weak plugin] in
                guard let plugin, plugin.activeTimers.remove(timerId) != nil else { return }
                fn.call(withArguments: extra)
            }
            return timerId
        }
        let clearTimeout: @convention(block) (JSValue) -> Void = { [weak plugin] timerId in
            if timerId.isNumber {
                plugin?.activeTimers.remove(Int(timerId.toInt32()))
            }
        }
        context.setObject(setTimeout, forKeyedSubscript: "setTimeout" as NSString)
        context.setObject(clearTimeout, forKeyedSubscript: "clearTimeout" as NSString)
        let setInputText: @convention(block) (String, JSValue) -> Void = { [weak self] text, chatId in
            let target: Int64? = chatId.isNumber ? chatId.toNumber().int64Value : nil
            DispatchQueue.main.async {
                self?.setComposerText(text, chatId: target)
            }
        }
        api.setObject(setInputText, forKeyedSubscript: "setInputText" as NSString)
        let storageKey = self.storageKeyPrefix + id
        let getSetting: @convention(block) (String, JSValue) -> Any? = { key, fallback in
            if let value = (UserDefaults.standard.dictionary(forKey: storageKey) ?? [:])[key] {
                return value
            }
            return fallback.isUndefined ? nil : fallback.toObject()
        }
        api.setObject(getSetting, forKeyedSubscript: "getSetting" as NSString)
        let dialog: @convention(block) (String, String, String, JSValue, JSValue) -> Void = { [weak self] kind, title, text, initial, callback in
            let initialText = initial.isString ? initial.toString() : nil
            DispatchQueue.main.async {
                guard let ui = self?.ui else {
                    self?.jsQueue.async { callback.call(withArguments: [NSNull()]) }
                    return
                }
                ui.dialog(kind, title, text, initialText, { result in
                    self?.jsQueue.async {
                        callback.call(withArguments: [result ?? NSNull()])
                    }
                })
            }
        }
        context.setObject(dialog, forKeyedSubscript: "__alkuDialog" as NSString)
        let uiObject = JSValue(newObjectIn: context)!
        for name in ["openMenu", "openSettings", "openLoom", "setFestive", "clearFestive", "setParticles", "clearParticles", "setFilter", "clearFilter", "setFlow", "clearFlow"] {
            uiObject.setObject(unsupported, forKeyedSubscript: name as NSString)
        }
        api.setObject(uiObject, forKeyedSubscript: "ui" as NSString)
        for name in ["settings", "settingsLoom", "keepAlive", "setKeepReply", "sendRequest"] {
            api.setObject(unsupported, forKeyedSubscript: name as NSString)
        }
        api.setObject(onOutgoing, forKeyedSubscript: "onOutgoing" as NSString)
        api.setObject(onIncoming, forKeyedSubscript: "onIncoming" as NSString)
        api.setObject(addMessageAction, forKeyedSubscript: "addMessageAction" as NSString)
        api.setObject(sendMessage, forKeyedSubscript: "sendMessage" as NSString)
        api.setObject(react, forKeyedSubscript: "react" as NSString)
        api.setObject(notify, forKeyedSubscript: "notify" as NSString)
        api.setObject(toast, forKeyedSubscript: "toast" as NSString)
        api.setObject(copy, forKeyedSubscript: "copy" as NSString)
        api.setObject("macos", forKeyedSubscript: "platform" as NSString)

        let storage = JSValue(newObjectIn: context)!
        let storageGet: @convention(block) (String) -> Any? = { key in
            return (UserDefaults.standard.dictionary(forKey: storageKey) ?? [:])[key]
        }
        let storageSet: @convention(block) (String, JSValue) -> Void = { key, value in
            var dict = UserDefaults.standard.dictionary(forKey: storageKey) ?? [:]
            if value.isUndefined || value.isNull {
                dict.removeValue(forKey: key)
            } else if let object = value.toObject() {
                dict[key] = object
            }
            UserDefaults.standard.set(dict, forKey: storageKey)
        }
        storage.setObject(storageGet, forKeyedSubscript: "get" as NSString)
        storage.setObject(storageSet, forKeyedSubscript: "set" as NSString)
        api.setObject(storage, forKeyedSubscript: "storage" as NSString)

        context.setObject(api, forKeyedSubscript: "AlkuGram" as NSString)
        context.evaluateScript(alkuGramPluginPrelude)

        let log: @convention(block) () -> Void = {
            let args = JSContext.currentArguments()?.compactMap { ($0 as? JSValue)?.toString() } ?? []
            Logger.shared.log("AlkuGramPlugins", "\(id): \(args.joined(separator: " "))")
        }
        let console = JSValue(newObjectIn: context)!
        console.setObject(log, forKeyedSubscript: "log" as NSString)
        context.setObject(console, forKeyedSubscript: "console" as NSString)
    }

    // MARK: - Hooks

    private func messageObject(_ message: Message, in context: JSContext) -> JSValue {
        let object = JSValue(newObjectIn: context)!
        object.setObject(NSNumber(value: message.id.id), forKeyedSubscript: "id" as NSString)
        object.setObject(NSNumber(value: message.id.peerId.toInt64()), forKeyedSubscript: "chatId" as NSString)
        object.setObject(message.text, forKeyedSubscript: "text" as NSString)
        object.setObject(!message.flags.contains(.Incoming), forKeyedSubscript: "outgoing" as NSString)
        object.setObject(NSNumber(value: message.timestamp), forKeyedSubscript: "date" as NSString)
        if let peer = message.peers[message.id.peerId] {
            object.setObject(EnginePeer(peer).debugDisplayTitle, forKeyedSubscript: "chatTitle" as NSString)
            object.setObject(peer is TelegramUser, forKeyedSubscript: "isPrivate" as NSString)
        }
        if let author = message.author {
            object.setObject(NSNumber(value: author.id.toInt64()), forKeyedSubscript: "fromId" as NSString)
            object.setObject(EnginePeer(author).debugDisplayTitle, forKeyedSubscript: "fromName" as NSString)
        }
        return object
    }

    public var hasOutgoingHandlers: Bool {
        return self.jsQueue.sync { self.loaded.values.contains { !$0.outgoing.isEmpty } }
    }

    /// Runs every enabled plugin's outgoing handler over the text (main queue). Nil: do not send now — a plugin
    /// cancelled, or returned a Promise, in which case the result is sent when it settles (and on failure the text
    /// goes back into the composer).
    public func processOutgoing(text: String, chatId: Int64, chatTitle: String, replyToId: Int32?) -> String? {
        // Python plugins' send hooks run first; one of them may cancel the send.
        guard let text = AlkuGramPythonPlugins.shared.processOutgoing(text: text, peerId: PeerId(chatId)) else {
            return nil
        }
        if !self.hasOutgoingHandlers {
            return text
        }
        let step = self.jsQueue.sync { () -> OutgoingStep in
            let handlers = self.loaded.values.sorted(by: { $0.info.id < $1.info.id }).flatMap { plugin in
                plugin.outgoing.map { (plugin, $0.handler, $0.timeout) }
            }
            return self.runOutgoing(handlers: handlers, index: 0, text: text, original: text, chatId: chatId, chatTitle: chatTitle, replyToId: replyToId)
        }
        switch step {
        case let .done(result):
            return result
        case .pending:
            return nil
        }
    }

    private enum OutgoingStep {
        case done(String?)
        case pending
    }

    /// On the JS queue.
    private func runOutgoing(handlers: [(LoadedPlugin, JSValue, Double)], index: Int, text: String, original: String, chatId: Int64, chatTitle: String, replyToId: Int32?) -> OutgoingStep {
        var current = text
        var index = index
        while index < handlers.count {
            let (plugin, handler, timeout) = handlers[index]
            index += 1
            let chat = JSValue(newObjectIn: plugin.context)!
            chat.setObject(NSNumber(value: chatId), forKeyedSubscript: "id" as NSString)
            chat.setObject(chatTitle, forKeyedSubscript: "title" as NSString)
            let chatType: String
            switch PeerId(chatId).namespace {
            case Namespaces.Peer.CloudUser: chatType = "private"
            case Namespaces.Peer.CloudGroup: chatType = "group"
            case Namespaces.Peer.CloudChannel: chatType = "channel"
            case Namespaces.Peer.SecretChat: chatType = "secret"
            default: chatType = "other"
            }
            chat.setObject(chatType, forKeyedSubscript: "type" as NSString)
            if let replyToId {
                chat.setObject(NSNumber(value: replyToId), forKeyedSubscript: "replyToId" as NSString)
            }
            guard let result = handler.call(withArguments: [current, chat]) else { continue }
            if result.isObject, let then = result.objectForKeyedSubscript("then"), !then.isUndefined, then.isObject {
                let nextIndex = index
                let snapshot = current
                self.awaitOutgoing(promise: result, plugin: plugin, timeout: timeout, completion: { [weak self] outcome in
                    guard let self else { return }
                    switch outcome {
                    case let .value(value):
                        if value.isBoolean && !value.toBool() {
                            return
                        }
                        var next = snapshot
                        if value.isString, let string = value.toString() {
                            next = string
                        }
                        if case let .done(final) = self.runOutgoing(handlers: handlers, index: nextIndex, text: next, original: original, chatId: chatId, chatTitle: chatTitle, replyToId: replyToId), let final, !final.isEmpty {
                            DispatchQueue.main.async {
                                self.sendMessage(peerValue: chatId, text: final, replyToId: replyToId)
                            }
                        }
                    case let .failure(reason):
                        DispatchQueue.main.async {
                            self.setComposerText(original, chatId: chatId, onlyIfEmpty: true)
                            self.ui?.toast(reason)
                        }
                    }
                })
                return .pending
            }
            if result.isBoolean && !result.toBool() {
                return .done(nil)
            }
            if result.isString, let string = result.toString() {
                current = string
            }
        }
        return .done(current)
    }

    private enum PromiseOutcome {
        case value(JSValue)
        case failure(String)
    }

    /// On the JS queue. Settles once: with the Promise's value, its rejection, or the timeout.
    private func awaitOutgoing(promise: JSValue, plugin: LoadedPlugin, timeout: Double, completion: @escaping (PromiseOutcome) -> Void) {
        var settled = false
        let finish: (PromiseOutcome) -> Void = { outcome in
            if settled { return }
            settled = true
            completion(outcome)
        }
        let name = plugin.info.name
        let onValue: @convention(block) (JSValue) -> Void = { value in
            finish(.value(value))
        }
        let onError: @convention(block) (JSValue) -> Void = { error in
            let text = error.isUndefined ? "" : (error.objectForKeyedSubscript("message")?.toString() ?? error.toString() ?? "")
            finish(.failure(alkuL("\(name): ошибка — \(text). Текст возвращён в поле ввода.", "\(name): error — \(text). The text is back in the composer.")))
        }
        promise.invokeMethod("then", withArguments: [JSValue(object: onValue, in: plugin.context) as Any, JSValue(object: onError, in: plugin.context) as Any])
        self.jsQueue.asyncAfter(deadline: .now() + timeout) {
            finish(.failure(alkuL("\(name) не ответил за \(Int(timeout)) с. Текст возвращён в поле ввода.", "\(name) did not answer in \(Int(timeout)) s. The text is back in the composer.")))
        }
    }

    // MARK: - Composer

    /// Called by the chat on screen. `owner` is the chat controller; only it can clear its registration.
    public func setActiveComposer(owner: AnyObject, chatId: Int64, get: @escaping () -> String, set: @escaping (String) -> Void) {
        self.composer = (WeakBox(owner), chatId, get, set)
    }

    public func clearActiveComposer(owner: AnyObject) {
        if self.composer?.owner.value === owner {
            self.composer = nil
        }
    }

    private func activeComposer() -> (chatId: Int64, get: () -> String, set: (String) -> Void)? {
        if let composer = self.composer, composer.owner.value != nil {
            return (composer.chatId, composer.get, composer.set)
        }
        return nil
    }

    /// Main queue. With a chat id, only that chat's composer is changed; text that cannot go back is copied.
    private func setComposerText(_ text: String, chatId: Int64?, onlyIfEmpty: Bool = false) {
        guard let composer = self.activeComposer(), chatId == nil || composer.chatId == chatId, !(onlyIfEmpty && !composer.get().isEmpty) else {
            if onlyIfEmpty {
                self.ui?.copy(text)
            }
            return
        }
        composer.set(text)
    }

    // MARK: - fetch

    /// On the JS queue. `request` is `{url, method, headers, body, timeout}`; the callback gets
    /// `(error, status, headers, body, url)`.
    private func performFetch(request: JSValue, callback: JSValue) {
        let urlString = request.objectForKeyedSubscript("url")?.toString() ?? ""
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            callback.call(withArguments: ["Invalid URL: \(urlString)"])
            return
        }
        var timeout = 20.0
        if let value = request.objectForKeyedSubscript("timeout"), value.isNumber {
            timeout = min(60.0, max(1.0, value.toDouble() / 1000.0))
        }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        urlRequest.httpMethod = (request.objectForKeyedSubscript("method")?.toString() ?? "GET").uppercased()
        if let headers = request.objectForKeyedSubscript("headers")?.toDictionary() {
            for (key, value) in headers {
                urlRequest.setValue("\(value)", forHTTPHeaderField: "\(key)")
            }
        }
        if let body = request.objectForKeyedSubscript("body"), body.isString, let text = body.toString() {
            urlRequest.httpBody = text.data(using: .utf8)
        }
        let maxBytes = 8 * 1024 * 1024
        URLSession.shared.dataTask(with: urlRequest, completionHandler: { [weak self] data, response, error in
            guard let self else { return }
            self.jsQueue.async {
                if let error {
                    callback.call(withArguments: [error.localizedDescription])
                    return
                }
                let http = response as? HTTPURLResponse
                var headers: [String: String] = [:]
                for (key, value) in http?.allHeaderFields ?? [:] {
                    headers["\(key)".lowercased()] = "\(value)"
                }
                let bytes = data ?? Data()
                if bytes.count > maxBytes {
                    callback.call(withArguments: ["Response too large"])
                    return
                }
                let body = String(data: bytes, encoding: .utf8) ?? String(decoding: bytes, as: UTF8.self)
                callback.call(withArguments: [NSNull(), http?.statusCode ?? 0, headers, body, http?.url?.absoluteString ?? urlString])
            }
        }).resume()
    }

    private func dispatchIncoming(_ message: Message) {
        self.jsQueue.async {
            for plugin in self.loaded.values where !plugin.incoming.isEmpty {
                let object = self.messageObject(message, in: plugin.context)
                for handler in plugin.incoming {
                    handler.call(withArguments: [object])
                }
            }
        }
    }

    /// Items plugins added to a message's menu (`AlkuGram.addMessageAction`).
    public func messageActions() -> [(title: String, run: (Message) -> Void)] {
        return self.javaScriptMessageActions() + AlkuGramPythonPlugins.shared.messageActions()
    }

    private func javaScriptMessageActions() -> [(title: String, run: (Message) -> Void)] {
        return self.jsQueue.sync {
            var result: [(title: String, run: (Message) -> Void)] = []
            for plugin in self.loaded.values.sorted(by: { $0.info.id < $1.info.id }) {
                for action in plugin.actions {
                    let handler = action.handler
                    result.append((action.title, { [weak self] message in
                        guard let self else { return }
                        self.jsQueue.async {
                            handler.call(withArguments: [self.messageObject(message, in: plugin.context)])
                        }
                    }))
                }
            }
            return result
        }
    }

    // MARK: - Native actions

    private func sendMessage(peerValue: Int64, text: String, replyToId: Int32?) {
        guard let account = self.account, !text.isEmpty else { return }
        let peerId = PeerId(peerValue)
        let reply = replyToId.flatMap { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0), quote: nil, innerSubject: nil) }
        let _ = enqueueMessages(account: account, peerId: peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    private func react(peerValue: Int64, messageId: Int32, emoji: String) {
        guard let engine = self.engine else { return }
        let id = MessageId(peerId: PeerId(peerValue), namespace: Namespaces.Message.Cloud, id: messageId)
        engine.messages.setMessageReactions(ids: [id], reactions: emoji.isEmpty ? [] : [.builtin(emoji)])
    }
}

/// JavaScript side of the plugin API — `fetch` (a Promise like the web one), `AlkuGram.getInputText()` and the
/// dialogs as Promises, `sleep`. Evaluated in every plugin's context before the plugin.
private let alkuGramPluginPrelude = """
(function () {
  var nativeFetch = __alkuNativeFetch;
  var nativeGetInput = __alkuGetInputText;
  function makeHeaders(map) {
    return {
      get: function (name) { var v = map[String(name).toLowerCase()]; return v === undefined ? null : v; },
      has: function (name) { return map[String(name).toLowerCase()] !== undefined; },
      forEach: function (fn) { Object.keys(map).forEach(function (k) { fn(map[k], k); }); },
      raw: map
    };
  }
  globalThis.fetch = function (input, init) {
    init = init || {};
    var url = typeof input === "string" ? input : (input && input.url);
    var body = init.body;
    var headers = Object.assign({}, init.headers || {});
    if (body !== undefined && body !== null && typeof body !== "string") {
      body = JSON.stringify(body);
      if (!Object.keys(headers).some(function (k) { return k.toLowerCase() === "content-type"; })) {
        headers["Content-Type"] = "application/json";
      }
    }
    return new Promise(function (resolve, reject) {
      nativeFetch({ url: url, method: init.method || "GET", headers: headers, body: body, timeout: init.timeout }, function (error, status, responseHeaders, text, finalUrl) {
        if (error) { reject(new TypeError(String(error))); return; }
        resolve({
          status: status, ok: status >= 200 && status < 300, url: finalUrl,
          headers: makeHeaders(responseHeaders || {}),
          text: function () { return Promise.resolve(text); },
          json: function () { return new Promise(function (ok, fail) { try { ok(JSON.parse(text)); } catch (e) { fail(e); } }); }
        });
      });
    });
  };
  AlkuGram.fetch = globalThis.fetch;
  AlkuGram.getInputText = function () {
    return new Promise(function (resolve) { nativeGetInput(function (text, chatId) { resolve(text); }); });
  };
  var nativeDialog = __alkuDialog;
  function dialog(kind, title, text, initial) {
    return new Promise(function (resolve) { nativeDialog(kind, String(title || ""), String(text || ""), initial, resolve); });
  }
  AlkuGram.ui.alert = function (title, text) { return dialog("alert", title, text); };
  AlkuGram.ui.confirm = function (title, text) { return dialog("confirm", title, text); };
  AlkuGram.ui.prompt = function (title, text, initial) { return dialog("prompt", title, text, initial === undefined ? undefined : String(initial)); };
  AlkuGram.setSetting = function (key, value) { AlkuGram.storage.set(key, value); };
  globalThis.sleep = function (ms) {
    return new Promise(function (resolve) { setTimeout(resolve, ms); });
  };
})();
"""

/// Plugin examples offered in Settings ▸ AlkuGram ▸ Plugins (the JavaScript ones from iOS).
public var alkuGramPluginExamples: [(title: String, source: String)] {
    return [
    (alkuL("Команды", "Commands"), """
    // @name Команды
    // @id commands
    // @version 1.0
    // @description .shrug, .calc 2+2, .upper текст, .rev текст в поле ввода
    // @author AlkuGram

    AlkuGram.onOutgoing(function (text) {
      if (text === ".shrug") return "¯\\\\_(ツ)_/¯";
      if (text.startsWith(".calc ")) {
        var expr = text.slice(6);
        if (!/^[0-9+\\-*/(). ,%]+$/.test(expr)) return text;
        try { return expr + " = " + Function("return (" + expr + ")")(); } catch (e) { return text; }
      }
      if (text.startsWith(".upper ")) return text.slice(7).toUpperCase();
      if (text.startsWith(".rev ")) return text.slice(5).split("").reverse().join("");
      return text;
    });
    """),
    (alkuL("Ключевые слова", "Keywords"), """
    // @name Ключевые слова
    // @id keywords
    // @version 1.0
    // @description Уведомление, если во входящем есть «срочно»; пункт «Сколько символов»
    // @author AlkuGram

    var words = ["срочно", "urgent"];

    AlkuGram.onIncoming(function (m) {
      var text = (m.text || "").toLowerCase();
      for (var i = 0; i < words.length; i++) {
        if (text.indexOf(words[i]) !== -1) {
          AlkuGram.notify("⚡️ " + (m.chatTitle || "Сообщение"), (m.fromName ? m.fromName + ": " : "") + m.text);
          return;
        }
      }
    });

    AlkuGram.addMessageAction("Сколько символов", function (m) {
      var text = m.text || "";
      var words = text.trim() ? text.trim().split(/\\s+/).length : 0;
      AlkuGram.toast(text.length + " символов, " + words + " слов");
    });
    """),
    ]
}

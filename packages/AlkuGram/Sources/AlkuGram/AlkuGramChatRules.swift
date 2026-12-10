import Foundation
import AppKit
import LocalAuthentication
import SwiftSignalKit
import TelegramCore

/// AlkuGram: per-chat privacy rules, stored on this device only (UserDefaults, the same keys as iOS).
public struct AlkuGramChatRule: OptionSet, Hashable {
    public var rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    /// Opening the chat asks for Touch ID / the Mac's password.
    public static let locked = AlkuGramChatRule(rawValue: 1 << 0)
    /// Kept for the iOS value's bit; on the Mac, upstream's Hidden Chats does this.
    public static let hidden = AlkuGramChatRule(rawValue: 1 << 1)
    /// Reading the chat doesn't send read receipts (spy mode for this chat only).
    public static let noRead = AlkuGramChatRule(rawValue: 1 << 2)
    /// "typing…" and other activity isn't sent to this chat.
    public static let noTyping = AlkuGramChatRule(rawValue: 1 << 3)
}

public final class AlkuGramChatRules {
    public static let shared = AlkuGramChatRules()

    private static let chatsKey = "alkugram.chatRules"
    private static let lockIntervalKey = "alkugram.chatLockInterval"

    private let rulesValue: Atomic<[Int64: AlkuGramChatRule]>
    private let rulesPromise: ValuePromise<[Int64: AlkuGramChatRule]>
    private let unlockedValue = Atomic<[Int64: Double]>(value: [:])
    private var resignObserver: NSObjectProtocol?

    /// How long an unlock lasts: -1 — until AlkuGram goes to the background, 0 — every time the chat opens, otherwise
    /// seconds.
    public var lockInterval: Int {
        get {
            if UserDefaults.standard.object(forKey: AlkuGramChatRules.lockIntervalKey) == nil {
                return -1
            }
            return UserDefaults.standard.integer(forKey: AlkuGramChatRules.lockIntervalKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: AlkuGramChatRules.lockIntervalKey)
        }
    }

    private init() {
        var rules: [Int64: AlkuGramChatRule] = [:]
        if let stored = UserDefaults.standard.dictionary(forKey: AlkuGramChatRules.chatsKey) as? [String: NSNumber] {
            for (key, value) in stored {
                if let id = Int64(key) {
                    rules[id] = AlkuGramChatRule(rawValue: value.int32Value)
                }
            }
        }
        self.rulesValue = Atomic(value: rules)
        self.rulesPromise = ValuePromise(rules, ignoreRepeated: true)
        self.resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.lockAll()
        })
    }

    public var rules: Signal<[Int64: AlkuGramChatRule], NoError> {
        return self.rulesPromise.get()
    }

    public func rule(_ peerId: EnginePeer.Id) -> AlkuGramChatRule {
        return self.rulesValue.with { $0[peerId.toInt64()] } ?? []
    }

    public func has(_ rule: AlkuGramChatRule, _ peerId: EnginePeer.Id) -> Bool {
        return self.rule(peerId).contains(rule)
    }

    public func set(_ rule: AlkuGramChatRule, _ enabled: Bool, peerId: EnginePeer.Id) {
        let updated = self.rulesValue.modify { rules in
            var rules = rules
            var value = rules[peerId.toInt64()] ?? []
            if enabled {
                value.insert(rule)
            } else {
                value.remove(rule)
            }
            rules[peerId.toInt64()] = value.isEmpty ? nil : value
            return rules
        }
        var stored: [String: NSNumber] = [:]
        for (key, value) in updated {
            stored["\(key)"] = NSNumber(value: value.rawValue)
        }
        UserDefaults.standard.set(stored, forKey: AlkuGramChatRules.chatsKey)
        self.rulesPromise.set(updated)
        if rule == .locked, enabled {
            // The chat is open right now; it locks the next time it opens.
            self.markUnlocked(peerId)
        }
    }

    public func isUnlocked(_ peerId: EnginePeer.Id) -> Bool {
        guard let time = self.unlockedValue.with({ $0[peerId.toInt64()] }) else {
            return false
        }
        let elapsed = Date().timeIntervalSince1970 - time
        switch self.lockInterval {
        case -1:
            return true
        case 0:
            return elapsed < 3.0
        case let seconds:
            return elapsed < Double(seconds)
        }
    }

    public func markUnlocked(_ peerId: EnginePeer.Id) {
        let now = Date().timeIntervalSince1970
        let _ = self.unlockedValue.modify { value in
            var value = value
            value[peerId.toInt64()] = now
            return value
        }
    }

    public func lockAll() {
        if self.lockInterval == -1 || self.lockInterval == 0 {
            let _ = self.unlockedValue.swap([:])
            let _ = self.unlockedFoldersValue.swap([:])
        }
    }

    // MARK: Locked folders (iOS: the same key)

    private static let foldersKey = "alkugram.lockedFolders"
    private let unlockedFoldersValue = Atomic<[Int32: Double]>(value: [:])

    public func isFolderLocked(_ id: Int32) -> Bool {
        let ids = (UserDefaults.standard.array(forKey: AlkuGramChatRules.foldersKey) as? [NSNumber] ?? []).map(\.int32Value)
        return ids.contains(id)
    }

    public func setFolderLocked(_ id: Int32, _ locked: Bool) {
        var ids = Set((UserDefaults.standard.array(forKey: AlkuGramChatRules.foldersKey) as? [NSNumber] ?? []).map(\.int32Value))
        if locked { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(ids.sorted().map { NSNumber(value: $0) }, forKey: AlkuGramChatRules.foldersKey)
    }

    public func isFolderUnlocked(_ id: Int32) -> Bool {
        guard let time = self.unlockedFoldersValue.with({ $0[id] }) else { return false }
        let elapsed = Date().timeIntervalSince1970 - time
        switch self.lockInterval {
        case -1: return true
        case 0: return elapsed < 3.0
        case let seconds: return elapsed < Double(seconds)
        }
    }

    public func markFolderUnlocked(_ id: Int32) {
        let now = Date().timeIntervalSince1970
        let _ = self.unlockedFoldersValue.modify { var value = $0; value[id] = now; return value }
    }

    /// Runs `open` once the folder may be shown: at once when it is not locked or was unlocked, after Touch ID otherwise.
    public func openFolderIfAllowed(_ id: Int32, open: @escaping () -> Void) {
        guard self.isFolderLocked(id), !self.isFolderUnlocked(id) else {
            open()
            return
        }
        alkuGramAuthenticate(reason: alkuL("Открыть защищённую папку", "Open a locked folder")) { success in
            guard success else { return }
            self.markFolderUnlocked(id)
            open()
        }
    }

    /// Runs `open` once the chat may be shown: at once for an unlocked chat, after Touch ID / the password otherwise.
    public func openIfAllowed(_ peerId: EnginePeer.Id, open: @escaping () -> Void) {
        guard self.has(.locked, peerId), !self.isUnlocked(peerId) else {
            open()
            return
        }
        alkuGramAuthenticate(reason: alkuL("открыть защищённый чат", "open a locked chat"), completion: { [weak self] success in
            guard success else { return }
            self?.markUnlocked(peerId)
            open()
        })
    }
}

/// Touch ID with the Mac's password as a fallback. `completion` runs on the main queue.
public func alkuGramAuthenticate(reason: String, completion: @escaping (Bool) -> Void) {
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
        DispatchQueue.main.async {
            completion(true)
        }
        return
    }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
        DispatchQueue.main.async {
            completion(success)
        }
    }
}

import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore

/// AlkuGram: deletes your own messages in private chats for everyone if the other person hasn't read them within the
/// time chosen in AlkuGram ▸ Chats. Telegram has no server-side timer for this, so the app does it while it runs;
/// overdue messages are handled at launch. Port of iOS `AlkuGramUnreadAutoDelete` (same UserDefaults key), fed by the
/// shared core's `alkuGramMessageDelivered` hook.
public final class AlkuGramUnreadAutoDelete {
    public static let shared = AlkuGramUnreadAutoDelete()

    private struct Entry: Codable, Equatable {
        var accountPeerId: Int64
        var peerId: Int64
        var id: Int32
        var deadline: Int32
    }

    private final class AccountRef {
        weak var account: Account?
        let engine: TelegramEngine
        init(account: Account, engine: TelegramEngine) {
            self.account = account
            self.engine = engine
        }
    }

    private let defaultsKey = "alkugram.unreadAutoDelete.entries"
    private var entries: [Entry] = []
    private var accounts: [AccountRef] = []
    private var timer: SwiftSignalKit.Timer?
    private var didSetup = false

    private init() {
    }

    /// Main queue, whenever an account context is created.
    public func register(account: Account, engine: TelegramEngine) {
        if !self.didSetup {
            self.didSetup = true
            if let data = UserDefaults.standard.data(forKey: self.defaultsKey), let entries = try? JSONDecoder().decode([Entry].self, from: data) {
                self.entries = entries
            }
            alkuGramMessageDelivered = { [weak self] accountPeerId, messageId in
                Queue.mainQueue().async {
                    self?.delivered(accountPeerId: accountPeerId, messageId: messageId)
                }
            }
        }
        self.accounts.removeAll(where: { $0.account == nil || $0.account?.peerId == account.peerId })
        self.accounts.append(AccountRef(account: account, engine: engine))
        self.check()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(self.entries) {
            UserDefaults.standard.set(data, forKey: self.defaultsKey)
        }
    }

    private func delivered(accountPeerId: PeerId, messageId: MessageId) {
        let seconds = AlkuGramSettingsStore.shared.current.deleteUnreadAfter
        guard seconds > 0, messageId.peerId.namespace == Namespaces.Peer.CloudUser, messageId.peerId != accountPeerId else {
            return
        }
        let deadline = Int32(Date().timeIntervalSince1970) + Int32(clamping: seconds)
        self.entries.append(Entry(accountPeerId: accountPeerId.toInt64(), peerId: messageId.peerId.toInt64(), id: messageId.id, deadline: deadline))
        if self.entries.count > 500 {
            self.entries.removeFirst(self.entries.count - 500)
        }
        self.save()
        self.reschedule()
    }

    private func reschedule() {
        self.timer?.invalidate()
        self.timer = nil
        guard let nearest = self.entries.map(\.deadline).min() else {
            return
        }
        let delay = max(1.0, Double(nearest) - Date().timeIntervalSince1970 + 0.5)
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            self?.check()
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }

    private func check() {
        let now = Int32(Date().timeIntervalSince1970)
        let due = self.entries.filter { $0.deadline <= now }
        for entry in due {
            guard let ref = self.accounts.first(where: { $0.account?.peerId.toInt64() == entry.accountPeerId }), let account = ref.account else {
                continue
            }
            let engine = ref.engine
            self.entries.removeAll(where: { $0 == entry })
            let peerId = PeerId(entry.peerId)
            let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: entry.id)
            let _ = (account.postbox.transaction { transaction -> Bool in
                guard let message = transaction.getMessage(messageId), !message.flags.contains(.Incoming) else {
                    return false
                }
                if let user = transaction.getPeer(peerId) as? TelegramUser, user.botInfo != nil {
                    return false
                }
                if let readState = transaction.getCombinedPeerReadState(peerId), readState.isOutgoingMessageIndexRead(message.index) {
                    return false
                }
                return true
            }
            |> deliverOnMainQueue).start(next: { shouldDelete in
                if shouldDelete {
                    let _ = engine.messages.deleteMessagesInteractively(messageIds: [messageId], type: .forEveryone).start()
                }
            })
        }
        if !due.isEmpty {
            self.save()
        }
        self.reschedule()
    }
}

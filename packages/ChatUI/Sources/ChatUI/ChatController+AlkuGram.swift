import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlkuGram
import ChatHistoryModel

/// AlkuGram additions to the chat screen that run as messages come into view.
extension ChatController {
    /// AlkuGram "Voice Messages as Text": an incoming voice message that comes into view shows its text expanded. A text
    /// Telegram already has is just revealed; a new one is requested only with Premium or on-device transcription, so
    /// the free weekly trial isn't spent behind the user's back.
    func alkuGramVoiceAsText(_ range: NSRange) {
        guard AlkuGramSettingsStore.shared.current.voiceAsText, range.location != NSNotFound, #available(macOS 10.15, *) else { return }
        let table = genericView.history
        let state = uiState.with { $0 }
        for i in range.lowerBound ..< range.upperBound {
            guard let message = (table.item(at: i) as? ChatHistoryMessageRow)?.firstMessage, message.flags.contains(.Incoming),
                  !alkuGramVoiceTextSeen.contains(message.id), LocalVoiceTranscript.voiceFile(in: message) != nil else { continue }
            alkuGramVoiceTextSeen.insert(message.id)
            guard state.transribe[message.id] == nil else { continue }
            if message.audioTranscription != nil {
                let id = message.id
                updateState { state in
                    var state = state
                    state.transribe[id] = .revealed(true)
                    return state
                }
            } else if context.isPremium || state.useLocalVoiceTranscription {
                chatInteraction.transcribeAudio(message)
            }
        }
    }

    /// AlkuGram: "back to unread" — shown while the divider is above the visible messages (the reader has scrolled past
    /// it), hidden once it's back in view. Same rule and setting as iOS (AlkuGram ▸ Chats ▸ "Back to Unread" button).
    /// The anchor is where the "Unread Messages" divider was when the chat opened (the first unread message under it).
    func alkuGramUpdateUnreadButton(_ range: NSRange, oldestVisible: MessageIndex?) {
        let table = genericView.history
        if alkuGramUnreadAnchor == nil, range.location != NSNotFound {
            for i in range.lowerBound ..< range.upperBound where table.item(at: i) is ChatLoomUnreadRowItem {
                // Row 0 is the newest; the first unread message is the row just below the divider.
                if i > 0, let message = (table.item(at: i - 1) as? ChatHistoryMessageRow)?.firstMessage {
                    alkuGramUnreadAnchor = MessageIndex(message)
                }
                break
            }
        }
        var allowed: Bool
        let namespace = chatInteraction.peerId.namespace
        switch AlkuGramSettingsStore.shared.current.unreadButtonMode {
        case 1: allowed = namespace == Namespaces.Peer.CloudUser || namespace == Namespaces.Peer.SecretChat
        case 2: allowed = namespace == Namespaces.Peer.CloudGroup || namespace == Namespaces.Peer.CloudChannel
        case 3: allowed = false
        default: allowed = true
        }
        if case .history = mode {} else { allowed = false }
        let show = allowed && alkuGramUnreadAnchor != nil && oldestVisible != nil && oldestVisible! > alkuGramUnreadAnchor!
        guard show != alkuGramUnreadShown else { return }
        alkuGramUnreadShown = show
        genericView.alkuGramSetUnreadButton(show ? { [weak self] in
            guard let self, let anchor = self.alkuGramUnreadAnchor else { return }
            self.chatInteraction.focusMessageId(nil, .init(messageId: anchor.id, string: nil), .CenterEmpty)
        } : nil, animated: true)
    }
}

/// AlkuGram: the answer to "send as .txt or split?" for the send that asked (0 — follow the setting).
var alkuGramLongTextChoice = 0

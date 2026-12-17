import Cocoa
import TGUIKit
import LocalAnimations
import AlkuGram
import Postbox
import TelegramCore
import TelegramUtils

extension ChatCompactChrome {
    static var alkuGramDateFormatter: DateFormatter {
        AlkuGramSettingsStore.shared.current.showSecondsInTime ? alkuGramChatTimeWithSecondsFormatter : DateSelectorUtil.chatDateFormatter
    }

    static func alkuGramMarked(_ message: Message, _ stamp: String) -> String {
        let settings = AlkuGramSettingsStore.shared.current
        var result = stamp
        if settings.showMessageIds, message.id.namespace == Namespaces.Message.Cloud {
            result = "#\(message.id.id) · " + result
        }
        if settings.showDeletedMark, message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute }) {
            result = "🗑 " + result
        }
        return result
    }

    /// A message its sender deleted, kept on this device, is drawn dimmed (iOS: "Dim Deleted Messages").
    static func alkuGramDims(_ message: Message?) -> Bool {
        guard let message, AlkuGramSettingsStore.shared.current.dimDeletedMessages else { return false }
        return message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute })
    }

    /// Earlier versions of an edited message (iOS: "Edit History"): crossed out below the text, newest first; in smart
    /// mode only the latest edit, as a word diff inside the text (removed words crossed out, new ones in the link colour).
    static func alkuGramApplyEditHistory(_ text: NSMutableAttributedString, message: Message, fontSize: CGFloat, textColor: NSColor, grayColor: NSColor, accentColor: NSColor) {
        let settings = AlkuGramSettingsStore.shared.current
        guard settings.showEditHistory, let history = message.attributes.first(where: { $0 is EditHistoryMessageAttribute }) as? EditHistoryMessageAttribute, !history.previousTexts.isEmpty else {
            return
        }
        let isBot = (message.author as? TelegramUser)?.botInfo != nil || (message.peers[message.id.peerId] as? TelegramUser)?.botInfo != nil
        if isBot && !settings.trackBotMessages {
            return
        }
        let textFont = NSFont.systemFont(ofSize: fontSize)
        if settings.smartEditHistory, text.string == message.text, let previous = history.previousTexts.last, let diff = alkuGramWordDiff(old: previous, new: message.text) {
            // A gray accent (the black-and-white theme) does not tell new words apart: underline them too.
            let accent = accentColor.usingColorSpace(.deviceRGB)
            let grayAccent = accent.map { $0.saturationComponent < 0.08 } ?? false
            for range in diff.inserted where range.location >= 0 && range.location + range.length <= text.length {
                text.addAttribute(.foregroundColor, value: accentColor, range: range)
                if grayAccent {
                    text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue as NSNumber, range: range)
                }
            }
            // From the end, so earlier offsets stay valid.
            for removal in diff.removed.sorted(by: { $0.location > $1.location }) {
                let location = min(max(0, removal.location), text.length)
                var attributes: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: grayColor, .strikethroughStyle: NSUnderlineStyle.single.rawValue as NSNumber]
                if location > 0, let paragraph = text.attribute(.paragraphStyle, at: location - 1, effectiveRange: nil) {
                    attributes[.paragraphStyle] = paragraph
                }
                let piece = NSMutableAttributedString(string: removal.text, attributes: attributes)
                let plain = text.string as NSString
                let isSpace: (Int) -> Bool = { index in
                    UnicodeScalar(plain.character(at: index)).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
                }
                let spaceAttributes: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: grayColor]
                if location < plain.length && !isSpace(location) {
                    piece.append(NSAttributedString(string: " ", attributes: spaceAttributes))
                }
                if location > 0 && !isSpace(location - 1) {
                    piece.insert(NSAttributedString(string: " ", attributes: spaceAttributes), at: 0)
                }
                text.insert(piece, at: location)
            }
            return
        }
        let historyFont = NSFont.systemFont(ofSize: max(11.0, floor(fontSize * 0.88)))
        for previous in history.previousTexts.suffix(EditHistoryMessageAttribute.maxStoredVersions).reversed() {
            text.append(NSAttributedString(string: "\n", attributes: [.font: historyFont, .foregroundColor: grayColor]))
            text.append(NSAttributedString(string: previous, attributes: [.font: historyFont, .foregroundColor: grayColor, .strikethroughStyle: NSUnderlineStyle.single.rawValue as NSNumber]))
        }
    }

    /// Our own forward gets a button that opens the message it was forwarded from (iOS: the forward source). The
    /// server gives no source for forwards out of private chats and groups, so core records it when sending.
    static func alkuGramForwardSource(_ message: Message, accountPeerId: PeerId) -> MessageId? {
        guard !message.flags.contains(.Incoming) || message.id.peerId == accountPeerId,
              message.id.namespace == Namespaces.Message.Cloud, message.forwardInfo != nil,
              let source = message.alkuGramForwardSourceId else { return nil }
        if message.id.peerId == accountPeerId, message.attributes.contains(where: { $0 is SourceReferenceMessageAttribute }) {
            return nil
        }
        return source
    }

    /// Views a post of a channel we own or administer gained over the last day (iOS `alkuGramViewsGain`).
    static func alkuGramViewsGain(_ message: Message, views: Int) -> Int? {
        guard views > 0, AlkuGramSettingsStore.shared.current.showViewsGain,
              let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info,
              channel.flags.contains(.isCreator) || channel.adminRights != nil,
              message.id.namespace == Namespaces.Message.Cloud else { return nil }
        return AlkuGramViewsTracker.shared.gain(peerId: message.id.peerId.id._internalGetInt64Value(), messageId: message.id.id, messageTimestamp: message.timestamp, views: views)
    }

    static func alkuGramEditLabel(_ label: String) -> String {
        AlkuGramSettingsStore.shared.current.showEditedMark ? "✏️ " + label : label
    }
}

private let alkuGramChatTimeWithSecondsFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.timeZone = NSTimeZone.local
    formatter.setLocalizedDateFormatFromTemplate("jms")
    return formatter
}()

/// AlkuGram: reactions are stored as "b:<emoji>" (built-in), "c:<file id>" (custom emoji) or "s" (stars, never sent by
/// a gesture). Same format as iOS (`alkuGramEncodeReaction`).
func alkuGramDecodeUpdateReaction(_ string: String) -> UpdateMessageReaction? {
    if string.hasPrefix("b:") {
        return .builtin(String(string.dropFirst(2)))
    } else if string.hasPrefix("c:"), let fileId = Int64(string.dropFirst(2)) {
        return .custom(fileId: fileId, file: nil)
    }
    return nil
}

/// AlkuGram: the triple-click reactions. False when off or the message takes no reactions.
func alkuGramTripleClickReact(_ message: Message, chatInteraction: ChatInteraction) -> Bool {
    let settings = AlkuGramSettingsStore.shared.current
    guard settings.tripleTapEnabled, message.id.namespace == Namespaces.Message.Cloud, chatInteraction.presentation.state != .selecting else {
        return false
    }
    let reactions = settings.tripleTapReactions.prefix(3).compactMap(alkuGramDecodeUpdateReaction)
    guard !reactions.isEmpty else { return false }
    if chatInteraction.presentation.interfaceState.replyMessageId?.messageId == message.id {
        chatInteraction.setupReplyMessage(nil, nil)
    }
    chatInteraction.context.engine.messages.setMessageReactions(ids: [message.id], reactions: reactions)
    return true
}

/// AlkuGram: the context menu of a bot's inline button (`markup:<row>:<column>` anchor) — copy its text, link, callback
/// data or inline query. Nil when the setting is off or the anchor has no button.
func alkuGramBotButtonMenu(anchor: String, messages: [Message]) -> ContextMenu? {
    guard AlkuGramSettingsStore.shared.current.buttonContextMenu else { return nil }
    let parts = anchor.split(separator: ":")
    guard parts.count == 3, let row = Int(parts[1]), let column = Int(parts[2]) else { return nil }
    guard let attribute = messages.lazy.compactMap({ $0.attributes.first(where: { $0 is ReplyMarkupMessageAttribute }) as? ReplyMarkupMessageAttribute }).first,
          attribute.rows.indices.contains(row), attribute.rows[row].buttons.indices.contains(column) else { return nil }
    let button = attribute.rows[row].buttons[column]
    let menu = ContextMenu()
    func add(_ title: String, _ value: String) {
        guard !value.isEmpty else { return }
        menu.addItem(ContextMenuItem(title, handler: {
            copyToClipboard(value)
        }, itemImage: MenuAnimation.menu_copy.value))
    }
    add(alkuL("Скопировать текст кнопки", "Copy Button Text"), button.title)
    switch button.action {
    case let .url(url):
        add(alkuL("Скопировать ссылку", "Copy Link"), url)
    case let .urlAuth(url, _):
        add(alkuL("Скопировать ссылку", "Copy Link"), url)
    case let .callback(_, data):
        let bytes = data.makeData()
        let text = String(data: bytes, encoding: .utf8) ?? bytes.map { String(format: "%02x", $0) }.joined()
        add(alkuL("Скопировать данные кнопки", "Copy Callback Data"), text)
    case let .switchInline(_, query, _):
        add(alkuL("Скопировать inline-запрос", "Copy Inline Query"), query)
    case let .copyText(payload):
        add(alkuL("Скопировать текст", "Copy Text"), payload)
    case let .openWebView(url, _):
        add(alkuL("Скопировать ссылку", "Copy Link"), url)
    default:
        break
    }
    return menu.items.isEmpty ? nil : menu
}

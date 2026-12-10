import Cocoa
import AlkuGram
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TGUIKit

/// AlkuGram: "Unread count on avatars". In a group, the sender's avatar beside their messages shows how many
/// unread messages we have in the private chat with them (the iOS `ChatMessageAvatarHeader` badge).
final class AlkuGramAvatarUnreadBadge {
    private static let height: CGFloat = 16

    let layer = CALayer()
    private let text = CATextLayer()
    private let disposable = MetaDisposable()
    private var peerId: PeerId?
    private var count = 0

    init() {
        layer.isHidden = true
        layer.anchorPoint = .zero
        layer.cornerRadius = Self.height / 2
        layer.borderWidth = 1.5
        layer.zPosition = 10
        text.alignmentMode = .center
        text.contentsScale = System.backingScale
        text.font = NSFont.boldSystemFont(ofSize: 10)
        text.fontSize = 10
        text.foregroundColor = NSColor.white.cgColor
        layer.addSublayer(text)
    }

    deinit {
        disposable.dispose()
    }

    /// `chatPeerId` is the chat the avatar is shown in; the badge appears only in groups and channels.
    func update(context: any AccountContextProtocol, author: Peer?, chatPeerId: PeerId, avatarSize: CGFloat) {
        let authorId: PeerId?
        if AlkuGramSettingsStore.shared.current.unreadCountOnAvatars, let author, author.id.namespace == Namespaces.Peer.CloudUser,
           author.id != context.peerId, chatPeerId.namespace != Namespaces.Peer.CloudUser, chatPeerId.namespace != Namespaces.Peer.SecretChat {
            authorId = author.id
        } else {
            authorId = nil
        }
        layout(avatarSize: avatarSize)
        guard authorId != peerId else { return }
        peerId = authorId
        apply(0, avatarSize: avatarSize)
        guard let authorId else {
            disposable.set(nil)
            return
        }
        disposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: authorId))
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] count in
            self?.apply(count, avatarSize: avatarSize)
        }))
    }

    private func apply(_ count: Int, avatarSize: CGFloat) {
        self.count = count
        layer.isHidden = count <= 0
        guard count > 0 else { return }
        text.string = count > 999 ? "999+" : "\(count)"
        layer.backgroundColor = theme.colors.accent.cgColor
        layer.borderColor = theme.chatBackground.cgColor
        layout(avatarSize: avatarSize)
    }

    private func layout(avatarSize: CGFloat) {
        guard count > 0, let string = text.string as? String else { return }
        let textWidth = ceil((string as NSString).size(withAttributes: [.font: NSFont.boldSystemFont(ofSize: 10)]).width)
        let width = max(Self.height, textWidth + 8)
        let height = Self.height
        // Overlaps the avatar's bottom-right corner, like the iOS badge.
        let x = min(avatarSize - 4 - height / 2, avatarSize + 4 - width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = NSMakeRect(x, avatarSize - height + 2, width, height)
        text.frame = NSMakeRect(0, (height - 13) / 2, width, 13)
        CATransaction.commit()
    }
}

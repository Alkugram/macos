import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import Localization
import TelegramContext
import TelegramTheme
import StoriesUI
import HiddenChats
import AlkuGram
import LocalAnimations

public final class ChatListRevealItem {
    struct SelectedFolder: Equatable {
        let id: Int32
        let index: Int
        let title: String
        let unread: ChatListFilterBadge?
        let colors: [NSColor]
        let font: NSFont
    }

    var selectedFolder: SelectedFolder? {
        guard let index = tabs.firstIndex(of: selected) else { return nil }
        let colors = presentation.colors
        return SelectedFolder(id: ChatListUIHooks.shared.chatListFilterId(selected), index: index, title: selected.title,
                              unread: counters.count(for: selected), colors: [colors.border, colors.accent, colors.grayText, colors.text],
                              font: .normal(.text))
    }
    let action: ((ChatListFilter) -> Void)?
    let context: (any AccountContextProtocol)?
    let tabs: [ChatListFilter]
    let selected: ChatListFilter
    let counters: ChatListFilterBadges
    let presentation = theme
    private let _menuItems: ((ChatListFilter, Int?, Bool?) -> [ContextMenuItem])?
    let getCurrentStoriesState: () -> StoryListChatListRowItem.InterfaceState?
    public let height: CGFloat = 30

    public init(context: any AccountContextProtocol, tabs: [ChatListFilter], selected: ChatListFilter, counters: ChatListFilterBadges, action: ((ChatListFilter) -> Void)? = nil, menuItems: ((ChatListFilter, Int?, Bool?) -> [ContextMenuItem])? = nil, getCurrentStoriesState: @escaping () -> StoryListChatListRowItem.InterfaceState? = { return nil }) {
        self.action = action
        self.context = context
        self.tabs = tabs
        self.selected = selected
        self.counters = counters
        self._menuItems = menuItems
        self.getCurrentStoriesState = getCurrentStoriesState
    }

    public func menuItems(for item: ChatListFilter, unreadCount: Int?) -> Signal<[ContextMenuItem], NoError> {
        let id = ChatListUIHooks.shared.chatListFilterId(item)
        guard let context = self.context else {
            return .complete()
        }
        
        let filterPeersAreMuted: Signal<Bool, NoError> = context.engine.peers.currentChatListFilters()
        |> take(1)
        |> mapToSignal { filters -> Signal<Bool, NoError> in
            guard let filter = filters.first(where: { ChatListUIHooks.shared.chatListFilterId($0) == id }) else {
                return .single(false)
            }
            guard case let .filter(_, _, _, data) = filter else {
                return .single(false)
            }
            let visibility = HiddenChatsContext.context(for: context.account).current
            return context.engine.data.get(
                EngineDataList(data.includePeers.peers.filter { visibility.allowsActivity(from: $0) }.map(TelegramEngine.EngineData.Item.Peer.NotificationSettings.init(id:)))
            )
            |> map { list -> Bool in
                for item in list {
                    switch item.muteState {
                    case .default, .unmuted:
                        return false
                    default:
                        break
                    }
                }
                return true
            }
        } |> deliverOnMainQueue
        
        return filterPeersAreMuted |> map { [weak self] allMuted in
            var items = self?._menuItems?(item, unreadCount, allMuted) ?? []
            // AlkuGram: Touch ID lock for a folder (iOS: folder menu ▸ Lock).
            if case .filter = item {
                let locked = AlkuGramChatRules.shared.isFolderLocked(id)
                items.append(ContextSeparatorItem())
                items.append(ContextMenuItem(locked ? alkuL("Снять замок с папки", "Unlock Folder") : alkuL("Замок на папку", "Lock Folder"), handler: {
                    if locked {
                        alkuGramAuthenticate(reason: alkuL("Снять замок с папки", "Unlock the folder")) { success in
                            if success { AlkuGramChatRules.shared.setFolderLocked(id, false) }
                        }
                    } else {
                        AlkuGramChatRules.shared.setFolderLocked(id, true)
                    }
                }, itemImage: MenuAnimation.menu_lock.value))
            }
            return items
        }
    }

    static func accessibilityTabTitle(_ title: String, unreadCount: Int?) -> String {
        if let count = unreadCount, count > 0 {
            return title + ", " + L.voiceOver.chatUnreadMessages(count)
        }
        return title
    }
}

import AlkuGram
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import AlertsUI
import LockdownDialogs
import ChatHistoryModel
import FeatureNavigation
import InputDataUI
import LocalAnimations
import TelegramContext
import TelegramUtils

extension ChatController {
    func buildChatActionsMenu() -> ContextMenu? {
        let context = self.context
        let chatLocation = self.chatLocation

        guard !context.isFrozen else {
            return nil
        }

        let chatInteraction = self.chatInteraction
        if let user = chatInteraction.presentation.mainPeer as? TelegramUser,
           let botInfo = user.botInfo,
           botInfo.flags.contains(.hasForum),
           user.restrictionText(context.contentSettings) == nil {
            let menu = ContextMenu(betterInside: true)
            menu.addItem(ContextMenuItem(L.context.menuSearch, handler: { [weak self] in
                self?.chatInteraction.update { current in
                    current.updatedSearchMode(.init(inSearch: true))
                }
                self?.genericView.applySearchResponder()
            }, itemImage: MenuAnimation.menu_search.value))
            if botInfo.flags.contains(.forumManagedByUser) {
                menu.addItem(ContextMenuItem(L.forumTopic.titleCreate, handler: { [weak self] in
                    self?.chatInteraction.updateChatLocationThread(Message.newTopicThreadId)
                }, itemImage: MenuAnimation.menu_edit.value))
            }
            return menu
        }

        guard let peerView = self.currentPeerView, peerViewMainPeer(peerView)?.restrictionText(context.contentSettings) == nil else {
            return nil
        }

        let menu = ContextMenu(betterInside: true)
        let mode = self.mode
        var items: [ContextMenuItem] = []
        let peerId = chatLocation.peerId

        switch self.mode {
        case .scheduled:
            items.append(ContextMenuItem(L.chat.contextClearScheduled, handler: {
                verifyAlert_button(for: context.window, header: L.chat.contextClearScheduledConfirmHeader, information: L.chat.contextClearScheduledConfirmInfo, ok: L.chat.contextClearScheduledConfirmOK, successHandler: { _ in
                    confirmLockdownDestructiveAction(for: context.window, scope: .extended, title: L.chat.contextClearScheduledConfirmHeader, information: L.chat.contextClearScheduledConfirmInfo, action: L.chat.contextClearScheduledConfirmOK) { confirmed in
                        guard confirmed else { return }
                        if let threadId = chatLocation.threadId {
                            let signal = context.account.postbox.transaction { transaction -> [MessageId] in
                                var messageIds: [MessageId] = []
                                for namespace in Namespaces.Message.allScheduled {
                                    transaction.withAllMessages(peerId: peerId, namespace: namespace) { message in
                                        if message.threadId == threadId {
                                            messageIds.append(message.id)
                                        }
                                        return true
                                    }
                                }
                                return messageIds
                            } |> mapToSignal { messageIds in
                                return context.engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forLocalPeer)
                            }
                            _ = signal.start()
                        } else {
                            _ = context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: .scheduledMessages).start()
                        }
                    }
                })
            }, itemImage: MenuAnimation.menu_schedule_message.value))
        case .history:

            if let peer = peerViewMainPeer(peerView), TelegramUtilsHooks.shared.peerIsForum(peer) && peer.displayForumAsTabs(splitState: context.layout) && chatSidebarKind(chatInteraction.presentation) != .forum {
                items.append(ContextMenuItem(L.forumTopic.contextNew, handler: {
                    ChatUIHooks.shared.createForumTopic(peer.id, context)
                }, itemImage: MenuAnimation.menu_plus.value))

                items.append(ContextSeparatorItem())
            }

            switch chatLocation {
            case let .peer(peerId):

                items.append(ContextMenuItem(L.chat.contextEdit1, handler: { [weak self] in
                    self?.changeState()
                }, itemImage: MenuAnimation.menu_edit.value))

                if peerId != repliesPeerId {
                    items.append(ContextMenuItem(L.chat.contextInfo, handler: { [weak self] in
                        self?.chatInteraction.openInfo(peerId, false, nil, nil)
                    }, itemImage: MenuAnimation.menu_show_info.value))
                }


                if let notificationSettings = peerView.notificationSettings as? TelegramPeerNotificationSettings, !self.isAdChat {
                    if chatInteraction.peerId != context.peerId && chatSidebarKind(chatInteraction.presentation) == nil {
                        let isMuted = notificationSettings.isRemovedFromTotalUnreadCount(default: chatInteraction.presentation.mutedByDefault)
                        items.append(ContextMenuItem(!isMuted ? L.chat.contextEnableNotifications : L.chat.contextDisableNotifications, handler: { [weak self] in
                            self?.chatInteraction.toggleNotifications(isMuted)
                        }, itemImage: isMuted ? MenuAnimation.menu_unmuted.value : MenuAnimation.menu_mute.value))
                    }
                }

                if let peer = peerView.peers[peerView.peerId], let mainPeer = peerViewMainPeer(peerView), !mainPeer.isMonoForum {

                    var activeCall = (peerView.cachedData as? CachedGroupData)?.activeCall
                    activeCall = activeCall ?? (peerView.cachedData as? CachedChannelData)?.activeCall

                    let canDeleteForAll: Bool? = (peerView.cachedData as? CachedChannelData)?.flags.contains(.canDeleteHistory)

                    if peer.groupAccess.canMakeVoiceChat {
                        var isLiveStream: Bool = false
                        if let peer = peer as? TelegramChannel {
                            isLiveStream = peer.isChannel || peer.flags.contains(.isGigagroup)
                        }
                        items.append(ContextMenuItem(isLiveStream ? L.peerInfo.actionLiveStream : L.peerInfo.actionVoiceChat, handler: { [weak self] in
                            self?.makeVoiceChat(activeCall, callJoinPeerId: nil)
                        }, itemImage: MenuAnimation.menu_video_chat.value))
                    }
                    if peer.isUser, peer.id != context.peerId {
                        if !peer.isBot, !isServicePeer(peer) {
                            items.append(ContextMenuItem(L.peerInfo.actionVideoCall, handler: { [weak self] in
                                self?.chatInteraction.call(isVideo: true)
                            }, itemImage: MenuAnimation.menu_video_call.value))
                        }

                        if !isServicePeer(peer) {
                            items.append(ContextMenuItem(L.chat.contextCreateGroup, handler: { [weak self] in
                                self?.createGroup()
                            }, itemImage: MenuAnimation.menu_create_group.value))
                        }
                        if !isServicePeer(peer), chatInteraction.presentation.sendPaidMessageStars == nil {
                            items.append(ContextMenuItem(L.peerInfo.chatBackground, handler: { [weak self] in
                                self?.showChatThemeSelector()
                            }, itemImage: MenuAnimation.menu_change_colors.value))
                        }
                    }
                    let deleteChat = { [weak self] in
                        guard let `self` = self else { return }
                        let signal = ChatUIHooks.shared.removeChatInteractively(context, self.chatInteraction.peerId, self.chatInteraction.peer?.id) |> filter { $0 } |> mapToSignal { _ -> Signal<ChatLocation?, NoError> in
                            return context.globalPeerHandler.get() |> take(1)
                        } |> deliverOnMainQueue

                        self.deleteChatDisposable.set(signal.start(next: { [weak self] location in
                            if location == self?.chatInteraction.chatLocation {
                                self?.context.bindings.rootNavigation().close()
                            }
                        }))
                    }

                    let animation: LocalAnimatedSticker
                    let text: String
                    if peer.isGroup {
                        text = L.chatList.contextDeleteAndExit
                        animation = .menu_delete
                    } else if peer.isChannel {
                        text = L.chatList.contextLeaveChannel
                        animation = .menu_leave
                    } else if peer.isSupergroup {
                        text = L.chatList.contextLeaveGroup
                        animation = .menu_leave
                    } else {
                        text = L.chatList.contextDeleteChat
                        animation = .menu_delete
                    }

                    if self.chatInteraction.hiddenChatsFloor == nil, ChatNavigationHooks.shared.canExportChat(peer, peerView.cachedData) {
                        items.append(ContextMenuItem(ChatNavigationHooks.shared.chatExportMenuTitle(), handler: {
                            ChatNavigationHooks.shared.showChatExport(context, mainPeer)
                        }, itemImage: MenuAnimation.menu_file.value))
                    }

                    // AlkuGram: this chat's own rules (stored on this Mac): lock, no read receipts, no "typing…".
                    if self.chatInteraction.hiddenChatsFloor == nil {
                        let rulesPeerId = peer.id
                        let rulesItem = ContextMenuItem(alkuL("Правила чата", "Chat Rules"), itemImage: MenuAnimation.menu_lock.value)
                        let rulesMenu = ContextMenu()
                        let rules: [(AlkuGramChatRule, String)] = [
                            (.locked, alkuL("Вход по Touch ID / паролю", "Open with Touch ID / Password")),
                            (.noRead, alkuL("Не отправлять прочтение", "Don’t Send Read Receipts")),
                            (.noTyping, alkuL("Не показывать «печатает…»", "Hide “typing…”")),
                        ]
                        for (rule, title) in rules {
                            let enabled = AlkuGramChatRules.shared.has(rule, rulesPeerId)
                            rulesMenu.addItem(ContextMenuItem(title, handler: {
                                if rule == .locked, enabled {
                                    // Turning the lock off asks for Touch ID too, or anyone at the Mac could remove it.
                                    alkuGramAuthenticate(reason: alkuL("снять защиту с чата", "remove a chat's lock"), completion: { success in
                                        if success { AlkuGramChatRules.shared.set(rule, false, peerId: rulesPeerId) }
                                    })
                                } else {
                                    AlkuGramChatRules.shared.set(rule, !enabled, peerId: rulesPeerId)
                                }
                            }, state: enabled ? .on : nil))
                        }
                        if #available(macOS 10.15, *), rulesPeerId.namespace == Namespaces.Peer.CloudUser, rulesPeerId != context.peerId {
                            let hidden = AlkuGramHidden.shared.isHiddenMode(accountPeerId: context.peerId, peerId: rulesPeerId)
                            rulesMenu.addItem(ContextSeparatorItem())
                            rulesMenu.addItem(ContextMenuItem(alkuL("Скрытые сообщения 🤫", "Hidden Messages 🤫"), handler: {
                                AlkuGramHidden.shared.setHiddenMode(!hidden, accountPeerId: context.peerId, peerId: rulesPeerId)
                            }, state: hidden ? .on : nil))
                            rulesMenu.addItem(ContextMenuItem(alkuL("Сверить ключи", "Verify Keys"), handler: {
                                AlkuGramHiddenVerify.run(context: context, peerId: rulesPeerId)
                            }))
                        }
                        rulesItem.submenu = rulesMenu
                        items.append(rulesItem)
                    }

                    // AlkuGram: block / unblock every member in the personal block list.
                    if self.chatInteraction.hiddenChatsFloor == nil, AlkuGramMassBlock.canMassBlock(peer, cachedData: peerView.cachedData) {
                        let cachedData = peerView.cachedData
                        items.append(ContextMenuItem(alkuL("Заблокировать всех участников", "Block All Members"), handler: {
                            AlkuGramMassBlock.run(context: context, peer: peer, cachedData: cachedData, block: true)
                        }, itemImage: MenuAnimation.menu_restrict.value))
                        items.append(ContextMenuItem(alkuL("Разблокировать всех участников", "Unblock All Members"), handler: {
                            AlkuGramMassBlock.run(context: context, peer: peer, cachedData: cachedData, block: false)
                        }, itemImage: MenuAnimation.menu_unblock.value))
                    }

                    if !items.isEmpty {
                        items.append(ContextSeparatorItem())
                    }

                    if peer.canManageDestructTimer && context.peerId != peer.id, !isServicePeer(peer) && !peer.isSecretChat, chatInteraction.presentation.sendPaidMessageStars == nil {

                        let best: (Int32) -> MenuAnimation = { value in
                            if value == Int32.secondsInDay {
                                return MenuAnimation.menu_autodelete_1d
                            }
                            if value == Int32.secondsInWeek {
                                return MenuAnimation.menu_autodelete_1w
                            }
                            if value == Int32.secondsInMonth {
                                return MenuAnimation.menu_autodelete_1m
                            }
                            if value == 0 {
                                return MenuAnimation.menu_autodelete_never
                            }
                            return MenuAnimation.menu_autodelete_customize
                        }

                        var selected: Int32 = 0
                        var values: [Int32] = [0, .secondsInDay, .secondsInWeek, .secondsInMonth]

                        if let timeout = chatInteraction.presentation.messageSecretTimeout?.timeout {
                            if !values.contains(timeout.effectiveValue) {
                                values.append(timeout.effectiveValue)
                            }
                            selected = timeout.effectiveValue
                        }
                        let item = ContextMenuItem(L.chat.contextAutoDelete, handler: {
                            clearHistory(context: context, peer: peer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll)
                        }, itemImage: selected == 0 ? MenuAnimation.menu_secret_chat.value : best(selected).value)

                        let submenu = ContextMenu()

                        let updateTimer: (Int32) -> Void = { value in
                            _ = showModalProgress(signal: context.engine.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: peerId, timeout: value == 0 ? nil : value), for: context.window).start()
                        }

                        for value in values {
                            if value == 0 {
                                submenu.addItem(ContextMenuItem(L.autoremoveMessages.never, handler: {
                                    updateTimer(value)
                                }, state: selected == value ? .on : nil, itemImage: best(value).value))
                            } else {
                                submenu.addItem(ContextMenuItem(autoremoveLocalized(Int(value)), handler: {
                                    updateTimer(value)
                                }, state: selected == value ? .on : nil, itemImage: best(value).value))
                            }
                        }

                        item.submenu = submenu
                        items.append(item)
                    }
                    if peer.canClearHistory || (peer.canManageDestructTimer && context.peerId != peer.id) {
                        items.append(ContextMenuItem(L.chat.contextClearHistory, handler: {
                            clearHistory(context: context, peer: peer, mainPeer: mainPeer, canDeleteForAll: canDeleteForAll)
                        }, itemImage: MenuAnimation.menu_clear_history.value))
                    }


                    items.append(ContextMenuItem(text, handler: deleteChat, itemMode: .destruct, itemImage: animation.value))

                }
            case .thread:
                break
            }
        case .pinned:
            items.append(ContextMenuItem(L.chat.contextEdit1, handler: { [weak self] in
                self?.changeState()
            }, itemImage: MenuAnimation.menu_edit.value))
        case .thread:
            items.append(ContextMenuItem(L.chat.contextEdit1, handler: { [weak self] in
                self?.changeState()
            }, itemImage: MenuAnimation.menu_edit.value))
            let threadId = self.chatLocation.threadId
            if let threadId = threadId, let threadData = chatInteraction.presentation.threadInfo, let peer = chatInteraction.peer {
                if threadData.isOwnedByMe || peer.isAdmin {
                    if !mode.isSavedMessagesThread {
                        items.append(ContextMenuItem(!threadData.isClosed ? L.chatList.contextPause : L.chatList.contextStart, handler: {
                            _ = context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: !threadData.isClosed).start()
                        }, itemImage: !threadData.isClosed ? MenuAnimation.menu_pause.value : MenuAnimation.menu_play.value))

                        items.append(ContextSeparatorItem())
                    }
                    if threadId != 1 {
                        items.append(ContextMenuItem(L.chatList.contextDelete, handler: {
                            _ = ChatUIHooks.shared.removeThreadInteractively(context, peerId, threadId, nil).start()
                        }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
                    }
                }
            }
        case let .customChatContents(contents):
            let custom = contents.headerMenuItems
            items.append(contentsOf: custom)
            if case .aiAssistant = contents.kind {
            } else {
                if !custom.isEmpty {
                    items.append(ContextSeparatorItem())
                }
                items.append(ContextMenuItem(L.chat.contextEdit1, handler: { [weak self] in
                    self?.changeState()
                }, itemImage: MenuAnimation.menu_edit.value))
            }
        case let .customLink(contents):
            items.append(ContextMenuItem(L.chat.contextBusinessLinkEditName, handler: {
                contents.editName?()
            }, itemImage: MenuAnimation.menu_edit.value))
        case .preview:
            break
        }

        let sidebarItems = forumSidebarMenuItems()
        if !sidebarItems.isEmpty {
            items = sidebarItems + (items.isEmpty ? [] : [ContextSeparatorItem()]) + items
        }

        if let translation = chatTranslationMenuItem(chatInteraction: chatInteraction) {
            if !items.isEmpty {
                items.insert(ContextSeparatorItem(), at: 0)
            }
            items.insert(translation, at: 0)
        }

        guard !items.isEmpty else {
            return nil
        }

        for item in items {
            menu.addItem(item)
        }
        if mode == .history, let plugins = ChatPluginHooks.chatMenu?(context, peerId), !plugins.isEmpty {
            if !items.isEmpty { menu.addItem(ContextSeparatorItem()) }
            for item in plugins { menu.addItem(item) }
        }
        return menu
    }

    func openPhotoFromHeader() {
        let bubbles = genericView.bubblesView
        if bubbles.hasStories {
            chatInteraction.openStories({ [weak self] peerId, _, _ in
                if self?.chatInteraction.peerId == peerId {
                    return self?.genericView.bubblesView.storyTransitionControl
                } else {
                    return nil
                }
            }, { [weak self] signal in
                guard let self = self else { return }
                SetOpenStoryDisposable(self.genericView.bubblesView.pushStoryLoading(signal: signal))
            })
        } else {
            if chatInteraction.mode == .history, chatInteraction.peerId != chatInteraction.interactionContext.peerId {
                if let peer = chatInteraction.presentation.mainPeer, let large = peer.largeProfileImage {
                    showPhotosGallery(context: chatInteraction.interactionContext, peerId: peer.id, firstStableId: AnyHashable(large.resource.id.stringRepresentation), bubbles, nil)
                    return
                }
            }
        }
    }

    func updateBubblesBackButton() {
        guard isLoaded() else { return }
        guard let nav = navigationController else {
            genericView.bubblesView.hasBackButton = false
            genericView.bubblesView.isCloseButton = false
            return
        }
        let prev = nav.previousController
        let previousIsEmpty = prev.map(FeatureNavigationHooks.shared.isEmptyChatController) ?? false
        let stackHas = nav.stackCount > 1 && !previousIsEmpty
        let isClose = mode == .preview && nav.stackCount <= 1
        genericView.bubblesView.hasBackButton = stackHas || isClose
        genericView.bubblesView.isCloseButton = isClose
    }

    func openPeerInfoFromHeader() {
        let chatInteraction = self.chatInteraction
        if chatInteraction.mode.customChatContents?.openHeaderProfile(in: navigationController) == true {
            return
        }
        if let action = chatInteraction.mode.customChatContents?.headerTitleAction {
            action()
            return
        }
        let origin = chatInteraction.captureAnalyticsContext()
        if chatInteraction.mode == .history {
            if chatInteraction.presentation.reportMode != nil {

            } else if chatInteraction.peerId == repliesPeerId {

            } else if chatInteraction.peerId == chatInteraction.interactionContext.peerId {
                if let controller = ChatUIHooks.shared.makePeerMediaControllerObserved(chatInteraction.interactionContext, chatInteraction.peerId, isBot: false, analyticsContext: origin) {
                    chatInteraction.interactionContext.bindings.rootNavigation().push(controller)
                }
            } else {
                switch chatInteraction.chatLocation {
                case let .peer(peerId):
                    chatInteraction.openInfoObserved(peerId, false, nil, nil, analyticsContext: origin)
                case let .thread(data):
                    if data.isMonoforumPost {
                        chatInteraction.openInfoObserved(PeerId(data.threadId), false, nil, nil, analyticsContext: origin)
                    } else {
                        chatInteraction.openInfoObserved(data.peerId, false, nil, nil, analyticsContext: origin)
                    }
                }
            }
        } else if chatInteraction.mode == .preview {
            var peerId = chatInteraction.peerId
            var threadInfo: ThreadInfo?
            if case let .thread(data) = chatInteraction.chatLocation, data.threadId != Message.newTopicThreadId {
                if data.isMonoforumPost || data.peerId == context.peerId {
                    peerId = PeerId(data.threadId)
                } else {
                    threadInfo = ThreadInfo(message: data, isChannelPost: false, isMonoforumPost: data.isMonoforumPost, isEmpty: false, contextHolder: chatLocationContextHolder)
                }
            }
            navigationController?.modal?.close()
            ChatUIHooks.shared.pushPeerInfoObserved(context.bindings.rootNavigation(), context, peerId, threadInfo, nil, nil, nil, analyticsContext: origin)
        } else if chatInteraction.presentation.isTopicMode {
            chatInteraction.openInfoObserved(chatInteraction.peerId, false, nil, nil, analyticsContext: origin)
        } else if chatInteraction.mode.isSavedMessagesThread, let threadId = chatInteraction.chatLocation.threadId {
            chatInteraction.openInfoObserved(PeerId(threadId), false, nil, nil, analyticsContext: origin)
        }
    }

    func createGroup() {
        ChatUIHooks.shared.createGroupDirectly(context, [self.chatLocation.peerId])
    }

    func makeVoiceChat(_ current: CachedChannelData.ActiveCall?, callJoinPeerId: PeerId?) {
        let context = self.context
        let peerId = self.chatLocation.peerId
        if let activeCall = current {
            let join:(PeerId, Date?, Bool)->Void = { joinAs, _, _ in
                _ = ChatUIHooks.shared.requestOrJoinGroupCall(context, peerId, joinAs, activeCall, nil, nil, nil).start(next: { result in
                    switch result {
                    case let .samePeer(callContext), let .success(callContext):
                        ChatNavigationHooks.shared.applyGroupCallResult(context.sharedContext, callContext)
                    default:
                        alert(for: context.window, info: L.error.anError)
                    }
                })
            }
            
            if let callJoinPeerId = callJoinPeerId {
                join(callJoinPeerId, nil, false)
            } else {
                ChatNavigationHooks.shared.selectGroupCallJoiner(context, peerId, join)
            }
        } else {
            ChatUIHooks.shared.createVoiceChatCanBeScheduled(context, peerId, true)
        }
    }

}


/// AlkuGram: four emoji both people compare to be sure no hidden-message key was substituted (iOS: profile ▸ AlkuGram ▸
/// Verify Keys).
enum AlkuGramHiddenVerify {
    static func run(context: any AccountContextProtocol, peerId: PeerId) {
        let accountPeerId = context.peerId
        let accountId = accountPeerId.id._internalGetInt64Value()
        let peerUserId = peerId.id._internalGetInt64Value()
        let window = context.window
        _ = (AlkuGramHidden.shared.lookup(userIds: [accountId, peerUserId], force: true) |> deliverOnMainQueue).start(next: { keys in
            guard let peerKeys = keys[peerUserId], !peerKeys.isEmpty else {
                alert(for: window, header: alkuL("Нет ключа", "No Key"), info: alkuL("Собеседник не пользуется скрытыми сообщениями AlkuGram (или у него старая версия).", "This person doesn't use AlkuGram hidden messages (or has an old version)."))
                return
            }
            let emoji = AlkuGramHidden.shared.fingerprint(accountPeerId: accountPeerId, ownKeys: keys[accountId] ?? [], peerKeys: peerKeys)
            let changed = !AlkuGramHidden.shared.newKeys(userId: peerUserId, keys: peerKeys, accountPeerId: accountPeerId).isEmpty
            var text = alkuL("Попросите собеседника сверить ключи у себя. Если у обоих эти четыре эмодзи одинаковые, никто не подменил ключи и скрытые сообщения читаете только вы двое.", "Ask them to verify keys on their side. If you both see the same four emoji, no key was substituted and only the two of you read your hidden messages.")
            text += "\n\n" + alkuL("Устройств собеседника: \(peerKeys.count).", "Their devices: \(peerKeys.count).")
            if changed {
                text += alkuL(" Ключи изменились с прошлого раза.", " The keys changed since last time.")
            }
            let panel = NSAlert()
            panel.messageText = emoji.joined(separator: "  ")
            panel.informativeText = text
            panel.addButton(withTitle: alkuL("Совпали", "They Match"))
            panel.addButton(withTitle: alkuL("Не совпали", "They Differ"))
            switch panel.runModal() {
            case .alertFirstButtonReturn:
                AlkuGramHidden.shared.trust(userId: peerUserId, keys: peerKeys, accountPeerId: accountPeerId)
            default:
                alert(for: window, header: alkuL("Сверка ключей", "Verify Keys"), info: alkuL("Не отправляйте этому человеку скрытых сообщений: его ключ мог быть подменён. Попросите его переустановить AlkuGram или выключить и снова включить скрытые сообщения, затем сверьте ещё раз.", "Don't send this person hidden messages: their key may have been substituted. Ask them to reinstall AlkuGram or turn hidden messages off and on, then compare again."))
            }
        })
    }
}

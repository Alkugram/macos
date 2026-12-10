import Cocoa
import AlkuGram
import AlertsUI
import LoomNative
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

/// AlkuGram: "Block / Unblock All Members" — adds every listed member of a group or channel to the account's own block
/// list (contacts.block), not the chat's ban list. Exceptions (contacts, admins, bots) are AlkuGram ▸ Chats settings.
/// Port of iOS `AlkuGramMassBlock`: one request at a time with a pause, so Telegram doesn't answer FLOOD_WAIT.
enum AlkuGramMassBlock {
    private struct Member {
        let peer: Peer
        let isAdmin: Bool
    }

    static func canMassBlock(_ peer: Peer, cachedData: CachedPeerData?) -> Bool {
        if peer is TelegramGroup {
            return true
        }
        if let channel = peer as? TelegramChannel {
            if channel.flags.contains(.isCreator) || channel.adminRights != nil {
                return true
            }
            if case .group = channel.info, let cachedData = cachedData as? CachedChannelData {
                return cachedData.flags.contains(.canDisplayParticipants)
            }
        }
        return false
    }

    private static func channelMembers(context: any AccountContextProtocol, peerId: PeerId) -> Signal<[Member], NoError> {
        let pageSize: Int32 = 200
        func page(offset: Int32, collected: [Member]) -> Signal<[Member], NoError> {
            return context.engine.peers.channelMembers(peerId: peerId, category: .recent(.all), offset: offset, limit: pageSize)
            |> mapToSignal { participants -> Signal<[Member], NoError> in
                let participants = participants ?? []
                var collected = collected
                for participant in participants {
                    var isAdmin = false
                    switch participant.participant {
                    case .creator:
                        isAdmin = true
                    case let .member(_, _, adminInfo, _, _, _):
                        isAdmin = adminInfo != nil
                    }
                    collected.append(Member(peer: participant.peer._asPeer(), isAdmin: isAdmin))
                }
                if participants.count < Int(pageSize) || collected.count >= 10_000 {
                    return .single(collected)
                }
                return page(offset: offset + pageSize, collected: collected)
            }
        }
        return page(offset: 0, collected: [])
    }

    private static func groupMembers(context: any AccountContextProtocol, cachedData: CachedGroupData?) -> Signal<[Member], NoError> {
        guard let participants = cachedData?.participants?.participants else {
            return .single([])
        }
        return context.engine.data.get(EngineDataMap(participants.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0.peerId) }))
        |> map { peers -> [Member] in
            return participants.compactMap { participant -> Member? in
                guard let peer = peers[participant.peerId] ?? nil else { return nil }
                let isAdmin: Bool
                switch participant {
                case .creator, .admin: isAdmin = true
                case .member: isAdmin = false
                }
                return Member(peer: peer._asPeer(), isAdmin: isAdmin)
            }
        }
    }

    private static func blockedPeerIds(context: any AccountContextProtocol) -> Signal<Set<PeerId>, NoError> {
        return Signal { subscriber in
            let blockedContext = BlockedPeersContext(account: context.account, subject: .blocked)
            let disposable = (blockedContext.state |> deliverOnMainQueue).start(next: { state in
                if state.canLoadMore {
                    if !state.isLoadingMore {
                        blockedContext.loadMore()
                    }
                } else if !state.isLoadingMore {
                    subscriber.putNext(Set(state.peers.map(\.peerId)))
                    subscriber.putCompletion()
                }
            })
            return ActionDisposable {
                disposable.dispose()
                let _ = blockedContext
            }
        }
        |> runOn(Queue.mainQueue())
    }

    static func run(context: any AccountContextProtocol, peer: Peer, cachedData: CachedPeerData?, block: Bool) {
        let accountPeerId = context.peerId
        let settings = AlkuGramSettingsStore.shared.current
        let members: Signal<[Member], NoError>
        if peer is TelegramGroup {
            members = groupMembers(context: context, cachedData: cachedData as? CachedGroupData)
        } else if peer is TelegramChannel {
            members = channelMembers(context: context, peerId: peer.id)
        } else {
            return
        }
        let targets: Signal<[PeerId], NoError> = members
        |> mapToSignal { members -> Signal<[PeerId], NoError> in
            var candidates: [Member] = []
            var seen = Set<PeerId>()
            for member in members {
                guard let user = member.peer as? TelegramUser, user.id != accountPeerId, !seen.contains(user.id) else { continue }
                if settings.massBlockSkipAdmins && member.isAdmin { continue }
                if settings.massBlockSkipBots && user.botInfo != nil { continue }
                seen.insert(user.id)
                candidates.append(member)
            }
            let ids = candidates.map { $0.peer.id }
            return combineLatest(
                context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.IsContact.init(id:)))),
                blockedPeerIds(context: context)
            )
            |> map { isContact, blockedIds -> [PeerId] in
                return ids.filter { id in
                    if settings.massBlockSkipContacts && isContact[id] == true { return false }
                    return blockedIds.contains(id) != block
                }
            }
        }
        let window = context.window
        _ = showModalProgress(signal: targets |> take(1), for: window).start(next: { targets in
            if targets.isEmpty {
                showModalText(for: window, text: block ? alkuL("Некого блокировать: все участники уже заблокированы или попадают в исключения.", "Nobody to block: all members are already blocked or excluded.") : alkuL("Некого разблокировать среди участников этого чата.", "Nobody to unblock among this chat’s members."))
                return
            }
            let header = block ? alkuL("Заблокировать \(targets.count) участников?", "Block \(targets.count) members?") : alkuL("Разблокировать \(targets.count) участников?", "Unblock \(targets.count) members?")
            let text = block ? alkuL("Они попадут в ваш личный чёрный список: не смогут писать вам и звонить. Это не бан в группе.", "They’ll be added to your personal block list: they won’t be able to message or call you. This is not a ban in the group.") : alkuL("Участники этого чата будут убраны из вашего чёрного списка.", "This chat’s members will be removed from your block list.")
            verifyAlert(for: window, header: header, information: text, ok: block ? alkuL("Заблокировать", "Block") : alkuL("Разблокировать", "Unblock"), isDestructive: block, successHandler: { _ in
                perform(context: context, targets: targets, block: block)
            })
        })
    }

    /// Runs on its own: leaving the chat doesn't stop it.
    private static func perform(context: any AccountContextProtocol, targets: [PeerId], block: Bool) {
        let window = context.window
        showModalText(for: window, text: block ? alkuL("Блокирую \(targets.count)… Можно закрыть чат.", "Blocking \(targets.count)… You can close the chat.") : alkuL("Разблокирую \(targets.count)…", "Unblocking \(targets.count)…"))
        var signal: Signal<Never, NoError> = .complete()
        for (index, peerId) in targets.enumerated() {
            let step: Signal<Never, NoError> = context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peerId, isBlocked: block)
            |> ignoreValues
            |> `catch` { _ -> Signal<Never, NoError> in
                return .complete()
            }
            signal = signal |> then(index == 0 ? step : (step |> delay(0.35, queue: .mainQueue())))
        }
        _ = (signal |> deliverOnMainQueue).start(completed: {
            showModalText(for: window, text: block ? alkuL("Заблокировано: \(targets.count)", "Blocked: \(targets.count)") : alkuL("Разблокировано: \(targets.count)", "Unblocked: \(targets.count)"))
        })
    }
}

import Postbox
import SwiftSignalKit
import TelegramCore

// AlkuGram: Telegram for macOS 13.5 builds News settings (start tab, For You translation, hidden channels, added-feed
// sources) on a TelegramCore newer than the public Telegram-iOS that AlkuGram's core comes from, which has neither
// these types nor the server methods behind them. AlkuGram for macOS shows no News tab, so these stand in with
// "no settings": the screens compile and behave as if the server had never sent any. Delete this file once the core
// has the real API (the build then reports the duplicate names).

struct EngineFeedSettings: Equatable {
    var excludeArchive: Bool
    var filterIds: [Int32]
    var openAdded: Bool
    var forYouTranslateToLanguage: String?
    var forYouDoNotTranslateLanguages: [String]

    static let `default` = EngineFeedSettings(excludeArchive: false, filterIds: [], openAdded: false, forYouTranslateToLanguage: nil, forYouDoNotTranslateLanguages: [])
}

struct EngineFeedSourcesSettings: Equatable {
    var excludeArchive: Bool
    var filterIds: [Int32]?
}

enum EngineFeedSettingsError: Equatable {
    case generic
    case hiddenChannelsLimit
}

struct EngineFeedHiddenChannelsPage {
    struct Item {
        let peer: EnginePeer
    }
    let items: [Item]
    let nextOffset: String?
    let count: Int32
}

extension TelegramEngine.Feed {
    func settings() -> Signal<EngineFeedSettings?, NoError> {
        return .single(nil)
    }

    func refreshSettings() -> Signal<Never, NoError> {
        return .complete()
    }

    func setSelectedTab(openAdded: Bool) -> Signal<Never, NoError> {
        return .complete()
    }

    func setForYouTranslation(toLanguage: String?, doNotTranslateLanguages: [String]) -> Signal<Never, NoError> {
        return .complete()
    }

    func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError> {
        return .complete()
    }

    func hiddenChannels(query: String?, offset: String, limit: Int32) -> Signal<EngineFeedHiddenChannelsPage?, NoError> {
        return .single(nil)
    }

    func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError> {
        return .fail(.generic)
    }
}

extension AddedFeedContext {
    func updateSources(_ sources: EngineFeedSourcesSettings) {
    }
}

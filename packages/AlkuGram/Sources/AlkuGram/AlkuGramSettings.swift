import Foundation
import SwiftSignalKit
import TelegramCore

public struct AlkuGramSettings: Equatable {
    public var spyMode: Bool
    public var ghostMode: Bool
    public var alwaysOnline: Bool
    public var unreadCountOnAvatars: Bool
    public var showSecondsInTime: Bool
    public var showDeletedMark: Bool
    /// Show the "ID · DC · registration" row in user profiles.
    public var showProfileIdRow: Bool
    public var dimDeletedMessages: Bool
    public var showEditedMark: Bool
    public var showEditHistory: Bool
    public var smartEditHistory: Bool
    public var hideGroupAvatars: Bool
    public var hideStories: Bool
    public var buttonContextMenu: Bool
    public var hideAds: Bool
    public var hideWallet: Bool
    public var tripleTapEnabled: Bool
    public var tripleTapReactions: [String]
    public var mentionInlineBotsLimit: Int
    public var trackBotMessages: Bool
    public var larpOfficialBadge: Bool
    public var larpBotBadgeFileId: Int64
    public var larpBotBadgeOrganization: String
    public var larpPhoneMode: Int
    public var larpPhone: String
    public var repeatSendCount: Int
    public var repeatSendIntervalMs: Int
    public var repeatSendIntervalInMs: Bool
    public var hideExpiredSubscriptions: Bool
    public var giftMarketPrices: Bool
    public var showViewsGain: Bool
    public var showMessageIds: Bool
    public var ignoreCopyProtection: Bool
    public var deleteUnreadAfter: Int
    public var longTextMode: Int
    public var massBlockSkipContacts: Bool
    public var massBlockSkipAdmins: Bool
    public var massBlockSkipBots: Bool
    public var unreadButtonMode: Int
    public var showAlkuGramPresence: Bool
    public var explorer: Int
    public var showNumberOwnerWallet: Bool
    public var transferSpeed: Int
    public var disableBotWidgets: Bool
    public var hideAllChatsFolder: Bool
    public var askSpyStories: Bool
    public var chatAvatarStories: Bool
    public var voiceAsText: Bool
    public var hideNewsAds: Bool
}

private let alkuGramUseEnglish = Atomic<Bool>(value: Locale.preferredLanguages.first?.hasPrefix("en") ?? false)

public func alkuGramSetLanguageCode(_ code: String) {
    let _ = alkuGramUseEnglish.swap(code.lowercased().hasPrefix("en"))
}

public var alkuGramIsEnglish: Bool {
    return alkuGramUseEnglish.with { $0 }
}

public func alkuL(_ ru: String, _ en: String) -> String {
    return alkuGramIsEnglish ? en : ru
}

/// iOS's four-language form (ru, en, zh, ar), for code shared with it; the Mac shows Russian or English.
public func alkuL(_ ru: String, _ en: String, _ zh: String, _ ar: String) -> String {
    return alkuGramIsEnglish ? en : ru
}

public final class AlkuGramSettingsStore {
    public static let shared = AlkuGramSettingsStore()

    private enum Key: String, CaseIterable {
        case spyMode = "alkugram.spyMode"
        case ghostMode = "alkugram.ghostMode"
        case alwaysOnline = "alkugram.alwaysOnline"
        case unreadCountOnAvatars = "alkugram.unreadCountOnAvatars"
        case showSecondsInTime = "alkugram.showSecondsInTime"
        case showDeletedMark = "alkugram.showDeletedMark"
        case showProfileIdRow = "alkugram.showProfileIdRow"
        case dimDeletedMessages = "alkugram.dimDeletedMessages"
        case showEditedMark = "alkugram.showEditedMark"
        case showEditHistory = "alkugram.showEditHistory"
        case smartEditHistory = "alkugram.smartEditHistory"
        case hideGroupAvatars = "alkugram.hideGroupAvatars"
        case hideStories = "alkugram.hideStories"
        case buttonContextMenu = "alkugram.buttonContextMenu"
        case hideAds = "alkugram.hideAds"
        case hideWallet = "alkugram.hideWallet"
        case tripleTapEnabled = "alkugram.tripleTapEnabled"
        case tripleTapReactions = "alkugram.tripleTapReactions"
        case mentionInlineBotsLimit = "alkugram.mentionInlineBotsLimit"
        case trackBotMessages = "alkugram.trackBotMessages"
        case larpOfficialBadge = "alkugram.larpOfficialBadge"
        case larpBotBadgeFileId = "alkugram.larpBotBadgeFileId"
        case larpBotBadgeOrganization = "alkugram.larpBotBadgeOrganization"
        case larpPhoneMode = "alkugram.larpPhoneMode"
        case larpPhone = "alkugram.larpPhone"
        case repeatSendCount = "alkugram.repeatSendCount"
        case repeatSendIntervalMs = "alkugram.repeatSendIntervalMs"
        case repeatSendIntervalInMs = "alkugram.repeatSendIntervalInMs"
        case hideExpiredSubscriptions = "alkugram.hideExpiredSubscriptions"
        case giftMarketPrices = "alkugram.giftMarketPrices"
        case showViewsGain = "alkugram.showViewsGain"
        case showMessageIds = "alkugram.showMessageIds"
        case ignoreCopyProtection = "alkugram.ignoreCopyProtection"
        case deleteUnreadAfter = "alkugram.deleteUnreadAfter"
        case longTextMode = "alkugram.longTextMode"
        case massBlockSkipContacts = "alkugram.massBlockSkipContacts"
        case massBlockSkipAdmins = "alkugram.massBlockSkipAdmins"
        case massBlockSkipBots = "alkugram.massBlockSkipBots"
        case unreadButtonMode = "alkugram.unreadButtonMode"
        case showAlkuGramPresence = "alkugram.showAlkuGramPresence"
        case explorer = "alkugram.explorer"
        case showNumberOwnerWallet = "alkugram.showNumberOwnerWallet"
        case transferSpeed = "alkugram.transferSpeed"
        case disableBotWidgets = "alkugram.disableBotWidgets"
        case hideAllChatsFolder = "alkugram.hideAllChatsFolder"
        case askSpyStories = "alkugram.askSpyStories"
        case chatAvatarStories = "alkugram.chatAvatarStories"
        case voiceAsText = "alkugram.voiceAsText"
        case hideNewsAds = "alkugram.hideNewsAds"
    }

    private let defaults = UserDefaults.standard
    private let cached: Atomic<AlkuGramSettings>
    private let valuePromise: ValuePromise<AlkuGramSettings>

    private init() {
        self.defaults.register(defaults: [
            Key.unreadCountOnAvatars.rawValue: true,
            Key.showSecondsInTime.rawValue: true,
            Key.showDeletedMark.rawValue: true,
            Key.showProfileIdRow.rawValue: true,
            Key.dimDeletedMessages.rawValue: true,
            Key.showEditedMark.rawValue: true,
            Key.showEditHistory.rawValue: true,
            Key.buttonContextMenu.rawValue: true,
            Key.hideAds.rawValue: true,
            Key.hideWallet.rawValue: true,
            Key.tripleTapEnabled.rawValue: true,
            Key.tripleTapReactions.rawValue: ["b:👍", "b:❤", "b:🔥"],
            Key.mentionInlineBotsLimit.rawValue: 3,
            Key.repeatSendCount.rawValue: 5,
            Key.repeatSendIntervalMs.rawValue: 1000,
            Key.hideExpiredSubscriptions.rawValue: true,
            Key.showViewsGain.rawValue: true,
            Key.ignoreCopyProtection.rawValue: true,
            Key.massBlockSkipContacts.rawValue: true,
            Key.massBlockSkipAdmins.rawValue: true,
            Key.massBlockSkipBots.rawValue: true,
            Key.showAlkuGramPresence.rawValue: true,
            Key.transferSpeed.rawValue: 1,
            Key.disableBotWidgets.rawValue: false,
            Key.hideAllChatsFolder.rawValue: false,
            Key.askSpyStories.rawValue: true,
            Key.chatAvatarStories.rawValue: true,
            Key.voiceAsText.rawValue: false,
            Key.hideNewsAds.rawValue: true
        ])
        let initial = AlkuGramSettingsStore.read(self.defaults)
        alkuGramIgnoreCopyProtection = initial.ignoreCopyProtection
        self.cached = Atomic(value: initial)
        self.valuePromise = ValuePromise(initial, ignoreRepeated: true)
    }

    private static func read(_ defaults: UserDefaults) -> AlkuGramSettings {
        func bool(_ key: Key) -> Bool {
            return defaults.bool(forKey: key.rawValue)
        }
        func int(_ key: Key) -> Int {
            return defaults.integer(forKey: key.rawValue)
        }
        return AlkuGramSettings(
            spyMode: bool(.spyMode),
            ghostMode: bool(.ghostMode),
            alwaysOnline: bool(.alwaysOnline),
            unreadCountOnAvatars: bool(.unreadCountOnAvatars),
            showSecondsInTime: bool(.showSecondsInTime),
            showDeletedMark: bool(.showDeletedMark),
            showProfileIdRow: bool(.showProfileIdRow),
            dimDeletedMessages: bool(.dimDeletedMessages),
            showEditedMark: bool(.showEditedMark),
            showEditHistory: bool(.showEditHistory),
            smartEditHistory: bool(.smartEditHistory),
            hideGroupAvatars: bool(.hideGroupAvatars),
            hideStories: bool(.hideStories),
            buttonContextMenu: bool(.buttonContextMenu),
            hideAds: bool(.hideAds),
            hideWallet: bool(.hideWallet),
            tripleTapEnabled: bool(.tripleTapEnabled),
            tripleTapReactions: defaults.stringArray(forKey: Key.tripleTapReactions.rawValue) ?? [],
            mentionInlineBotsLimit: int(.mentionInlineBotsLimit),
            trackBotMessages: bool(.trackBotMessages),
            larpOfficialBadge: bool(.larpOfficialBadge),
            larpBotBadgeFileId: (defaults.object(forKey: Key.larpBotBadgeFileId.rawValue) as? NSNumber)?.int64Value ?? 0,
            larpBotBadgeOrganization: defaults.string(forKey: Key.larpBotBadgeOrganization.rawValue) ?? "",
            larpPhoneMode: int(.larpPhoneMode),
            larpPhone: defaults.string(forKey: Key.larpPhone.rawValue) ?? "",
            repeatSendCount: int(.repeatSendCount),
            repeatSendIntervalMs: int(.repeatSendIntervalMs),
            repeatSendIntervalInMs: bool(.repeatSendIntervalInMs),
            hideExpiredSubscriptions: bool(.hideExpiredSubscriptions),
            giftMarketPrices: bool(.giftMarketPrices),
            showViewsGain: bool(.showViewsGain),
            showMessageIds: bool(.showMessageIds),
            ignoreCopyProtection: bool(.ignoreCopyProtection),
            deleteUnreadAfter: int(.deleteUnreadAfter),
            longTextMode: int(.longTextMode),
            massBlockSkipContacts: bool(.massBlockSkipContacts),
            massBlockSkipAdmins: bool(.massBlockSkipAdmins),
            massBlockSkipBots: bool(.massBlockSkipBots),
            unreadButtonMode: int(.unreadButtonMode),
            showAlkuGramPresence: bool(.showAlkuGramPresence),
            explorer: int(.explorer),
            showNumberOwnerWallet: bool(.showNumberOwnerWallet),
            transferSpeed: int(.transferSpeed),
            disableBotWidgets: bool(.disableBotWidgets),
            hideAllChatsFolder: bool(.hideAllChatsFolder),
            askSpyStories: bool(.askSpyStories),
            chatAvatarStories: bool(.chatAvatarStories),
            voiceAsText: bool(.voiceAsText),
            hideNewsAds: bool(.hideNewsAds)
        )
    }

    public var current: AlkuGramSettings {
        return self.cached.with { $0 }
    }

    public var settings: Signal<AlkuGramSettings, NoError> {
        return self.valuePromise.get()
    }

    public func update(_ f: (AlkuGramSettings) -> AlkuGramSettings) {
        let updated = f(self.current)
        let _ = self.cached.swap(updated)
        let d = self.defaults
        d.set(updated.spyMode, forKey: Key.spyMode.rawValue)
        d.set(updated.ghostMode, forKey: Key.ghostMode.rawValue)
        d.set(updated.alwaysOnline, forKey: Key.alwaysOnline.rawValue)
        d.set(updated.unreadCountOnAvatars, forKey: Key.unreadCountOnAvatars.rawValue)
        d.set(updated.showSecondsInTime, forKey: Key.showSecondsInTime.rawValue)
        d.set(updated.showDeletedMark, forKey: Key.showDeletedMark.rawValue)
        d.set(updated.showProfileIdRow, forKey: Key.showProfileIdRow.rawValue)
        d.set(updated.dimDeletedMessages, forKey: Key.dimDeletedMessages.rawValue)
        d.set(updated.showEditedMark, forKey: Key.showEditedMark.rawValue)
        d.set(updated.showEditHistory, forKey: Key.showEditHistory.rawValue)
        d.set(updated.smartEditHistory, forKey: Key.smartEditHistory.rawValue)
        d.set(updated.hideGroupAvatars, forKey: Key.hideGroupAvatars.rawValue)
        d.set(updated.hideStories, forKey: Key.hideStories.rawValue)
        d.set(updated.buttonContextMenu, forKey: Key.buttonContextMenu.rawValue)
        d.set(updated.hideAds, forKey: Key.hideAds.rawValue)
        d.set(updated.hideWallet, forKey: Key.hideWallet.rawValue)
        d.set(updated.tripleTapEnabled, forKey: Key.tripleTapEnabled.rawValue)
        d.set(updated.tripleTapReactions, forKey: Key.tripleTapReactions.rawValue)
        d.set(updated.mentionInlineBotsLimit, forKey: Key.mentionInlineBotsLimit.rawValue)
        d.set(updated.trackBotMessages, forKey: Key.trackBotMessages.rawValue)
        d.set(updated.larpOfficialBadge, forKey: Key.larpOfficialBadge.rawValue)
        d.set(NSNumber(value: updated.larpBotBadgeFileId), forKey: Key.larpBotBadgeFileId.rawValue)
        d.set(updated.larpBotBadgeOrganization, forKey: Key.larpBotBadgeOrganization.rawValue)
        d.set(updated.larpPhoneMode, forKey: Key.larpPhoneMode.rawValue)
        d.set(updated.larpPhone, forKey: Key.larpPhone.rawValue)
        d.set(updated.repeatSendCount, forKey: Key.repeatSendCount.rawValue)
        d.set(updated.repeatSendIntervalMs, forKey: Key.repeatSendIntervalMs.rawValue)
        d.set(updated.repeatSendIntervalInMs, forKey: Key.repeatSendIntervalInMs.rawValue)
        d.set(updated.hideExpiredSubscriptions, forKey: Key.hideExpiredSubscriptions.rawValue)
        d.set(updated.giftMarketPrices, forKey: Key.giftMarketPrices.rawValue)
        d.set(updated.showViewsGain, forKey: Key.showViewsGain.rawValue)
        d.set(updated.showMessageIds, forKey: Key.showMessageIds.rawValue)
        d.set(updated.ignoreCopyProtection, forKey: Key.ignoreCopyProtection.rawValue)
        d.set(updated.deleteUnreadAfter, forKey: Key.deleteUnreadAfter.rawValue)
        d.set(updated.longTextMode, forKey: Key.longTextMode.rawValue)
        d.set(updated.massBlockSkipContacts, forKey: Key.massBlockSkipContacts.rawValue)
        d.set(updated.massBlockSkipAdmins, forKey: Key.massBlockSkipAdmins.rawValue)
        d.set(updated.massBlockSkipBots, forKey: Key.massBlockSkipBots.rawValue)
        d.set(updated.unreadButtonMode, forKey: Key.unreadButtonMode.rawValue)
        d.set(updated.showAlkuGramPresence, forKey: Key.showAlkuGramPresence.rawValue)
        d.set(updated.explorer, forKey: Key.explorer.rawValue)
        d.set(updated.showNumberOwnerWallet, forKey: Key.showNumberOwnerWallet.rawValue)
        d.set(updated.transferSpeed, forKey: Key.transferSpeed.rawValue)
        d.set(updated.disableBotWidgets, forKey: Key.disableBotWidgets.rawValue)
        d.set(updated.hideAllChatsFolder, forKey: Key.hideAllChatsFolder.rawValue)
        d.set(updated.askSpyStories, forKey: Key.askSpyStories.rawValue)
        d.set(updated.chatAvatarStories, forKey: Key.chatAvatarStories.rawValue)
        d.set(updated.voiceAsText, forKey: Key.voiceAsText.rawValue)
        d.set(updated.hideNewsAds, forKey: Key.hideNewsAds.rawValue)
        alkuGramIgnoreCopyProtection = updated.ignoreCopyProtection
        self.valuePromise.set(updated)
    }
}

public func alkuGramEncodeReaction(_ reaction: MessageReaction.Reaction) -> String {
    switch reaction {
    case let .builtin(value):
        return "b:" + value
    case let .custom(fileId):
        return "c:\(fileId)"
    case .stars:
        return "s"
    }
}

public func alkuGramDecodeReaction(_ string: String) -> MessageReaction.Reaction? {
    if string == "s" {
        return .stars
    } else if string.hasPrefix("b:") {
        return .builtin(String(string.dropFirst(2)))
    } else if string.hasPrefix("c:"), let fileId = Int64(string.dropFirst(2)) {
        return .custom(fileId)
    }
    return nil
}

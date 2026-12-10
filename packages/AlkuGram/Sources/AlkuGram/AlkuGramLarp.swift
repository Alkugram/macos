import Foundation
import TelegramCore

/// AlkuGram "LARP": purely visual changes to your own profile on this device — the official badge, a bot-verification
/// badge and the phone number. Nothing is sent to the server; everyone else keeps seeing the real profile. Same
/// settings as iOS (`alkugram.larp*`).
public func alkuGramLarpUser(_ user: TelegramUser, accountPeerId: EnginePeer.Id) -> TelegramUser {
    guard user.id == accountPeerId else {
        return user
    }
    let settings = AlkuGramSettingsStore.shared.current
    if !settings.larpOfficialBadge && settings.larpBotBadgeFileId == 0 && settings.larpPhoneMode == 0 {
        return user
    }
    var flags = user.flags
    if settings.larpOfficialBadge {
        flags.insert(.isVerified)
    }
    var phone = user.phone
    switch settings.larpPhoneMode {
    case 1:
        phone = nil
    case 2:
        let digits = settings.larpPhone.filter { $0.isNumber }
        phone = digits.isEmpty ? nil : digits
    default:
        break
    }
    let verificationIconFileId = settings.larpBotBadgeFileId != 0 ? settings.larpBotBadgeFileId : user.verificationIconFileId
    return TelegramUser(
        id: user.id,
        accessHash: user.accessHash,
        firstName: user.firstName,
        lastName: user.lastName,
        username: user.username,
        phone: phone,
        photo: user.photo,
        botInfo: user.botInfo,
        restrictionInfo: user.restrictionInfo,
        flags: flags,
        emojiStatus: user.emojiStatus,
        usernames: user.usernames,
        storiesHidden: user.storiesHidden,
        nameColor: user.nameColor,
        backgroundEmojiId: user.backgroundEmojiId,
        profileColor: user.profileColor,
        profileBackgroundEmojiId: user.profileBackgroundEmojiId,
        subscriberCount: user.subscriberCount,
        verificationIconFileId: verificationIconFileId,
        linkedCommunityId: user.linkedCommunityId
    )
}

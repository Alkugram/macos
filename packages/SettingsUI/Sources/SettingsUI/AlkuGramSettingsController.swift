import Cocoa
import SwiftSignalKit
import TelegramCore
import TelegramContext
import LoomCore
import LoomUI
import InputDataUI
import TGUIKit
import LoomTelegram
import AlkuGram
import AlertsUI

private struct ToggleRow {
    let id: String
    let title: String
    let info: String?
    let keyPath: WritableKeyPath<AlkuGramSettings, Bool>
}

private struct ChoiceRow {
    let id: String
    let title: String
    let keyPath: WritableKeyPath<AlkuGramSettings, Int>
    let options: [(Int, String)]
}

private enum Row {
    case toggle(ToggleRow)
    case choice(ChoiceRow)
}

/// One category of AlkuGram's settings, laid out like the iOS app's (`AlkuGramSettingsPage` there). Only what
/// already works on macOS is listed; a category with nothing ported yet is left out rather than shown empty.
private struct Page {
    let id: String
    let title: String
    let summary: String
    let footer: String?
    let rows: [Row]
}

private let transferSpeeds: [(Int, String)] = [
    (0, alkuL("Обычная", "Normal")),
    (1, alkuL("Быстрая", "Fast")),
    (2, alkuL("Максимальная", "Maximum")),
]

private let tripleClickPresets: [[String]] = [
    ["b:👍", "b:❤", "b:🔥"], ["b:❤"], ["b:👍"], ["b:🔥"], ["b:😁"], ["b:🤡"], ["b:💩"], ["b:🐳"],
]

private var tripleClickOptions: [(Int, String)] {
    return tripleClickPresets.enumerated().map { ($0.offset, $0.element.map { String($0.dropFirst(2)) }.joined(separator: " ")) }
}

private let deleteUnreadOptions: [(Int, String)] = [
    (0, alkuL("Выкл.", "Off")), (60, alkuL("1 мин", "1 min")), (300, alkuL("5 мин", "5 min")), (900, alkuL("15 мин", "15 min")),
    (3600, alkuL("1 ч", "1 h")), (21600, alkuL("6 ч", "6 h")), (86400, alkuL("24 ч", "24 h")),
]

private let inlineBotsOptions: [(Int, String)] = [(0, alkuL("Не показывать", "Don’t Show")), (1, "1"), (3, "3"), (5, "5"), (10, "10")]

extension AlkuGramSettings {
    /// The triple-click reaction preset as an index into `tripleClickPresets` (the first when the stored list is not one).
    fileprivate var tripleClickPreset: Int {
        get { tripleClickPresets.firstIndex(of: self.tripleTapReactions) ?? 0 }
        set { self.tripleTapReactions = tripleClickPresets.indices.contains(newValue) ? tripleClickPresets[newValue] : tripleClickPresets[0] }
    }
}

private let chatLockIntervals: [(Int, String)] = [
    (-1, alkuL("Когда AlkuGram уходит в фон", "When AlkuGram Goes to the Background")), (0, alkuL("Каждый раз", "Every Time")),
    (60, alkuL("Через 1 минуту", "After 1 Minute")), (300, alkuL("Через 5 минут", "After 5 Minutes")), (3600, alkuL("Через 1 час", "After 1 Hour")),
]

private let unreadButtonModes: [(Int, String)] = [
    (0, alkuL("Везде", "Everywhere")), (1, alkuL("Только в личных", "Private Chats Only")),
    (2, alkuL("Только в группах и каналах", "Groups and Channels Only")), (3, alkuL("Выключена", "Off")),
]

private let larpPhoneModes: [(Int, String)] = [
    (0, alkuL("Настоящий", "Real")), (1, alkuL("Скрыть", "Hidden")), (2, alkuL("Свой номер…", "Custom…")),
]

private let longTextModes: [(Int, String)] = [
    (0, alkuL("Спрашивать", "Ask")),
    (1, alkuL("Файлом .txt", "As .txt File")),
    (2, alkuL("Разбивать на сообщения", "Split into Messages")),
]

private let repeatIntervals: [(Int, String)] = [
    (0, alkuL("Без паузы", "No Pause")),
    (500, alkuL("0,5 секунды", "0.5 Seconds")),
    (1000, alkuL("1 секунда", "1 Second")),
    (2000, alkuL("2 секунды", "2 Seconds")),
    (5000, alkuL("5 секунд", "5 Seconds")),
]

private let explorers: [(Int, String)] = [
    (0, "Tonviewer"),
    (1, "Tonscan"),
    (2, "gram.org"),
]

private func pages() -> [Page] {
    return [
        Page(id: "privacy", title: alkuL("Конфиденциальность", "Privacy"), summary: alkuL("Spy-режим, невидимка, всегда в сети", "Spy Mode, Ghost Mode, Always Online"), footer: alkuL("Настройки хранятся только на этом устройстве. Отправка своего сообщения в чат по-прежнему отмечает его прочитанным на сервере.", "Settings are stored only on this device. Sending your own message to a chat still marks it as read on the server."), rows: [
            .toggle(ToggleRow(id: "spy", title: alkuL("Spy-режим", "Spy Mode"), info: alkuL("Открывать чаты, не отмечая сообщения прочитанными", "Open chats without marking messages as read"), keyPath: \.spyMode)),
            .toggle(ToggleRow(id: "ghost", title: alkuL("Режим невидимки", "Ghost Mode"), info: alkuL("Не показывать «в сети» — видно «был(а) … назад»", "Don’t show “online” — others see “last seen … ago”"), keyPath: \.ghostMode)),
            .toggle(ToggleRow(id: "online", title: alkuL("Всегда в сети", "Always Online"), info: alkuL("Оставаться «в сети», пока приложение работает, в том числе в фоне", "Stay “online” while the app is running, including in background"), keyPath: \.alwaysOnline)),
            .toggle(ToggleRow(id: "askSpyStories", title: alkuL("Спрашивать перед историями", "Ask Before Stories"), info: alkuL("Перед чужими историями предлагать включить Spy-режим", "Offer Spy Mode before someone else’s stories"), keyPath: \.askSpyStories)),
            .choice(ChoiceRow(id: "chatLock", title: alkuL("Защищённые чаты: снова спрашивать", "Locked Chats: Ask Again"), keyPath: \.chatLockInterval, options: chatLockIntervals)),
            .toggle(ToggleRow(id: "presence", title: alkuL("Показывать, что я в AlkuGram", "Show That I Use AlkuGram"), info: alkuL("Другие пользователи AlkuGram увидят пометку в вашем профиле. В реестр уходит только хэш ID", "Other AlkuGram users see a mark in your profile. Only a hash of your ID goes to the registry"), keyPath: \.presenceEnabled)),
        ]),
        Page(id: "editsAndDeletes", title: alkuL("Удалённые и изменённые", "Deleted and Edited"), summary: alkuL("Удалённые сообщения и история правок", "Deleted messages and edit history"), footer: alkuL("Удалённые и прежние версии сообщений сохраняются только на этом устройстве, пока AlkuGram их видел.", "Deleted messages and earlier versions are kept only on this device, for what AlkuGram has seen."), rows: [
            .toggle(ToggleRow(id: "deletedMark", title: alkuL("Значок 🗑 у удалённых", "🗑 Mark on Deleted"), info: alkuL("Отмечать сообщения, которые собеседник удалил", "Mark messages the other person deleted"), keyPath: \.showDeletedMark)),
            .toggle(ToggleRow(id: "profileIdRow", title: alkuL("ID в профиле", "ID in Profiles"), info: alkuL("Строка «ID · DC · регистрация» в профилях пользователей", "The \u{201C}ID · DC · registration\u{201D} row in user profiles"), keyPath: \.showProfileIdRow)),
            .toggle(ToggleRow(id: "dimDeleted", title: alkuL("Полупрозрачные удалённые", "Dim Deleted Messages"), info: alkuL("Рисовать удалённые сообщения приглушённо", "Draw deleted messages dimmed"), keyPath: \.dimDeletedMessages)),
            .toggle(ToggleRow(id: "editedMark", title: alkuL("Значок ✏️ у изменённых", "✏️ Mark on Edited"), info: alkuL("Отмечать изменённые сообщения значком", "Mark edited messages with an icon"), keyPath: \.showEditedMark)),
            .toggle(ToggleRow(id: "editHistory", title: alkuL("История правок", "Edit History"), info: alkuL("Показывать прежние версии текста зачёркнутыми", "Show previous versions of the text crossed out"), keyPath: \.showEditHistory)),
            .toggle(ToggleRow(id: "smartEdit", title: alkuL("Смарт-редактирование", "Smart Edit History"), info: alkuL("Только последняя правка: удалённые слова зачёркнуты прямо в тексте, новые выделены цветом", "Latest edit only: removed words are crossed out right in the text, new ones are highlighted"), keyPath: \.smartEditHistory)),
            .toggle(ToggleRow(id: "bots", title: alkuL("Правки и удаления у ботов", "Bot Edits and Deletions"), info: alkuL("Сохранять историю правок и удалённые сообщения ботов", "Keep edit history and deleted messages of bots"), keyPath: \.trackBotMessages)),
        ]),
        Page(id: "chats", title: alkuL("Чаты", "Chats"), summary: alkuL("Реклама, защищённые чаты, длинный текст, повторная отправка", "Ads, protected chats, long text, repeat sending"), footer: alkuL("«Отправить несколько раз» — в меню кнопки отправки (правый клик). «Удалять непрочитанные» удаляет у всех ваши сообщения в личке, если собеседник не прочитал их за выбранное время; работает, пока AlkuGram открыт.", "“Send Several Times” is in the send button’s menu (right-click). “Delete Unread” deletes your private messages for everyone if they stay unread for the chosen time; it works while AlkuGram is open."), rows: [
            .choice(ChoiceRow(id: "longText", title: alkuL("Текст длиннее 4096", "Text over 4096"), keyPath: \.longTextMode, options: longTextModes)),
            .choice(ChoiceRow(id: "repeatInterval", title: alkuL("Пауза при повторной отправке", "Pause When Sending Several Times"), keyPath: \.repeatSendIntervalMs, options: repeatIntervals)),
            .toggle(ToggleRow(id: "tripleClick", title: alkuL("Реакции тройным кликом", "Triple-Click Reactions"), info: alkuL("Тройной клик по сообщению ставит выбранные реакции", "A triple click on a message sets the chosen reactions"), keyPath: \.tripleTapEnabled)),
            .choice(ChoiceRow(id: "tripleClickReactions", title: alkuL("Реакции тройного клика", "Triple-Click Reactions Set"), keyPath: \.tripleClickPreset, options: tripleClickOptions)),
            .toggle(ToggleRow(id: "buttonMenu", title: alkuL("Меню у кнопок ботов", "Bot Button Menu"), info: alkuL("Правый клик по кнопке бота: скопировать текст, ссылку или данные", "Right-click a bot button to copy its text, link or data"), keyPath: \.buttonContextMenu)),
            .toggle(ToggleRow(id: "botWidgets", title: alkuL("Отключить виджеты ботов", "Disable Bot Widgets"), info: alkuL("Сообщения-виджеты показываются как неподдерживаемые", "Widget messages show as unsupported"), keyPath: \.disableBotWidgets)),
            .choice(ChoiceRow(id: "deleteUnread", title: alkuL("Удалять непрочитанные", "Delete Unread"), keyPath: \.deleteUnreadAfter, options: deleteUnreadOptions)),
            .choice(ChoiceRow(id: "inlineBots", title: alkuL("Инлайн-боты при вводе @", "Inline Bots When Typing @"), keyPath: \.mentionInlineBotsLimit, options: inlineBotsOptions)),
            .choice(ChoiceRow(id: "unreadButton", title: alkuL("Кнопка «к непрочитанному»", "“Back to Unread” Button"), keyPath: \.unreadButtonMode, options: unreadButtonModes)),
            .toggle(ToggleRow(id: "massSkipContacts", title: alkuL("«Заблокировать всех»: не трогать контакты", "“Block All”: Skip Contacts"), info: alkuL("Люди из ваших контактов остаются незаблокированными. Сам пункт — в меню «…» группы или канала", "Your contacts stay unblocked. The item is in a group’s or channel’s “…” menu"), keyPath: \.massBlockSkipContacts)),
            .toggle(ToggleRow(id: "massSkipAdmins", title: alkuL("«Заблокировать всех»: не трогать админов", "“Block All”: Skip Admins"), info: alkuL("Владелец и администраторы чата остаются незаблокированными", "The chat’s owner and admins stay unblocked"), keyPath: \.massBlockSkipAdmins)),
            .toggle(ToggleRow(id: "massSkipBots", title: alkuL("«Заблокировать всех»: не трогать ботов", "“Block All”: Skip Bots"), info: alkuL("Боты в чате остаются незаблокированными", "Bots in the chat stay unblocked"), keyPath: \.massBlockSkipBots)),
            .toggle(ToggleRow(id: "ads", title: alkuL("Отключить рекламу", "Disable Ads"), info: alkuL("Спонсорские сообщения в каналах — даже без Premium", "Sponsored messages in channels — even without Premium"), keyPath: \.hideAds)),
            .toggle(ToggleRow(id: "protected", title: alkuL("Сохранение в защищённых чатах", "Save in Protected Chats"), info: alkuL("Скачивание файлов, копирование текста и скриншоты там, где это запрещено. Секретные чаты остаются защищёнными", "Download files, copy text and take screenshots where that is restricted. Secret chats stay protected"), keyPath: \.ignoreCopyProtection)),
        ]),
        Page(id: "wallet", title: alkuL("Кошелёк", "Wallet"), summary: alkuL("Обозреватель TON, Wallet, цены подарков, владелец +888", "TON explorer, Wallet, gift prices, +888 owner"), footer: alkuL("Ссылки на адреса и транзакции gram.org открываются в выбранном обозревателе.", "gram.org address and transaction links open in the chosen explorer."), rows: [
            .choice(ChoiceRow(id: "explorer", title: alkuL("Обозреватель TON", "TON Explorer"), keyPath: \.explorer, options: explorers)),
            .toggle(ToggleRow(id: "hideWallet", title: alkuL("Скрыть Wallet", "Hide Wallet"), info: alkuL("Убрать мини-приложение @wallet из настроек. Встроенный кошелёк остаётся", "Remove the @wallet mini app from Settings. The built-in wallet stays"), keyPath: \.hideWallet)),
            .toggle(ToggleRow(id: "giftMarket", title: alkuL("Цены с маркетов", "Marketplace Prices"), info: alkuL("В окне подарка — флоры модели и фона, цвет фона, оценка, лоты и сделки за неделю. AlkuGram сам открывает мини-приложения Portals и MRKT и читает ответы", "In a gift's sheet — model and backdrop floors, the backdrop colour, an estimate, listings and the week's sales. AlkuGram opens the Portals and MRKT mini apps itself and reads their replies"), keyPath: \.giftMarketPrices)),
            .toggle(ToggleRow(id: "numberOwner", title: alkuL("Владелец номера +888", "+888 Number Owner"), info: alkuL("В профиле с анонимным номером — кошелёк, где лежит номер: свой, ферма, аренда или продажа", "In a profile with an anonymous number: the wallet holding it — own, farm, rental or sale"), keyPath: \.showNumberOwnerWallet)),
        ]),
        Page(id: "hidden", title: alkuL("Скрытые сообщения", "Hidden Messages"), summary: alkuL("Настоящий текст под обычной обложкой", "The real text under an ordinary cover"), footer: alkuL("Включается в чате: меню «…» ▸ «Правила чата» ▸ «Скрытые сообщения». Текст шифруется для устройств собеседника и ваших, остальные видят обложку вроде «ок». Ключ этого Mac публикуется в каталоге AlkuGram при запуске.", "Turn it on in a chat: the … menu ▸ Chat Rules ▸ Hidden Messages. The text is sealed for the other side's devices and yours; everyone else sees a cover such as “ok”. This Mac's key goes to the AlkuGram key directory at launch."), rows: [
            .toggle(ToggleRow(id: "hiddenRevealOnHold", title: alkuL("Размывать скрытый текст", "Blur Hidden Text"), info: alkuL("Скрытый текст показывается под спойлером, пока на него не нажмёте", "Hidden text stays under a spoiler until you click it"), keyPath: \.hiddenRevealOnHold)),
            .choice(ChoiceRow(id: "hiddenCovers", title: alkuL("Слова обложки", "Cover Words"), keyPath: \.mcpZero, options: AlkuGramHidden.CoverMood.allCases.enumerated().map { ($0.offset, $0.element.title) } + [(100, alkuL("Сбросить все", "Reset All"))])),
        ]),
        Page(id: "mcp", title: alkuL("MCP для ИИ", "MCP for AI"), summary: alkuL("Claude и другие ИИ управляют Telegram", "Claude and other AI tools use Telegram"), footer: alkuL("Открывает ИИ-клиентам (Claude Code и другим MCP) действия Telegram: чаты, сообщения, профили, подарки, поиск — около 340 инструментов встроенного ИИ-ассистента. Действуют его права (Настройки ▸ ИИ-ассистент); отправка и удаление спрашивают подтверждение. Каждому новому клиенту AlkuGram задаст вопрос. Подключение: скопируйте команду и выполните её в Терминале. Нужен установленный Dictator.app (каталог инструментов).", "Gives AI clients (Claude Code and other MCP clients) Telegram's actions: chats, messages, profiles, gifts, search — about 340 tools of the built-in AI assistant. Its permissions apply (Settings ▸ AI Assistant); sending and deleting ask for confirmation. AlkuGram asks about each new client. To connect, copy the command and run it in Terminal. Needs Dictator.app installed (the tool catalog)."), rows: [
            .toggle(ToggleRow(id: "mcpServer", title: alkuL("MCP-сервер", "MCP Server"), info: alkuL("Слушать подключения ИИ-клиентов, пока AlkuGram открыт", "Listen for AI clients while AlkuGram is open"), keyPath: \.mcpServer)),
            .toggle(ToggleRow(id: "mcpMiniApps", title: alkuL("Полный доступ к мини-приложениям", "Full Access to Mini Apps"), info: alkuL("ИИ читает, нажимает, вводит текст и запускает скрипты в открытых мини-приложениях без вопросов. Оплата, переводы и подтверждения всё равно спрашивают.", "AI reads, clicks, types and runs scripts in open mini apps without asking. Payments, transfers and confirmations still ask."), keyPath: \.mcpMiniApps)),
            .toggle(ToggleRow(id: "mcpReading", title: alkuL("Полный доступ к чтению", "Full Access to Reading"), info: alkuL("ИИ читает чаты, профили, подарки и Избранное без вопросов, до 500 сообщений за раз. Отправка и удаление по-прежнему спрашивают; заблокированные для ИИ чаты закрыты.", "AI reads chats, profiles, gifts and Saved Messages without asking, up to 500 messages at a time. Sending and deleting still ask; chats blocked for AI stay closed."), keyPath: \.mcpReading)),
            .choice(ChoiceRow(id: "mcpCommand", title: alkuL("Команда для Claude Code", "Command for Claude Code"), keyPath: \.mcpZero, options: [(0, alkuL("Скопировать", "Copy")), (1, alkuL("Скопировать", "Copy"))])),
            .choice(ChoiceRow(id: "mcpClients", title: alkuL("Разрешённые клиенты", "Allowed Clients"), keyPath: \.mcpZero, options: [(0, alkuL("Показать", "Show")), (1, alkuL("Сбросить все", "Revoke All"))])),
        ]),
        Page(id: "larp", title: alkuL("LARP", "LARP"), summary: alkuL("Галочка и номер в своём профиле", "Badge and number in your own profile"), footer: alkuL("Меняется только то, что видите вы на этом устройстве: в шапке настроек и в своём профиле. На сервер ничего не отправляется, остальные видят настоящий профиль. Шапка настроек обновится при следующем открытии.", "Only what you see on this device changes: the Settings header and your own profile. Nothing is sent to the server; everyone else sees the real profile. The Settings header updates the next time it opens."), rows: [
            .toggle(ToggleRow(id: "larpOfficial", title: alkuL("Галочка верификации", "Verified Badge"), info: alkuL("Синяя галочка у своего имени", "A blue check next to your name"), keyPath: \.larpOfficialBadge)),
            .choice(ChoiceRow(id: "larpBadge", title: alkuL("Значок верификации от бота", "Bot Verification Badge"), keyPath: \.larpBadgeChoice, options: [(0, alkuL("Нет", "None")), (1, alkuL("Выбрать эмодзи…", "Choose Emoji…"))])),
            .choice(ChoiceRow(id: "larpPhone", title: alkuL("Номер телефона", "Phone Number"), keyPath: \.larpPhoneMode, options: larpPhoneModes)),
        ]),
        Page(id: "plugins", title: alkuL("Плагины", "Plugins"), summary: alkuL("JavaScript- и Python-плагины AlkuGram", "AlkuGram JavaScript and Python plugins"), footer: alkuL("Плагины .js и .plugin (Python), как на iPhone: команды при отправке, входящие, пункты меню сообщения, fetch, настройки. Python-плагины на Mac пока не умеют send_request и визуальные эффекты; экраны Loom и плеер работают только на iPhone и Android. Файлы лежат в ~/Library/Application Support/AlkuGram/plugins.", ".js and .plugin (Python) plugins, as on iPhone: send commands, incoming messages, message menu items, fetch, settings. On Mac, Python plugins can't use send_request or visual effects yet; Loom screens and the player run only on iPhone and Android. Files live in ~/Library/Application Support/AlkuGram/plugins."), rows: []),
        Page(id: "media", title: alkuL("Медиа и звук", "Media and Sound"), summary: alkuL("Скорость загрузки, голосовые как текст", "Transfer speed, voice as text"), footer: alkuL("Если сервер Telegram начнёт ограничивать загрузку, скорость автоматически снизится на ступень.", "If Telegram’s server starts limiting transfers, the speed drops one step automatically."), rows: [
            .choice(ChoiceRow(id: "speed", title: alkuL("Скорость загрузки", "Transfer Speed"), keyPath: \.transferSpeed, options: transferSpeeds)),
            .toggle(ToggleRow(id: "voiceAsText", title: alkuL("Голосовые как текст", "Voice Messages as Text"), info: alkuL("Входящее голосовое сразу показывает расшифровку. Новая расшифровка — с Premium или когда включена расшифровка на устройстве", "An incoming voice message shows its transcript right away. New transcripts need Premium or on-device transcription"), keyPath: \.voiceAsText)),
        ]),
        Page(id: "appearance", title: alkuL("Оформление", "Appearance"), summary: alkuL("Секунды, ID сообщений, истории, аватарки", "Seconds, message IDs, stories, avatars"), footer: nil, rows: [
            .toggle(ToggleRow(id: "seconds", title: alkuL("Секунды во времени", "Seconds in Time"), info: alkuL("Время сообщений с точностью до секунды", "Message time down to the second"), keyPath: \.showSecondsInTime)),
            .toggle(ToggleRow(id: "ids", title: alkuL("ID сообщений", "Message IDs"), info: alkuL("Номер сообщения рядом со временем, например «#1234 · 21:08»", "Message number next to the time, e.g. “#1234 · 21:08”"), keyPath: \.showMessageIds)),
            .toggle(ToggleRow(id: "viewsGain", title: alkuL("Прирост просмотров", "Views Gained"), info: alkuL("У постов своих каналов — сколько просмотров прибавилось за сутки, например «1,2K (+340)»", "On posts of your channels: views gained over the last day, e.g. “1.2K (+340)”"), keyPath: \.showViewsGain)),
            .toggle(ToggleRow(id: "hideAllChats", title: alkuL("Скрыть папку «Все чаты»", "Hide “All Chats” Folder"), info: alkuL("Если есть свои папки, первой открывается левая из них", "With folders of your own, the leftmost one opens first"), keyPath: \.hideAllChatsFolder)),
            .toggle(ToggleRow(id: "stories", title: alkuL("Скрыть истории", "Hide Stories"), info: alkuL("Убрать истории над списком чатов. Применяется после перезапуска", "Remove stories above the chat list. Applies after a restart"), keyPath: \.hideStories)),
            .toggle(ToggleRow(id: "groupAvatars", title: alkuL("Скрыть аватарки в группах", "Hide Avatars in Groups"), info: alkuL("Без аватарок отправителей рядом с сообщениями. Применяется при открытии чата", "No sender avatars beside messages. Applies when a chat is opened"), keyPath: \.hideGroupAvatars)),
            .toggle(ToggleRow(id: "avatarUnread", title: alkuL("Непрочитанные на аватарках", "Unread Count on Avatars"), info: alkuL("В группах на аватарке автора — сколько непрочитанных в личке с ним", "In groups, the author’s avatar shows how many unread messages you have from them in private"), keyPath: \.unreadCountOnAvatars)),
            .toggle(ToggleRow(id: "expiredSubs", title: alkuL("Скрыть истёкшие подписки", "Hide Expired Subscriptions"), info: alkuL("В списке подписок Stars", "In the Stars subscriptions list"), keyPath: \.hideExpiredSubscriptions)),
        ]),
    ]
}

public enum AlkuGramSettingsLoomLibrary {

    private static func rowRecord(_ row: Row, first: Bool, settings: AlkuGramSettings) -> Value {
        switch row {
        case let .toggle(item):
            return .record(["id": .string(item.id), "kind": .string("toggle"), "title": .string(item.title), "info": .string(item.info ?? ""), "on": .bool(settings[keyPath: item.keyPath]), "value": .string(""), "first": .bool(first)])
        case let .choice(item):
            let current = settings[keyPath: item.keyPath]
            let title = item.options.first(where: { $0.0 == current })?.1 ?? ""
            return .record(["id": .string(item.id), "kind": .string("choice"), "title": .string(item.title), "info": .string(""), "on": .bool(false), "value": .string(title), "first": .bool(first)])
        }
    }

    /// "Smart Edit History" is a sub-option of "Edit History", shown only while that is on (as on iOS).
    private static func visibleRows(_ page: Page, _ settings: AlkuGramSettings) -> [Row] {
        return page.rows.filter { row in
            if case let .toggle(item) = row, item.id == "smartEdit" { return settings.showEditHistory }
            return true
        }
    }

    /// The main screen (page "") lists the categories; a category's id gives its rows.
    private static func record(_ settings: AlkuGramSettings, page id: String) -> Value {
        let all = pages()
        if id == "plugins", let page = all.first(where: { $0.id == id }) {
            return .record([
                "ready": .bool(true),
                "title": .string(page.title),
                "rows": .list(pluginRows()),
                "footer": .string(page.footer ?? ""),
            ])
        }
        if let page = all.first(where: { $0.id == id }) {
            return .record([
                "ready": .bool(true),
                "title": .string(page.title),
                "rows": .list(visibleRows(page, settings).enumerated().map { rowRecord($1, first: $0 == 0, settings: settings) }),
                "footer": .string(page.footer ?? ""),
            ])
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return .record([
            "ready": .bool(true),
            "pages": .list(all.enumerated().map { index, page in
                .record(["id": .string(page.id), "title": .string(page.title), "summary": .string(page.summary), "first": .bool(index == 0)])
            }),
            "version": .string(alkuL("AlkuGram для macOS · версия \(version) · сборка \(build)", "AlkuGram for macOS · version \(version) · build \(build)")),
        ])
    }

    private static func pluginRows() -> [Value] {
        var rows: [Value] = []
        func add(_ id: String, kind: String, title: String, info: String = "", on: Bool = false, value: String = "") {
            rows.append(.record(["id": .string(id), "kind": .string(kind), "title": .string(title), "info": .string(info), "on": .bool(on), "value": .string(value), "first": .bool(rows.isEmpty)]))
        }
        let installed = AlkuGramPluginManager.shared.installedPlugins()
        for plugin in installed {
            var info = plugin.description
            if let error = plugin.lastError {
                info = "⚠️ " + error
            } else if !plugin.author.isEmpty {
                info = info.isEmpty ? plugin.author : "\(info) · \(plugin.author)"
            }
            add("plugin:" + plugin.id, kind: "toggle", title: "\(plugin.name) \(plugin.version)", info: info, on: plugin.isEnabled)
        }
        add("plugins.install", kind: "choice", title: alkuL("Установить из файла…", "Install from File…"))
        add("plugins.examples", kind: "choice", title: alkuL("Примеры", "Examples"))
        if installed.contains(where: { $0.isPython && $0.isEnabled }) {
            add("plugins.settings", kind: "choice", title: alkuL("Настройки Python-плагина", "Python Plugin Settings"))
        }
        if !installed.isEmpty {
            add("plugins.remove", kind: "choice", title: alkuL("Удалить плагин", "Remove Plugin"))
        }
        return rows
    }

    private static func pluginOptions(_ id: String) -> [(Int, String)]? {
        switch id {
        case "plugins.install":
            return [(0, alkuL("Выбрать файл .js или .plugin…", "Choose a .js or .plugin File…"))]
        case "plugins.settings":
            return alkuPythonPluginsWithSettings().enumerated().map { ($0.offset, $0.element.name) }
        case "plugins.examples":
            return alkuGramPluginExamples.enumerated().map { ($0.offset, $0.element.title) }
        case "plugins.remove":
            return AlkuGramPluginManager.shared.installedPlugins().enumerated().map { ($0.offset, $0.element.name) }
        default:
            return nil
        }
    }

    private static func choosePlugin(_ id: String, value: Int, context: any AccountContextProtocol) {
        let manager = AlkuGramPluginManager.shared
        switch id {
        case "plugins.install":
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.allowedFileTypes = ["js", "plugin"]
            guard panel.runModal() == .OK, let url = panel.url, let source = try? String(contentsOf: url, encoding: .utf8) else { return }
            if let info = manager.install(source: source) {
                showModalText(for: context.window, text: alkuL("Плагин «\(info.name)» установлен", "Plugin “\(info.name)” installed"))
            } else {
                showModalText(for: context.window, text: alkuL("В файле нет заголовка // @name", "The file has no // @name header"))
            }
        case "plugins.examples":
            guard alkuGramPluginExamples.indices.contains(value) else { return }
            if let info = manager.install(source: alkuGramPluginExamples[value].source) {
                showModalText(for: context.window, text: alkuL("Плагин «\(info.name)» установлен", "Plugin “\(info.name)” installed"))
            }
        case "plugins.settings":
            let plugins = alkuPythonPluginsWithSettings()
            guard plugins.indices.contains(value) else { return }
            alkuShowPythonPluginSettings(plugins[value], window: context.window)
        case "plugins.remove":
            let installed = manager.installedPlugins()
            guard installed.indices.contains(value) else { return }
            manager.remove(id: installed[value].id)
        default:
            break
        }
    }

    private static func row(_ id: String) -> Row? {
        for page in pages() {
            for row in page.rows {
                switch row {
                case let .toggle(item) where item.id == id: return row
                case let .choice(item) where item.id == id: return row
                default: continue
                }
            }
        }
        return nil
    }

    public static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.alkugram])

        libraries.implementSource("alkugram.settings") { args, _, emit in
            let page = args.first?.text ?? ""
            let plugins: Signal<Void, NoError> = .single(Void()) |> then(AlkuGramPluginManager.shared.pluginsUpdated.signal())
            let disposable = (combineLatest(AlkuGramSettingsStore.shared.settings, plugins) |> deliverOnMainQueue).start(next: { settings, _ in
                emit(record(settings, page: page))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("alkugram.open") { args, call in
            guard let id = args.first?.text, let page = pages().first(where: { $0.id == id }) else { return }
            guard let controller = LoomScreens.controller("alkugram.settings.page", context: context, state: ["page": .string(page.id)]) else { return }
            (controller as? LoomScreenController)?.titleText = page.title
            let navigation = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.navigationController ?? context.bindings.rootNavigation()
            navigation.push(controller)
        }

        libraries.implementAction("alkugram.toggle") { args, _ in
            if let id = args.first?.text, id.hasPrefix("plugin:") {
                let pluginId = String(id.dropFirst("plugin:".count))
                let isEnabled = AlkuGramPluginManager.shared.installedPlugins().first(where: { $0.id == pluginId })?.isEnabled ?? false
                AlkuGramPluginManager.shared.setEnabled(id: pluginId, isEnabled: !isEnabled)
                return
            }
            guard let id = args.first?.text, case let .toggle(item)? = row(id) else { return }
            AlkuGramSettingsStore.shared.update { current in
                var current = current
                current[keyPath: item.keyPath] = !current[keyPath: item.keyPath]
                return current
            }
        }

        libraries.implement("alkugram.options") { args in
            if let id = args.first?.text, let options = pluginOptions(id) {
                return .list(options.map { .record(["title": .string($0.1), "id": .int($0.0)]) })
            }
            guard let id = args.first?.text, case let .choice(item)? = row(id) else { return .list([]) }
            return .list(item.options.map { .record(["title": .string($0.1), "id": .int($0.0)]) })
        }

        libraries.implementAction("alkugram.choose") { args, call in
            if args.first?.text == "hiddenCovers", args.count > 1, let value = args[1].asInt {
                DispatchQueue.main.async {
                    alkuEditCoverWords(value, window: context.window)
                }
                return
            }
            if args.first?.text == "mcpCommand" {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(AlkuGramMCP.claudeCommand, forType: .string)
                DispatchQueue.main.async {
                    showModalText(for: context.window, text: alkuL("Команда скопирована — выполните её в Терминале.", "Command copied — run it in Terminal."))
                }
                return
            }
            if args.first?.text == "mcpClients", args.count > 1, let value = args[1].asInt {
                DispatchQueue.main.async {
                    if value == 1 {
                        AlkuGramMCPHost.shared.revokeClients()
                        showModalText(for: context.window, text: alkuL("Доступы сброшены: каждый клиент снова спросит разрешение.", "Access revoked: every client asks again."))
                    } else {
                        let clients = AlkuGramMCPHost.shared.allowedClients
                        showModalText(for: context.window, text: clients.isEmpty ? alkuL("Пока никому не разрешено.", "Nobody is allowed yet.") : clients.joined(separator: ", "))
                    }
                }
                return
            }
            if args.first?.text == "larpBadge", args.count > 1, let value = args[1].asInt {
                if value == 0 {
                    AlkuGramSettingsStore.shared.update { var s = $0; s.larpBotBadgeFileId = 0; return s }
                } else {
                    DispatchQueue.main.async {
                        alkuGramPickLarpBadge(context: context, origin: call.origin as? NSView)
                    }
                }
                return
            }
            if let id = args.first?.text, pluginOptions(id) != nil, args.count > 1, let value = args[1].asInt {
                DispatchQueue.main.async {
                    choosePlugin(id, value: value, context: context)
                }
                return
            }
            guard let id = args.first?.text, case let .choice(item)? = row(id), args.count > 1, let value = args[1].asInt else { return }
            if id == "larpPhone", value == 2 {
                // A custom number: asked for once here, stored as digits.
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = alkuL("Номер в профиле", "Number in Profile")
                    alert.informativeText = alkuL("Виден только вам, на этом устройстве.", "Only you see it, on this device.")
                    alert.addButton(withTitle: alkuL("Сохранить", "Save"))
                    alert.addButton(withTitle: alkuL("Отмена", "Cancel"))
                    let input = NSTextField(frame: NSMakeRect(0, 0, 240, 24))
                    input.placeholderString = "+7 999 123 45 67"
                    input.stringValue = AlkuGramSettingsStore.shared.current.larpPhone
                    alert.accessoryView = input
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                    let digits = input.stringValue.filter { $0.isNumber }
                    AlkuGramSettingsStore.shared.update { var s = $0; s.larpPhone = digits; s.larpPhoneMode = digits.isEmpty ? 0 : 2; return s }
                }
                return
            }
            AlkuGramSettingsStore.shared.update { current in
                var current = current
                current[keyPath: item.keyPath] = value
                return current
            }
        }

        return libraries
    }
}


extension AlkuGramSettings {
    /// Hidden texts under a spoiler (kept by `AlkuGramHidden`, under the iOS key).
    fileprivate var hiddenRevealOnHold: Bool {
        get { UserDefaults.standard.bool(forKey: "alkugram.hidden.revealOnHold") }
        set {
            if #available(macOS 10.15, *) {
                AlkuGramHidden.shared.revealOnHold = newValue
            } else {
                UserDefaults.standard.set(newValue, forKey: "alkugram.hidden.revealOnHold")
            }
        }
    }

    /// How long a locked chat stays open (kept by `AlkuGramChatRules`, under the iOS key).
    fileprivate var chatLockInterval: Int {
        get { AlkuGramChatRules.shared.lockInterval }
        set { AlkuGramChatRules.shared.lockInterval = newValue }
    }

    /// AlkuGram presence registration (kept by `AlkuGramPresence`, under the iOS key).
    fileprivate var presenceEnabled: Bool {
        get { AlkuGramPresence.isEnabled }
        set { AlkuGramPresence.isEnabled = newValue }
    }

    /// AlkuGram MCP's switch (kept by `AlkuGramMCP`).
    fileprivate var mcpServer: Bool {
        get { AlkuGramMCP.isEnabled }
        set { AlkuGramMCP.isEnabled = newValue }
    }

    /// MCP's full access to mini apps (read by LocalAgentPermissions.rule).
    fileprivate var mcpMiniApps: Bool {
        get { UserDefaults.standard.bool(forKey: "AlkuGramMiniAppsFullAccess") }
        set { UserDefaults.standard.set(newValue, forKey: "AlkuGramMiniAppsFullAccess") }
    }

    /// MCP's full read access (read by LocalAgentPermissions.rule and LocalAgentPolicySource).
    fileprivate var mcpReading: Bool {
        get { UserDefaults.standard.bool(forKey: "AlkuGramFullReadAccess") }
        set { UserDefaults.standard.set(newValue, forKey: "AlkuGramFullReadAccess") }
    }

    /// Action rows drawn as choices: nothing is stored.
    fileprivate var mcpZero: Int {
        get { -1 }
        set { }
    }

    /// The LARP badge as a choice row: 1 while an emoji is set (the emoji itself is picked in the status picker).
    fileprivate var larpBadgeChoice: Int {
        get { larpBotBadgeFileId != 0 ? 1 : 0 }
        set { if newValue == 0 { larpBotBadgeFileId = 0 } }
    }
}

/// AlkuGram LARP: the custom emoji shown as a bot-verification badge next to your own name, picked in the same picker as
/// an emoji status (anchored where the click was), then the organization named in its tooltip on iPhone.
private func alkuGramPickLarpBadge(context: any AccountContextProtocol, origin: NSView?) {
    guard let window = origin?.window ?? context.window as NSWindow?, let content = window.contentView else { return }
    let point = content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
    let anchor = Control(frame: NSMakeRect(point.x, point.y, 1, 1))
    content.addSubview(anchor)
    let callback: (TelegramMediaFile) -> Void = { file in
        anchor.removeFromSuperview()
        let alert = NSAlert()
        alert.messageText = alkuL("Организация", "Organization")
        alert.informativeText = alkuL("Чьей проверкой подписан значок. Видно только вам.", "Who the badge says verified you. Only you see it.")
        alert.addButton(withTitle: alkuL("Готово", "Done"))
        let input = NSTextField(frame: NSMakeRect(0, 0, 240, 24))
        input.stringValue = AlkuGramSettingsStore.shared.current.larpBotBadgeOrganization.isEmpty ? "AlkuGram" : AlkuGramSettingsStore.shared.current.larpBotBadgeOrganization
        alert.accessoryView = input
        alert.runModal()
        let organization = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        AlkuGramSettingsStore.shared.update { var s = $0; s.larpBotBadgeFileId = file.fileId.id; s.larpBotBadgeOrganization = organization; return s }
    }
    guard let controller = LoomScreens.controller("premium.status", context: context, state: ["mode": .string("reaction")], native: ["reactionCallback": callback]) else {
        anchor.removeFromSuperview()
        return
    }
    controller.bar = .init(height: 0)
    controller._frameRect = NSMakeRect(0, 0, 350, 300)
    showPopover(for: anchor, with: controller, edge: .maxY, inset: NSMakePoint(-80, -35), static: true, animationMode: .reveal)
}


// MARK: - AlkuGram: a Python plugin's settings (its `create_settings` rows) in a sheet-like alert.

private func alkuPythonPluginsWithSettings() -> [AlkuGramPluginInfo] {
    return AlkuGramPluginManager.shared.installedPlugins().filter { $0.isPython && $0.isEnabled && $0.lastError == nil }
}

private func alkuShowPythonPluginSettings(_ plugin: AlkuGramPluginInfo, window: Window?) {
    let python = AlkuGramPythonPlugins.shared
    let rows = python.settingsRows(id: plugin.id)
    let alert = NSAlert()
    alert.messageText = plugin.name
    alert.addButton(withTitle: alkuL("Сохранить", "Save"))
    alert.addButton(withTitle: alkuL("Отмена", "Cancel"))
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    var apply: [() -> Void] = []
    var actions: [(title: String, index: Int)] = []
    for (index, row) in rows.enumerated() {
        let text = row["text"] as? String ?? ""
        let key = row["key"] as? String ?? ""
        switch row["type"] as? String {
        case "header":
            let label = NSTextField(labelWithString: text.uppercased())
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label)
        case "switch":
            let value = (row["value"] as? Bool) ?? ((row["value"] as? NSNumber)?.boolValue ?? false)
            let box = NSButton(checkboxWithTitle: text, target: nil, action: nil)
            box.state = value ? .on : .off
            stack.addArrangedSubview(box)
            apply.append { if (box.state == .on) != value { python.setSetting(id: plugin.id, key: key, value: box.state == .on) } }
        case "input":
            let value = row["value"].map { "\($0)" } ?? ""
            let label = NSTextField(labelWithString: text)
            let field = NSTextField(string: value)
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(field)
            apply.append { if field.stringValue != value { python.setSetting(id: plugin.id, key: key, value: field.stringValue) } }
        case "selector":
            let items = row["items"] as? [String] ?? []
            let selected = (row["value"] as? NSNumber)?.intValue ?? 0
            let label = NSTextField(labelWithString: text)
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItems(withTitles: items)
            if items.indices.contains(selected) { popup.selectItem(at: selected) }
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(popup)
            apply.append { if popup.indexOfSelectedItem != selected, popup.indexOfSelectedItem >= 0 { python.setSetting(id: plugin.id, key: key, value: popup.indexOfSelectedItem) } }
        case "text":
            actions.append((text, index))
        default:
            break
        }
    }
    for action in actions {
        alert.addButton(withTitle: action.title)
    }
    if rows.isEmpty {
        alert.informativeText = alkuL("У этого плагина нет настроек.", "This plugin has no settings.")
    } else {
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: stack.fittingSize.height)
        alert.accessoryView = stack
    }
    let response = alert.runModal()
    switch response {
    case .alertFirstButtonReturn:
        apply.forEach { $0() }
    case .alertSecondButtonReturn:
        break
    default:
        let offset = response.rawValue - NSApplication.ModalResponse.alertThirdButtonReturn.rawValue
        if actions.indices.contains(offset) {
            apply.forEach { $0() }
            python.clickSetting(id: plugin.id, index: actions[offset].index)
        }
    }
}


/// AlkuGram: the ordinary-looking texts a hidden message is sent under, per mood (one per line); empty restores the
/// defaults.
private func alkuEditCoverWords(_ index: Int, window: Window) {
    if index == 100 {
        AlkuGramHidden.shared.resetCoverWords()
        showModalText(for: window, text: alkuL("Слова обложки сброшены", "Cover words reset"))
        return
    }
    let moods = AlkuGramHidden.CoverMood.allCases
    guard moods.indices.contains(index) else { return }
    let mood = moods[index]
    let alert = NSAlert()
    alert.messageText = mood.title
    alert.informativeText = alkuL("Обложки для этого настроения, по одной в строке. Пусто — слова по умолчанию.", "Covers for this mood, one per line. Empty restores the defaults.")
    alert.addButton(withTitle: alkuL("Сохранить", "Save"))
    alert.addButton(withTitle: alkuL("Отмена", "Cancel"))
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 140))
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    let textView = NSTextView(frame: scroll.bounds)
    textView.isRichText = false
    textView.autoresizingMask = [.width]
    textView.font = .systemFont(ofSize: 13)
    textView.string = AlkuGramHidden.shared.coverWords(mood).joined(separator: "\n")
    scroll.documentView = textView
    alert.accessoryView = scroll
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    AlkuGramHidden.shared.setCoverWords(mood, textView.string.components(separatedBy: "\n"))
}

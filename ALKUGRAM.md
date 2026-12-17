# AlkuGram for macOS

The macOS client of AlkuGram, built on the official Telegram for macOS sources
(`github.com/TelegramMessenger/telegram-macos`, forked at `5611693`, 2026-11-04; upstream merged up to `46a3378e`,
Telegram for macOS 13.5.0, 2026-12-10).

Merging 13.5.0 changed three things to keep in mind:

- **LocalAgent moved out** to the submodule `tools/agent-harness` (Dictator). AlkuGram's two edits there are a local,
  uncommitted patch in that submodule and must be re-applied after every `git submodule update`:
  `Packages/LocalAgent/Sources/LocalAgent/LocalAgentClient.swift` (app group `H8492R34VT.com.alkugram.macos`) and
  `DictatorAssets.swift` (the production public key only). Since the MCP work the patch also covers MCP's full
  mini-app and reading access and local-file `send_file`; the whole patch is kept in
  `scripts/agent-harness-alkugram.patch` (`git -C tools/agent-harness apply ../../scripts/agent-harness-alkugram.patch`).
- **ChatController was split** into `ChatController+Reading.swift`, `+SendingActions.swift` and others. AlkuGram's chat
  hooks are in `ChatController+AlkuGram.swift` (voice as text, back to unread) and `+SendingActions.swift` (long text,
  plugins' onOutgoing, hidden messages).
- **Loom libraries are a JSON catalog** (`LoomTelegram/Resources/TelegramLibraries.json`): AlkuGram's `alkugram`
  library and the wallet's `setCardDesign` are entries there (`AlkuGramLibraries.swift` still declares `alkugram`).
- `submodules/Sparkle` keeps a local `MACOSX_DEPLOYMENT_TARGET = 12.0` in `Configurations/ConfigCommon.xcconfig`.
- **13.5 needs a newer core than public Telegram-iOS.** Upstream's `scripts/prepare-telegram-ios.sh` applies
  `scripts/telegram-ios-macos.patch` (122k lines: Lean sync core, MediaBox encryption with an on-disk migration,
  sqlcipher, feed settings, the gift marketplace) to the core; it does not apply to AlkuGram's core and is NOT applied.
  Only what the app needs to build was brought over: the marketplace across collections in `ResaleGiftsContext`
  (core submodule, the same request flags as upstream's patch) and, for News settings, the stand-ins in
  `NewsUI/NewsFeedSettingsCompat.swift` (no settings, as if the server sent none). So `scripts/configure_frameworks.sh`
  fails at its first step; to rebuild prebuilt libraries run a copy without the `prepare-telegram-ios.sh` and
  `prepare-lean-sync-core.py` lines.
- **OpenSSL 3.5.10.** 13.5 moved to it: `core-xprojects/openssl/build` was rebuilt (`ARCHS="arm64 x86_64"
  MACOSX_DEPLOYMENT_TARGET=12.0 sh OpenSSLEncryption/build.sh …` from `core-xprojects/openssl`), its headers synced
  into the two `SharedHeaders/openssl/include`, and webrtc and tde2e rebuilt against it.
- **Updates come only from AlkuGram's feed.** `TelegramDisableUpdateChannel` is set in `Info.plist`: without it a
  signed-in client reads Telegram's own feed from the `macos_stable_updates_xml` channel, which fails AlkuGram's key
  ("The update feed signature is not valid").

## How the iOS work reaches this client

- **Core (TelegramCore, Postbox, TelegramApi) is shared.** `submodules/telegram-ios` is the AlkuGram
  iOS tree on branch `alkugram-macos`, now equal to `alkugram-13.5-merge` (which contains the latest public
  Telegram-iOS, 2026-11-30). Upstream pins its core in a private GitLab repo, so its exact pin is unavailable. Everything AlkuGram does in core — retained deleted messages
  (`RetainedDeletedMessageAttribute`), edit history (`EditHistoryMessageAttribute`), copy
  protection bypass (`alkuGramIgnoreCopyProtection`), transfer speed profiles, forward source,
  one-time media — works here without porting.
- To update: in `submodules/telegram-ios`, `git fetch origin <alkugram branch>` (origin is `~/Telegram-iOS`)
  and merge it into `alkugram-macos`.
- The branch exists only in this checkout's submodule clone; push it to a remote of your fork
  before cloning this repo anywhere else.
- **UI is ported by hand.** iOS UI lives in TelegramUI/ChatListUI (UIKit); here it goes into the
  `packages/*UI` SwiftPM modules (AppKit/TGUIKit).

## Settings

`packages/AlkuGram` holds `AlkuGramSettings` / `AlkuGramSettingsStore` — the same UserDefaults
keys as iOS (`alkugram.*`), so core reads them directly (`alkugram.trackBotMessages`,
`alkugram.transferSpeed`). Settings ▸ AlkuGram is `SettingsUI/AlkuGramSettingsController.swift`;
it lists only the features that work on macOS.

## Port status

| Feature | iOS | macOS | Where |
|---|---|---|---|
| Settings screen + Settings row | ✓ | ✓ | `SettingsUI/AlkuGramSettingsController.swift`; row `alkugram` in `Loom/settings.root.loom` + `SettingsRootActions` |
| Spy mode (no read receipts) | ✓ | ✓ | `ChatController` `canRead` |
| Ghost mode / Always online | ✓ | ✓ | `Telegram-Mac/account/SharedWakeupManager.swift` |
| Seconds in time | ✓ | ✓ | `ChatUI/ChatCompactAlkuGram.swift` (`ChatCompactChrome.stampTime`) |
| Message IDs | ✓ | ✓ | `ChatCompactAlkuGram.swift` |
| 🗑 mark on deleted | ✓ | ✓ | `ChatCompactAlkuGram.swift` (core keeps the messages) |
| ✏️ mark on edited | ✓ | ✓ | `ChatCompactAlkuGram.swift`, edit label in `ChatCompactChromeEdit` |
| Bot edits/deletions tracking | ✓ | ✓ | core, toggle only |
| Save in protected chats | ✓ | ✓ | core `isCopyProtected`, toggle only |
| Transfer speed | ✓ | ✓ | core, toggle only |
| Hide ads (sponsored in channels) | ✓ | ✓ | `ChatController` ad messages |
| Hide stories | ✓ | ✓ (after restart) | `PeersListController`, `ChatListController` |
| Dim deleted messages | ✓ | ✓ | `dim` in `chatHistoryDrawn.presentation` (`ChatLoomTextBubble.swift`), opacity in `Loom/chat.history.list.drawn.loom` |
| Edit history (struck-through versions, smart diff) | ✓ | ✓ | `ChatCompactChrome.alkuGramApplyEditHistory`, diff `AlkuGram/AlkuGramWordDiff.swift`; instead of the iOS side button, message menu ▸ Edit History shows every stored version (`ChatMessageMenuItems`) |
| Hide avatars in groups | ✓ | ✓ (applies when a chat opens) | `ChatCompactChrome.avatarInset`, AlkuGram ▸ Appearance |
| Unread count on avatars | ✓ | ✓ (position not checked on screen) | `ChatUI/AlkuGramAvatarUnreadBadge.swift` on `ChatFloatingAvatars` / `ChatAvatarView` |
| Triple-click reactions | ✓ | ✓ | `alkuGramTripleClickReact` in `ChatCompactAlkuGram.swift`, mouseDown in `ChatLoomDrawnRowNative.swift` |
| Bot button context menu | ✓ | ✓ | right-click on an inline button: copy text / URL / callback data (`alkuGramBotButtonMenu`) |
| Send several times | ✓ | ✓ | Send button menu → 2…100 times; pause in AlkuGram ▸ Chats. Plain text only |
| Delete unread after timeout | ✓ | ✓ | `AlkuGram/AlkuGramUnreadAutoDelete.swift`, registered in `AppDelegate.alkuGramSetupPlugins`; not checked by sending |
| Long text as .txt | ✓ | ✓ | Over 4096: ask / .txt / split (AlkuGram ▸ Chats) |
| Mass block | ✓ | ✓ | chat's "…" menu, `ChatUI/AlkuGramMassBlock.swift`; exceptions in AlkuGram ▸ Chats. Not run on screen |
| Bulk join requests | ✓ | ✓ (upstream) | upstream `invitelinks.joinrequests.loom` already has "approve / dismiss all" |
| Inline bots limit, disable bot widgets | ✓ | ✓ | `ChatInterfaceStateContextQueries`, `ChatCompactWidgetMediaItem` |
| Ask before opening stories (spy) | ✓ | ✓ | `StoriesUI/StoryModalController.swift` (`alkuGramAskSpyStories`) |
| Hide "All Chats" folder | ✓ | ✓ | `ChatListController` filter tabs |
| Find user by ID | ✓ | ✓ | numeric query in global search (`alkuGramPeerById`, `SearchController.swift`) |
| Landscape wallpapers | — | ✓ | `ThemeSettings/WallpaperDimensions.swift` follows the screen's aspect (was portrait 1040×1580) |
| Forward as reply, forward source | ✓ | ◐ | Go-to-source button on our forwards, text and media (`ChatCompactChrome.layout`, `ChatCompactMediaChrome.alkuGramMediaSource`); forward as reply: no swipe-to-reply on Mac, not done |
| Chat lock, per-chat rules | ✓ | ✓ | `AlkuGram/AlkuGramChatRules.swift` (same UserDefaults keys as iOS); chat "…" ▸ Chat Rules: Touch ID lock (gate in `navigateToChat`), no read receipts (`canRead`), no "typing…" (`alkuGramSuppressInputActivity`); "ask again" in AlkuGram ▸ Chats. Hidden chats: upstream `HiddenChats`; locked folders: folder menu ▸ Lock Folder, gate in `ChatListController.updateFilter` |
| Back-to-unread button | ✓ | ✓ | `nav.unread` slot in `Loom/chat.screen.layout.loom`, `ChatController.alkuGramUpdateUnreadButton`; Loom chrome only. Mode in AlkuGram ▸ Chats |
| User ID in profile (with DC and registration month) | ✓ | ✓ | `PeerInfoUI/UserInfoEntries.swift` (`alkuGramUserIdText`), estimate `AlkuGram/AlkuGramRegistrationEstimate.swift` |
| Rating details | ✓ | ✓ | pending points with date and countdown, next five levels: `alkuGramRatingDetails` in `PeerInfoUI/PeerRatingLoomLibrary.swift`, text in `Loom/peerinfo.rating.loom` |
| LARP (visual badges, phone) | ✓ | ✓ | `AlkuGram/AlkuGramLarp.swift`, Settings header + own profile; bot-verification badge picked from the emoji status picker (`alkuGramPickLarpBadge`) |
| AlkuGram presence badge | ✓ | ✓ | `AlkuGram/AlkuGramPresence.swift`, registry v3 as iOS build 311: requests signed with `AlkuGramClientKey` (git-ignored, copied from the iOS fork by `scripts/alkugram-secrets.sh`), accounts proven with @AlkuHelperbot init data (`AlkuGramHidden.signedInitData`) for a token; Argon2id from `HiddenSpaceArgon2`; shown as "· AlkuGram" in the user ID row (`UserInfoEntries`) |
| Views gained today | ✓ | ✓ | "N (+gain)" in `ChatCompactChromeChannel`, `AlkuGram/AlkuGramViewsTracker.swift`; our channels only |
| Hide expired subscriptions | ✓ | ✓ | `StarsUI/Star_ListScreenLoomLibrary.swift` |
| Wallet extras: explorer, hide @wallet, +888 owner | ✓ | ✓ | explorer `AlkuGram/AlkuGramExplorer.swift` + `InAppLinks.executeConfirmedLink`; @wallet row `SettingsRootData`; +888 row `UserInfoEntries` (`alkuGramNumberOwner`) |
| Wallet extras: card designs, assets, NFT history, dApp warnings | ✓ | ◐ | card designs (`AlkuGram/AlkuGramCardDesign.swift`, drawn in `WalletCardView`, wallet menu ▸ Card Design); Assets and NFT History tabs from tonapi (`AlkuGram/AlkuGramTonapi.swift`, `wallet.home.loom`); TonConnect confirmation lists the jettons/NFTs/contract calls (`WalletTonConnectLoomLibrary` + WalletContext `alkuGramTransferAssets`). Not ported: MyTonWallet NFT card skins, gifts on the card (upstream has its own card stickers), card appearance sync |
| Stars shop, Fragment currency | ✓ | — | |
| JavaScript plugins | ✓ | ✓ | `AlkuGram/AlkuGramPlugins.swift` (JavaScriptCore), send hook in `ChatController.sendMessageWithAnalytics`, menu items in `ChatMessageMenuItems`, UI in `AppDelegate.alkuGramSetupPlugins`, page AlkuGram ▸ Plugins. No Loom screens, player, keepAlive, sendRequest |
| Python plugins | ✓ | ◐ | pocketpy C target `AlkuGramPocketPy` + `AlkuGramPythonRuntime`/`AlkuGramPythonSources` (copies of iOS) + `AlkuGramPythonPlugins` (Mac host: send hook, menu items, settings, toasts, send, schedule, hashlib); settings sheet in AlkuGram ▸ Plugins. Not on Mac: `send_request`, Android peer records, visual effects, player |
| Hold menu on links and bot buttons | ✓ | ✓ | 0.45 s hold opens the right-click menu: `alkuGramScheduleHold` in `ChatLoomDrawnRowNative.swift` |
| Voice as text | ✓ | ✓ | `ChatController.alkuGramVoiceAsText`: incoming voice shows its transcript; a new one needs Premium or on-device transcription |
| Real owner of a gift NFT | — | ✓ | Telegram sends the NFT's own address as owner for some TON gifts; `AlkuGram/AlkuGramNftOwner.swift` asks tonapi.io |
| AlkuGram strings follow Telegram's language | ✓ | ✓ | `alkuGramSetLanguageCode` from `languageSignal` in `AppDelegate.applicationDidFinishLaunching` (was the system language) |
| Website in a browser-sized window or full screen | — | ✓ | site "…" menu ▸ Full Screen, Browser Window / Compact Window: `WebappBrowser.setBrowserSize` (up to 1280×900, 85 % of the screen), remembered in `alkugram.browserWindowLarge` and applied when the next site loads (`WebsiteLoomLibrary`) |
| Gift market prices | ✓ | ✓ | `AlkuGram/AlkuGramGiftMarket.swift` (copy of iOS build 318: Portals + MRKT through their signed main web views, `alkuGramValuate`, USD from KuCoin); rows in `StarsUI/StarGiftNftLoomLibrary.swift` (floors beside Model / Backdrop with the backdrop colour, Value ≈, Range, Listed, Sales 7 days, Market link). Toggle AlkuGram ▸ Wallet ▸ Marketplace Prices (`giftMarketPrices`, off by default) |
| Collectible username/number: purchase-day USD | ✓ | ✓ | `AlkuGram/AlkuGramPurchaseRate.swift` (KuCoin hourly candle), shown in `MonetizationUI/FragmentCollectibleLoomLibrary.swift` |
| Membership notice opens the profile anywhere, inline bot music in results | ✓ | — | Mac's drawn service rows route clicks per region (`ChatLoomDrawnService.perform`); not done |
| Offline when minimized, B/W theme, No Ads in News | ✓ | n/a | Mac is online only while active unless Always Online (`SharedWakeupManager`); B/W theme is Telegram for Mac's own; Mac has no News tab |
| Edit history kept when a message is stored again (iOS 328) | ✓ | ✓ | core seed hook `mergeMessageTextAttributes` (Postbox `SeedConfiguration`, `SyncCore_StandaloneAccountTransaction`) |
| Plugins get every incoming message, muted chats too (iOS 328) | ✓ | ✓ | core `AccountStateManager.allIncomingMessages`; `AlkuGramPlugins.setup` subscribes to it |
| Gift prices: MRKT sales in the estimate, sheet opens the market the gift is listed on | ✓ | ✓ | `AlkuGram/AlkuGramGiftMarket.swift` is the iOS 328 file without its UIKit swatch |
| B/W theme: words added in an edit underlined | ✓ | ✓ | `ChatCompactAlkuGram.alkuGramApplyEditHistory` underlines when the accent is gray |
| Hide the "ID · DC · registration" row | ✓ | ✓ | `showProfileIdRow` (Settings ▸ AlkuGram ▸ "ID in Profiles"), `UserInfoEntries` |
| Collectible username card (palette from the name) | ✓ | ◐ | `AlkuGram/AlkuGramUsernameCard.swift`, card at the top of `fragment.collectible.loom`; no symbol pattern or Share menu |
| Player: go to the track's message | ✓ | ✓ | Telegram for Mac's own: click the title in the player bar |
| Send to groups as another account (paid) | ✓ | — | waits for the server side on iOS |
| MCP for AI (Telegram tools) | — | ✓ | `AlkuGram/AlkuGramMCP.swift`: `Telegram --alkugram-mcp` is a stdio MCP server relaying to the running app over `~/Library/Application Support/AlkuGram/mcp.sock` (0600, peer uid checked); the app runs calls through upstream's `LocalAgentActionService` (the AI assistant's permission rules and confirmations), tools from Dictator's `telegram-tools.json`. Off by default: AlkuGram ▸ MCP for AI; each client name is allowed once in an alert. Tested: 303 tools listed, `my_profile` and `list_chats` |
| Hidden messages | ✓ | ✓ (not tested with a second device) | `AlkuGram/AlkuGramHiddenCrypto.swift` (copy of iOS), `AlkuGram/AlkuGramHidden.swift` (key in the login keychain, directory `push.alkugram.lol/keys`), reveal in `ChatCompactTextEntry.replacementText`, send in `sendMessageWithAnalytics` (private chats), toggle in "…" ▸ Chat Rules, page AlkuGram ▸ Hidden Messages. Key-change warning before sending, … ▸ Chat Rules ▸ Verify Keys (emoji), cover words editor in AlkuGram ▸ Hidden Messages |
| Update checker, crash reports | ✓ | ✓ (client) | `AlkuGram/AlkuGramUpdateChecker.swift` asks `/v1/app/latest?platform=macos` (the service only knows ios/android yet, so nothing shows); `AlkuGram/AlkuGramCrashReporter.swift` installed in `main.swift` before upstream's crash marker, sent to `/v1/crash` on next launch |
| App identity (name, icon, bundle id) | ✓ | ✓ (no update feed yet) | `Info.plist` names, `AppIcon.icon` + `AppIcon.appiconset`, app menu in `MMMenuItem.swift` |
| Dynamic Island, Live Activity, camera, round video, background keep-alive, push relay | ✓ | n/a | iOS-only |

## Port plan (next)

In order; core support already exists for most of these, so they are UI work.

1. ~~App identity~~ (done: name, icon, app menu). Still open: `SFEED_URL` points at
   `alkugram.lol/macos/versions.xml`, which does not exist yet (so a build never "updates" itself to official
   Telegram); publish that feed or AlkuGram's own update checker.
2. ~~Edit history and dim deleted messages~~ (done). Still open: iOS's side button that flips one message between
   smart and full history.
Batch of 2026-12-10 (all ✓ in the table above): triple-click reactions, bot button menu, delete unread after timeout,
inline bots limit, disable bot widgets, spy question before stories, hide All Chats, mass block, LARP (badge + phone),
find user by ID, landscape wallpapers. Still not ported: bulk join requests, LARP bot-verification badge, rating details,
presence badge, chat lock / per-chat rules, back-to-unread button, wallet skins/assets/NFT history, Stars shop,
update checker and crash reports (need macOS endpoints on the AlkuGram service), voice as text, chat avatar stories,
hidden messages, Python plugins.

3. **Profile extras**: ~~user ID, DC, registration month~~ (done; the month uses only the bundled anchors, the iOS
   collector of community dates is not ported). Still open: rating details, and the AlkuGram presence badge, which
   needs an Argon2id library on macOS and the relay's `/presence` registry.
4. ✓ **Send several times**, **long text as .txt**, **forward source** (button on text rows). Open: forward as reply, source button on media rows. Not checked by sending.
5. ✓ **Chat list / chat**: hide avatars in groups, unread count on avatars, hide expired subscriptions, views gained.
   Open: compare upstream's `HiddenChats` / `HiddenSpace` with AlkuGram's chat lock and hidden chats; back-to-unread
   button (needs a nav button in both `ChatControllerView.updateMentionsCount` and the Loom chrome).
6. ◐ **Wallet extras**: explorer choice, hide @wallet mini app, +888 owner row. Open: card skins, assets, NFT history,
   dApp transfer warnings on upstream's `WalletUI`.
7. ✓ **Plugins** (JavaScript): AlkuGram's own JS API on JavaScriptCore, independent of upstream's Loom plugins.
   onOutgoing (with Promises), onIncoming, sendMessage, react, fetch, timers, toast, copy, notify, storage, dialogs,
   getInputText/setInputText, addMessageAction. Open: Python, Loom screens, player API. Sending through a plugin and
   the message menu items were not checked on screen (that would send messages / right-click is not scriptable).

## Building

See `CLAUDE.md`.

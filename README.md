# AlkuGram for Mac

Неофициальный клиент Telegram для macOS на основе [Telegram for macOS](https://github.com/TelegramMessenger/telegram-macos). Сайт: [alkugram.lol](https://alkugram.lol). Версии для [iPhone](https://github.com/Alkugram/ios) и [Android](https://github.com/Alkugram/android).

Что добавлено к Telegram и что пока есть только на iPhone: [ALKUGRAM.md](ALKUGRAM.md).

## Сборка

1. Клонируйте с подмодулями и примените патчи AlkuGram к двум из них:
   ```
   git clone --recursive https://github.com/Alkugram/macos.git
   cd macos
   scripts/alkugram-apply-patches.sh
   ```
   Подмодуль `submodules/telegram-ios` — это [Alkugram/ios](https://github.com/Alkugram/ios).
2. Получите свои [api_id и api_hash](https://core.telegram.org/api/obtaining_api_id) и создайте файл
   `packages/ApiCredentials/Sources/ApiCredentials/AlkuGramApiSecrets.swift` (он в `.gitignore`):
   ```swift
   enum AlkuGramApiSecrets {
       static let apiId: Int32 = 0
       static let apiHash: String = ""
   }
   ```
3. Дальше — как у Telegram for macOS (ниже и в [INSTALL.md](INSTALL.md)). Нужны Apple Silicon, macOS 12+ и Xcode 27 ([XCODE27.md](XCODE27.md)).

Секретов в исходниках нет: api_hash и ключ подписи обновлений хранятся отдельно.

---

<div align="center">
  <img src="Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_1024.png"
      width="125" 
      height="125">
  
  <h2 align="center">Telegram for macOS</h2>
</div>

![Telegram macOS screenshot](images/tg.png)

[**Telegram**](https://telegram.org) is a messaging app with a focus on speed and security. It’s superfast, simple, and free! This repo contains the official source code for [Telegram for macOS](https://macos.telegram.org/).

## Get it

[![Download on the Mac App Store](images/mas_badge.png)](https://itunes.apple.com/us/app/telegram/id747648890?mt=12)

### Using `mas-cli`

```
mas install 747648890
```

### Manual download

If you would like, you can [download the non-MAS version](https://telegram.org/dl/macos).

You can also [download the beta version](https://telegram.org/dl/macos/beta) if you want to try the latest features and you are prepared for bugs and crashes. If you are running the beta, join the [beta testing chat on Telegram](https://t.me/macswift) to report bugs.

## Contributors

### Contributors on GitHub
See [this repository’s contributors graph](https://github.com/macosswift/telegram/graphs/contributors).

### Bugs and Suggestions
You can report bug or suggestions feature for Telegram for macOS on [Telegram’s Bugs & Suggestions platform](https://bugs.telegram.org). Read [the platform tip](https://bugs.telegram.org/c/746) before creating first card.

### Translations
You can help translate Telegram for macOS on [Telegram’s translations platform](https://translations.telegram.org). Pick your language, then look for the macOS translation set.

## Permissions
Telegram strives to protect your privacy.  This app asks for as few permissions as possible:

* **Microphone**: You can send voice messages and make audio calls with Telegram.
* **Camera**: You can set your profile picture using your Mac’s iSight camera.
* **Location**: You can send your location to friends.
* **Outgoing network connections**: Telegram needs to connect to the internet to send your messages to your friends.
* **Incoming network connections**: Telegram needs to accept incoming connections for peer-to-peer voice calls.
* **User-selected files**: You can save files or images to your Mac.
* **Downloads folder**: Telegram can automatically download files or images you receive.

## Shortcuts
With [Shortcuts](https://github.com/macosswift/telegram/wiki) you can learn how easy is navigate using your devices.

## License
Telegram for macOS is licensed under the GNU Public License, version 2.0. See [LICENSE](LICENSE) for more information.

## Forking
You can fork this application and make something awesome! Make sure that your fork follows these five requirements:

1. **Do** [get your own API ID](https://core.telegram.org/api/obtaining_api_id).
2. **Don’t** call your fork **Telegram** — or at least make sure your users understand that yours is unofficial.
3. **Don’t** use our standard logo (white paper plane in a blue circle) for your fork.
3. **Do** read and follow our [security guidelines](https://core.telegram.org/mtproto/security_guidelines) to make sure you take good care of your users’ data and protect their privacy.
4. **Do** publish your code. The [GPL license](LICENSE) requires it!

## Working on the code

- [docs/START_HERE.md](docs/START_HERE.md) explains the architecture: the app's UI is written in Loom, a declarative UI language and engine (`packages/Loom`), and almost every feature lives in a Swift package under `packages/`.
- [docs/HOW_TO.md](docs/HOW_TO.md) has step-by-step recipes (add a screen, a setting, a string, an XPC service; fix a crash from a report; port a feature from telegram-ios).
- `tools/tgdocs/tgdocs` searches all of it from the terminal: `tgdocs search "<words>"`, `tgdocs module <Package>`, `tgdocs where "<UI text, screen id or type>"`. [AGENTS.md](AGENTS.md) holds the rules for coding agents and humans alike.

## How to Build

Quick start (full details, requirements and troubleshooting are in [INSTALL.md](INSTALL.md)):

1. Install Xcode 16 or newer, Homebrew and a Rust toolchain (rustup). On Xcode 27, apply the local changes in
   [XCODE27.md](XCODE27.md) first: it supports macOS 12.0 and newer only, and the project targets 10.13.
2. Clone with submodules:
   ```
   git clone --recurse-submodules https://github.com/macosswift/telegram.git
   ```
3. Prepare the machine and build the native libraries once:
   ```
   sh scripts/setup_build_env.sh --build
   ```
4. Open `Telegram-Mac.xcworkspace` in Xcode and build the `Telegram` scheme.

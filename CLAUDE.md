@AGENTS.md

# AlkuGram for macOS

AlkuGram's Mac client: the official Telegram for macOS (`github.com/TelegramMessenger/telegram-macos`, GPL v2) on
branch `alkugram`, with AlkuGram's features ported in. Port status and how each feature is wired: `ALKUGRAM.md`.
Answer the user in Russian.

## Relation to the iOS fork

- The iOS client is `~/Telegram-iOS`, branch `alkugram-13.5-merge` (bundle `com.alkugram.ios`, team `H8492R34VT`).
  Its AlkuGram code lives in `AlkuGram*.swift` files (`git -C ~/Telegram-iOS ls-files | grep AlkuGram`), plus hooks
  marked `AlkuGram` inside upstream files. **Never edit `~/Telegram-iOS` from here**: other sessions own it.
- **The core is shared.** `submodules/telegram-ios` is a clone of the iOS fork on branch `alkugram-macos`, which is
  `alkugram-13.5-merge` (its `origin` remote is `~/Telegram-iOS`). TelegramCore, Postbox, TelegramApi and their
  AlkuGram changes (deleted-message retention, edit history, copy-protection bypass, transfer speed) work here unported.
  To refresh: `git -C submodules/telegram-ios fetch origin <branch>` and merge it into `alkugram-macos`.
  The branch exists only in this checkout: push it to a fork before cloning this repo anywhere else.
- Upstream pins its core in a **private** GitLab repo (`peter-iakovlev/telegram-ios`); its pinned commit is not public.
  `.gitmodules` points at the public Telegram-iOS instead, and the core is whatever AlkuGram iOS last merged, so after
  an upstream merge expect compile errors where the macOS code uses core APIs newer than the public Telegram-iOS.
- **UI is ported by hand.** iOS UI is UIKit (TelegramUI, ChatListUI, ...); here it is AppKit/TGUIKit and, more and
  more, **Loom** (`packages/Loom`, `.loom` documents such as `packages/SettingsUI/Sources/SettingsUI/Loom/settings.root.loom`).
- Settings use the same `UserDefaults` keys as iOS (`alkugram.*`), in `packages/AlkuGram` (`AlkuGramSettingsStore`).
  The AlkuGram settings are Loom, split into the iOS app's categories: `SettingsUI/Loom/alkugram.settings.loom` lists
  them, `alkugram.settings.page.loom` shows one. Their native library `alkugram` is declared in
  `LoomTelegram/AlkuGramLibraries.swift` and implemented in `SettingsUI/AlkuGramSettingsController.swift` (`pages()`):
  add a ported setting there, under its iOS category; a category appears once it has something that works on macOS.

## Building

One-time machine setup and the native libraries are upstream's `INSTALL.md`. With Xcode 27 (this Mac):

```sh
git -c url."https://github.com/".insteadOf="git@github.com:" submodule update --init --recursive   # SSH to GitHub is not set up
bash scripts/xcode27.sh apply            # local only; `revert` before committing project files or Package.swift
bash scripts/alkugram-secrets.sh         # api_id/api_hash from ~/Telegram-iOS/build-system/alkugram-configuration.json
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer CMAKE_POLICY_VERSION_MINIMUM=3.5 sh scripts/configure_frameworks.sh   # once, long
xcodebuild -workspace Telegram-Mac.xcworkspace -scheme Telegram -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -IDEBuildingContinueBuildingAfterErrors=YES ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_IDENTITY="iPhone Developer" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=H8492R34VT PROVISIONING_PROFILE_SPECIFIER= build
```

The debug app lands in `~/Library/Developer/Xcode/DerivedData/Telegram-Mac-*/Build/Products/Debug/Telegram.app`
(first built 2026-12-09).

- **Sign with the team's development certificate, never ad-hoc (`CODE_SIGN_IDENTITY=-`).** The database key lives in
  the keychain, and access to it is tied to the app's signature. An ad-hoc signature changes with every build, so the
  next build cannot read the key and shows "Telegram can't open its data on this Mac" (only "Log Out and Reset" gets
  out of it). A certificate signature keeps the same requirement across builds; after switching, macOS asks once for
  keychain access ("Always Allow"). No provisioning profile is needed for these entitlements.

What the first build needed beyond the above:

- **Local-only edits that `xcode27.sh` does not make** (keep them out of commits):
  `submodules/Sparkle/Configurations/ConfigCommon.xcconfig` → `MACOSX_DEPLOYMENT_TARGET = 12.0`, and in
  `submodules/telegram-ios/submodules/TelegramCore/Package.swift` the flags
  `.unsafeFlags(["-warnings-as-errors", "-Wwarning", "ImplicitStrongCapture"])` (the 13.5 manifest's layout is not the
  one the script expects). `xcode27.sh` now also handles quoted `"MACOSX_DEPLOYMENT_TARGET" = "10.13"` keys.
- **`packages/Loom` is checked out at `b4dfc82`, not upstream's pin `92d4272`**: upstream's `.loom` documents use
  `.bendsBottom`, which `92d4272` lacks, and later Loom commits (from `b895ba9`, `.userPrelude`) break
  `InputDataUI/LoomScreenController.swift`. Recheck after the next upstream merge.
- **wallet-engine**: when `configure_frameworks.sh` fails with "can't find crate futures_macro" (proc-macro dylibs
  corrupted by the build environment), build it alone, then rerun `configure_frameworks.sh`:
  `sh core-xprojects/wallet-engine/wallet-engine/build.sh submodules/telegram-ios/third-party/wallet-engine/wallet-engine core-xprojects/wallet-engine/build packages/WalletEngine`.
- Core 13.5 vs. upstream: `AccountManager.sharedQueue` is a small addition on the core branch `alkugram-macos`;
  `StorageUsageCategory.swift` maps AlkuGram's extra storage keys.

- `scripts/alkugram-secrets.sh` writes `packages/ApiCredentials/Sources/ApiCredentials/AlkuGramApiSecrets.swift`, which
  is git-ignored. **Never commit or print the api_hash.** AlkuGram's api_id is 28531907.
- Bundle id `com.alkugram.macos`, team `H8492R34VT`, app group `H8492R34VT.com.alkugram.macos` (`ApiEnvironment` in
  `packages/ApiCredentials`, the entitlements, `project.pbxproj`). The Dictator agent-harness checks
  (`DictatorInstall.teamIdentifier`, `LocalAgentHooksInstall`) still name Telegram's team on purpose: they verify
  Telegram's signed binary.
- Large submodules: `submodules/tinyasr` is ~1.2 GB. The core's nested `third-party/tinyasr/tinyasr` borrows its
  objects (`--reference`); clone nested core submodules from `~/Telegram-iOS/.git/modules/...` with `--reference`
  rather than downloading them again.

## Rules

- Commit only when the user asks; never push without an explicit request; no secrets or personal data in commits.
- Keep AlkuGram code in `packages/AlkuGram` or `AlkuGram*` files; hook into upstream files with a few lines, so the
  next upstream merge stays small (the November → December merge conflicted only in hook sites).
- `tools/lint-deps` checks package dependency edges (upstream rules in `AGENTS.md`).

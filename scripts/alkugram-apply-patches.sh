#!/bin/bash
# Applies AlkuGram's local changes to two submodules (run once after `git submodule update --init --recursive`):
# telegram-ios: AccountManager.sharedQueue for the Mac app, package tweaks for Xcode 27;
# Sparkle: macOS 12 deployment target.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
apply() {
    local dir="$ROOT/$1" patch="$ROOT/alkugram-patches/$2"
    if git -C "$dir" apply --reverse --check "$patch" 2>/dev/null; then
        echo "$1: already applied"
    else
        git -C "$dir" apply "$patch"
        echo "$1: applied $2"
    fi
}
apply submodules/telegram-ios telegram-ios.patch
apply submodules/Sparkle sparkle.patch

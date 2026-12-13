#!/bin/bash
# Writes AlkuGram's api_id/api_hash into a git-ignored Swift file for ApiCredentials.
# Source: the iOS fork's build-system/alkugram-configuration.json (never committed here).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-$HOME/Telegram-iOS/build-system/alkugram-configuration.json}"
OUT="$ROOT/packages/ApiCredentials/Sources/ApiCredentials/AlkuGramApiSecrets.swift"

if [[ ! -f "$CONFIG" ]]; then
    echo "no config at $CONFIG" >&2
    exit 1
fi

python3 -I - "$CONFIG" "$OUT" <<'EOF'
import json, sys, os
config, out = sys.argv[1], sys.argv[2]
d = json.load(open(config))
api_id = int(d["api_id"])
api_hash = str(d["api_hash"])
assert len(api_hash) == 32 and all(c in "0123456789abcdef" for c in api_hash), "unexpected api_hash format"
body = (
    "enum AlkuGramApiSecrets {\n"
    f"    static let apiId: Int32 = {api_id}\n"
    f"    static let apiHash: String = \"{api_hash}\"\n"
    "}\n"
)
tmp = out + ".tmp"
with open(tmp, "w") as f:
    f.write(body)
os.chmod(tmp, 0o600)
os.replace(tmp, out)
print(f"wrote {os.path.relpath(out)} (api_id {api_id})")
EOF

# The "Alk" registry's client key (registry v3, AlkuGramPresence): the iOS fork's masked AlkuGramClientKey, copied into a
# git-ignored file of the AlkuGram package.
KEY_SRC="${2:-$HOME/Telegram-iOS/submodules/TelegramUIPreferences/Sources/AlkuGramClientKey.swift}"
KEY_OUT="$ROOT/packages/AlkuGram/Sources/AlkuGram/AlkuGramClientKey.swift"
if [[ -f "$KEY_SRC" ]]; then
    install -m 600 "$KEY_SRC" "$KEY_OUT"
    echo "wrote ${KEY_OUT#$ROOT/}"
else
    echo "no client key at $KEY_SRC: the Alk badge registry will refuse this build" >&2
fi

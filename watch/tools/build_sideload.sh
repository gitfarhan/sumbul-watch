#!/usr/bin/env bash
# Build a sideload .prg with the relay URL and key baked in as default settings.
# Sideloaded apps usually can't be configured from Garmin Connect, so the values are
# compiled into the build. The repo's properties.xml stays empty.
#
# Values come from (first match wins):
#   1. environment variables RELAY_URL / RELAY_KEY
#   2. <repo>/.env            (RELAY_URL=..., RELAY_KEY=...)
#   3. <repo>/relay/.env      (PUBLIC_URL=... is used as RELAY_URL)
#
# usage: watch/tools/build_sideload.sh [device]      # default device: fr170
set -euo pipefail

DEVICE="${1:-fr170}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
KEY_FILE="${DEV_KEY:-$HOME/.garmin/developer_key.der}"

# Read KEY from a dotenv file without executing it. Strips optional quotes.
env_get() {
    local file="$1" key="$2"
    [ -f "$file" ] || return 0
    { grep -E "^[[:space:]]*${key}[[:space:]]*=" "$file" || true; } | tail -n 1 \
        | sed -E "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//; s/[[:space:]]+$//; s/^\"(.*)\"$/\1/; s/^'(.*)'$/\1/"
}

RELAY_URL="${RELAY_URL:-$(env_get "$REPO/.env" RELAY_URL)}"
RELAY_URL="${RELAY_URL:-$(env_get "$REPO/relay/.env" PUBLIC_URL)}"
RELAY_KEY="${RELAY_KEY:-$(env_get "$REPO/.env" RELAY_KEY)}"

if [ -z "$RELAY_URL" ]; then
    echo "error: no relay URL. Set RELAY_URL in $REPO/.env (see .env.example)." >&2
    exit 1
fi
if [ -z "$RELAY_KEY" ]; then
    echo "error: no relay key. Set RELAY_KEY in $REPO/.env (copy it from the relay admin page)." >&2
    exit 1
fi
case "$RELAY_URL" in
    https://*) ;;
    *) echo "warning: $RELAY_URL is not https:// - iPhone + Garmin Connect will reject it." >&2 ;;
esac

SDK="$(cat "$HOME/Library/Application Support/Garmin/ConnectIQ/current-sdk.cfg" 2>/dev/null || true)"
MONKEYC="$(command -v monkeyc || echo "${SDK}bin/monkeyc")"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp -R "$HERE"/manifest.xml "$HERE"/monkey.jungle "$HERE"/source "$HERE"/resources "$WORK"/

# XML-escape the values.
esc() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
cat > "$WORK/resources/settings/properties.xml" <<EOF
<properties>
    <property id="relayUrl" type="string">$(esc "$RELAY_URL")</property>
    <property id="relayKey" type="string">$(esc "$RELAY_KEY")</property>
</properties>
EOF

mkdir -p "$HERE/bin"
(cd "$WORK" && "$MONKEYC" -f monkey.jungle -d "$DEVICE" -o "$HERE/bin/ClaudeUsage.prg" -y "$KEY_FILE" -l 2)
echo "Built $HERE/bin/ClaudeUsage.prg for $DEVICE"
echo "  relay URL: $RELAY_URL"
echo "  relay key: ${RELAY_KEY:0:4}… (baked in: don't share or commit the .prg)"

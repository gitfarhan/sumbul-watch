#!/usr/bin/env bash
# Build the sideload .prg files (Sumbul Watch face + Sumbul Refresh app) with the relay URL
# and key baked in as default settings.
# Sideloaded apps usually can't be configured from Garmin Connect, so the values are
# compiled into the build. The repo's properties.xml stays empty.
#
# Values come from (first match wins):
#   1. environment variables RELAY_URL / RELAY_KEY / REFRESH_MINUTES
#   2. <repo>/.env            (RELAY_URL=..., RELAY_KEY=...)
#   3. <repo>/relay/.env      (PUBLIC_URL=... is used as RELAY_URL)
# REFRESH_MINUTES (watch background refresh, min 5, default 15) is read from 1 or 2.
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
REFRESH_MINUTES="${REFRESH_MINUTES:-$(env_get "$REPO/.env" REFRESH_MINUTES)}"
REFRESH_MINUTES="${REFRESH_MINUTES:-15}"
case "$REFRESH_MINUTES" in
    ''|*[!0-9]*) echo "error: REFRESH_MINUTES must be a whole number (got '$REFRESH_MINUTES')." >&2; exit 1 ;;
esac
if [ "$REFRESH_MINUTES" -lt 5 ]; then
    echo "error: REFRESH_MINUTES must be >= 5 (Garmin's minimum for background events)." >&2
    exit 1
fi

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
# Copy the whole watch/ tree (face, refresh app, common code) so relative jungle paths still work.
(cd "$HERE" && tar --exclude ./bin -cf - .) | (cd "$WORK" && tar -xf -)
mkdir -p "$HERE/bin"

# XML-escape the values.
esc() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

# props <properties.xml> [extra lines]: relay URL/key baked in; the repo copies stay empty.
props() {
    cat > "$1" <<EOF
<properties>
    <property id="relayUrl" type="string">$(esc "$RELAY_URL")</property>
    <property id="relayKey" type="string">$(esc "$RELAY_KEY")</property>
${2:-}</properties>
EOF
}
props "$WORK/resources/settings/properties.xml" \
    "    <property id=\"refreshMinutes\" type=\"number\">$REFRESH_MINUTES</property>
"
props "$WORK/refresh/resources/settings/properties.xml"

(cd "$WORK" && "$MONKEYC" -f monkey.jungle -d "$DEVICE" -o "$HERE/bin/ClaudeUsage.prg" -y "$KEY_FILE" -l 2)
(cd "$WORK/refresh" && "$MONKEYC" -f monkey.jungle -d "$DEVICE" -o "$HERE/bin/SumbulRefresh.prg" -y "$KEY_FILE" -l 2)

echo "Built for $DEVICE:"
echo "  $HERE/bin/ClaudeUsage.prg    Sumbul Watch (watch face)"
echo "  $HERE/bin/SumbulRefresh.prg  Sumbul Refresh (app; hold the face's mascot to open it)"
echo "  relay URL: $RELAY_URL"
echo "  refresh:   every $REFRESH_MINUTES min"
echo "  relay key: ${RELAY_KEY:0:4}… (baked in: don't share or commit the .prg files)"

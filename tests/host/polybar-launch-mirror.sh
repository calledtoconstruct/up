#!/bin/bash
# Mirrored outputs stay connected on the same rectangle. launch.sh must start
# one bar for that picture, and still start one bar per screen when they sit apart.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'pkill -u "$(id -u)" -x upquick >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

export HOME="$tmp/home"
export XDG_RUNTIME_DIR="$tmp/run"
export UP_POLYBAR_QUICK=1
export DISPLAY=:0
mkdir -p "$HOME/.config/polybar" "$XDG_RUNTIME_DIR" "$tmp/bin"
printf '%s\n' '[colors]' 'background = #111111' 'foreground = #eeeeee' \
    >"$HOME/.config/polybar/config.ini"

RECORD="$tmp/record"
: >"$RECORD"

cat >"$tmp/bin/upquick" <<'EOF'
#!/bin/bash
printf '%s\n' "${MONITOR:-}" >>"${UPQUICK_TEST_RECORD:?}"
# Stay alive so launch.sh sees a running bar.
sleep 30
EOF
chmod +x "$tmp/bin/upquick"

cat >"$tmp/bin/xrandr" <<'EOF'
#!/bin/bash
if [ "${1:-}" = "--query" ]; then
    cat "${XRANDR_QUERY:?}"
    exit 0
fi
exit 0
EOF
chmod +x "$tmp/bin/xrandr"

export PATH="$tmp/bin:$PATH"
export UPQUICK_TEST_RECORD="$RECORD"

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

launch() {
    : >"$RECORD"
    UP_POLYBAR_FORCE=1 "$ROOT/configs/polybar/launch.sh"
    # start_bar backgrounds upquick. Give the stubs a moment to record MONITOR.
    sleep 0.4
}

printf '%s\n' \
    'Screen 0: minimum 320 x 200, current 1280 x 800, maximum 8192 x 8192' \
    'Virtual-1 connected primary 1280x800+0+0 (normal left inverted right x axis y axis) 325mm x 203mm' \
    'Virtual-2 connected 1280x800+0+0 (normal left inverted right x axis y axis) 325mm x 203mm' \
    'Virtual-3 connected 1280x800+0+0 (normal left inverted right x axis y axis) 325mm x 203mm' \
    >"$tmp/mirror.query"
export XRANDR_QUERY="$tmp/mirror.query"
launch
mapfile -t mirrored <"$RECORD"
[ "${#mirrored[@]}" -eq 1 ] \
    || fail "mirror started ${#mirrored[@]} bars: $(tr '\n' ' ' <"$RECORD")"
[ "${mirrored[0]}" = "Virtual-1" ] \
    || fail "mirror bar was pinned to ${mirrored[0]:-none}, not Virtual-1"

pkill -u "$(id -u)" -x upquick >/dev/null 2>&1 || true
sleep 0.2

printf '%s\n' \
    'Screen 0: minimum 320 x 200, current 3840 x 800, maximum 8192 x 8192' \
    'Virtual-1 connected primary 1280x800+0+0 (normal left inverted right x axis y axis) 325mm x 203mm' \
    'Virtual-2 connected 1280x800+1280+0 (normal left inverted right x axis y axis) 325mm x 203mm' \
    'Virtual-3 connected 1280x800+2560+0 (normal left inverted right x axis y axis) 325mm x 203mm' \
    >"$tmp/extend.query"
export XRANDR_QUERY="$tmp/extend.query"
launch
mapfile -t extended < <(sort "$RECORD")
[ "${#extended[@]}" -eq 3 ] \
    || fail "extend started ${#extended[@]} bars: $(tr '\n' ' ' <"$RECORD")"
[ "${extended[0]}" = "Virtual-1" ] && [ "${extended[1]}" = "Virtual-2" ] && [ "${extended[2]}" = "Virtual-3" ] \
    || fail "extend bars were $(tr '\n' ' ' <"$RECORD")"

pkill -u "$(id -u)" -x upquick >/dev/null 2>&1 || true
sleep 0.2

# A bar exports MONITOR for its own screen. A theme restart inherits that
# value. The relaunch must still start one bar on every screen.
MONITOR=Virtual-1 launch
mapfile -t inherited < <(sort "$RECORD")
[ "${#inherited[@]}" -eq 3 ] \
    || fail "inherited MONITOR started ${#inherited[@]} bars: $(tr '\n' ' ' <"$RECORD")"
[ "${inherited[0]}" = "Virtual-1" ] && [ "${inherited[1]}" = "Virtual-2" ] && [ "${inherited[2]}" = "Virtual-3" ] \
    || fail "inherited MONITOR bars were $(tr '\n' ' ' <"$RECORD")"

echo "polybar-launch-mirror: OK"

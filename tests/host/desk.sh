#!/bin/bash
# Desk places screens, remembers a mode, and numbers workspaces per screen.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

mkdir -p "$tmp/bin" "$tmp/config" "$tmp/home"
cat >"$tmp/bin/xrandr" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${XRANDR_LOG:?}"
if [ "$1" = "--query" ]; then
    printf '%s\n' 'HDMI-1 connected primary 1920x1080+0+0 (normal left inverted right x axis y axis) 510mm x 290mm'
    printf '%s\n' 'eDP-1 connected 1920x1080+1920+0 (normal left inverted right x axis y axis) 300mm x 170mm'
fi
exit 0
EOF
cat >"$tmp/bin/i3-msg" <<'EOF'
#!/bin/bash
if [ "${1:-}" = "-t" ]; then
    if [ "$2" = "get_outputs" ]; then
        printf '%s\n' '[{"name":"eDP-1","primary":false},{"name":"HDMI-1","primary":true}]'
    elif [ "$2" = "get_workspaces" ]; then
        printf '%s\n' '[{"num":1,"focused":true,"output":"HDMI-1"},{"num":11,"focused":false,"output":"eDP-1"}]'
    fi
    exit 0
fi
printf '%s\n' "$*" >>"${I3_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/xrandr" "$tmp/bin/i3-msg"

export PATH="$tmp/bin:$PATH"
export XDG_CONFIG_HOME="$tmp/config"
export HOME="$tmp/home"
export UP_DESK_PREVIEW=off
export XRANDR_LOG="$tmp/xrandr.log"
export I3_LOG="$tmp/i3.log"
cfg="$XDG_CONFIG_HOME/up"

: >"$XRANDR_LOG"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" place eDP-1 left
grep -F -- '--output eDP-1 --pos -1920x0' "$XRANDR_LOG" >/dev/null \
    || fail "left did not move eDP-1: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -F -- '--output HDMI-1 --pos 0x0' "$XRANDR_LOG" >/dev/null \
    || fail "left moved the other screen: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -F 'eDP-1 1920 1080 1920 0 0' "$cfg/desk-revert" >/dev/null \
    || fail "revert did not remember where eDP-1 started"
grep -F 'HDMI-1 1920 1080 0 0 1' "$cfg/desk-revert" >/dev/null \
    || fail "revert did not remember the primary screen"

cp "$cfg/desk-revert" "$tmp/first-revert"
bash "$ROOT/bin/up-desk" place eDP-1 right
cmp "$cfg/desk-revert" "$tmp/first-revert" \
    || fail "a second place forgot the original layout"

bash "$ROOT/bin/up-desk" keep
[ ! -e "$cfg/desk-preview" ] || fail "keep left the preview open"
[ -s "$cfg/desk-kept" ] || fail "keep did not record the preview"

bash "$ROOT/bin/up-desk" mode each
grep -qx 'each' "$cfg/desk-mode" || fail "each screen was not saved"

bash "$ROOT/bin/up-desk" count HDMI-1 -
grep -qx 'HDMI-1 9' "$cfg/desk-counts" || fail "minus did not leave 9 workspaces: $(cat "$cfg/desk-counts")"
printf 'HDMI-1 1\n' >"$cfg/desk-counts"
bash "$ROOT/bin/up-desk" count HDMI-1 -
grep -qx 'HDMI-1 1' "$cfg/desk-counts" || fail "workspace count went below 1: $(cat "$cfg/desk-counts")"

bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 1
first=$(sed -n '1p' "$I3_LOG")
second=$(sed -n '2p' "$I3_LOG")
[ "$first" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "together did not move the other screen first: $first"
[ "$second" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "together did not finish on the focused screen: $second"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" move 1
move_first=$(sed -n '1p' "$I3_LOG")
[ "$move_first" = "move container to workspace number 1" ] \
    || fail "move did not send the window to the focused screen: $move_first"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 1
each_line=$(sed -n '1p' "$I3_LOG")
[ "$each_line" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "each screen touched the wrong workspace: $(tr '\n' ' ' <"$I3_LOG")"
if grep -F 'eDP-1' "$I3_LOG" >/dev/null; then
    fail "each screen also moved the other display"
fi

bash "$ROOT/bin/up-desk" mode list
printf 'HDMI-1 2\neDP-1 2\n' >"$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 3
list_line=$(sed -n '1p' "$I3_LOG")
[ "$list_line" = "workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list did not give 3 to eDP-1: $list_line"

grep -F 'UP_DESK_PREVIEW:-12' "$ROOT/bin/up-desk" >/dev/null \
    || fail "the preview wait is not 12 seconds"

if bash "$ROOT/bin/up-desk" place --bad left >/dev/null 2>&1; then
    fail "a dash-leading output was accepted"
fi
if bash "$ROOT/bin/up-desk" mode sideways >/dev/null 2>&1; then
    fail "an unknown mode was accepted"
fi

echo "desk: OK"

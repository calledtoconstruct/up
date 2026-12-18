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
        printf '%s\n' '[{"name":"eDP-1","primary":false,"active":true},{"name":"xroot-0","primary":false,"active":false},{"name":"HDMI-1","primary":true,"active":true}]'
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

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" keep
[ ! -e "$cfg/desk-preview" ] || fail "keep left the preview open"
[ -s "$cfg/desk-kept" ] || fail "keep did not record the preview"
keep_restart=$(sed -n '1p' "$I3_LOG")
keep_other=$(sed -n '2p' "$I3_LOG")
keep_focused=$(sed -n '3p' "$I3_LOG")
[ "$keep_restart" = "restart" ] \
    || fail "keep did not reload the desktop: $(tr '\n' ' ' <"$I3_LOG")"
[ "$keep_other" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "keep did not put the other screen on its own desktop: $keep_other"
[ "$keep_focused" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "keep did not restore the focused screen: $keep_focused"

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

: >"$XRANDR_LOG"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" commit "mode list count eDP-1 3 place eDP-1 below"
grep -qx 'list' "$cfg/desk-mode" || fail "commit did not save the mode: $(cat "$cfg/desk-mode")"
grep -qx 'eDP-1 3' "$cfg/desk-counts" || fail "commit did not save the count: $(cat "$cfg/desk-counts")"
grep -F -- '--output eDP-1 --pos 0x1080' "$XRANDR_LOG" >/dev/null \
    || fail "commit did not place eDP-1 below: $(tr '\n' ' ' <"$XRANDR_LOG")"
commit_restart=$(sed -n '1p' "$I3_LOG")
commit_focus=$(sed -n '2p' "$I3_LOG")
[ "$commit_restart" = "restart" ] || fail "commit did not reload the desktop: $(tr '\n' ' ' <"$I3_LOG")"
[ "$commit_focus" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "commit did not apply the list on the focused screen: $commit_focus"
if bash "$ROOT/bin/up-desk" commit "mode sideways" >/dev/null 2>&1; then
    fail "commit accepted an unknown mode"
fi

bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry right
carry_move=$(sed -n '1p' "$I3_LOG")
carry_home=$(sed -n '2p' "$I3_LOG")
carry_there=$(sed -n '3p' "$I3_LOG")
[ "$carry_move" = "move container to workspace number 11" ] \
    || fail "together carry did not keep station 1 on the other screen: $carry_move"
[ "$carry_home" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "together carry left the home screen behind: $carry_home"
[ "$carry_there" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "together carry did not show that station on the other screen: $carry_there"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry right
each_carry=$(sed -n '1p' "$I3_LOG")
[ "$each_carry" = "move container to workspace number 11; workspace number 11; move workspace to output eDP-1" ] \
    || fail "each screen carry did not use the other screen's workspace: $each_carry"
if [ "$(wc -l <"$I3_LOG")" -ne 1 ]; then
    fail "each screen carry also moved another screen: $(tr '\n' ' ' <"$I3_LOG")"
fi

bash "$ROOT/bin/up-desk" mode list
printf 'HDMI-1 2\neDP-1 2\n' >"$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry right
list_carry=$(sed -n '1p' "$I3_LOG")
[ "$list_carry" = "move container to workspace number 3; workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list carry did not use the number that screen owns: $list_carry"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" move 3
list_move=$(sed -n '1p' "$I3_LOG")
list_show=$(sed -n '2p' "$I3_LOG")
[ "$list_move" = "move container to workspace number 3" ] \
    || fail "one list move did not send the window to workspace 3: $list_move"
[ "$list_show" = "workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list move did not follow onto eDP-1: $list_show"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" move 2
each_move=$(sed -n '1p' "$I3_LOG")
[ "$each_move" = "move container to workspace number 2" ] \
    || fail "each screen move left the focused screen: $each_move"
if grep -F 'eDP-1' "$I3_LOG" >/dev/null; then
    fail "each screen move also changed the other display"
fi

bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry above
above=$(sed -n '1p' "$I3_LOG")
[ "$above" = "move up" ] || fail "a direction with no screen did not move within the layout: $above"

if bash "$ROOT/bin/up-desk" carry sideways >/dev/null 2>&1; then
    fail "carry accepted an unknown direction"
fi

bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" seat
seat_other=$(sed -n '1p' "$I3_LOG")
seat_home=$(sed -n '2p' "$I3_LOG")
[ "$seat_other" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "together seat missed the other screen: $seat_other"
[ "$seat_home" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "together seat did not finish on the focused screen: $seat_home"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] || fail "together seat moved an extra screen"
grep -F restart "$I3_LOG" >/dev/null && fail "seat restarted i3"
[ ! -s "$XRANDR_LOG" ] || fail "seat called xrandr"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" seat
each_seat=$(sed -n '1p' "$I3_LOG")
[ "$each_seat" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "each screen seat used the shared list: $each_seat"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "each screen seat skipped the focused screen"

bash "$ROOT/bin/up-desk" mode list
printf 'HDMI-1 2\neDP-1 2\n' >"$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" seat
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list seat did not give eDP-1 its first number: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "one list seat did not give HDMI-1 workspace 1"

if bash "$ROOT/bin/up-desk" seat extra >/dev/null 2>&1; then
    fail "seat accepted an extra argument"
fi
grep -F 'exec --no-startup-id /usr/local/bin/up-desk seat' "$ROOT/configs/i3/config" >/dev/null \
    || fail "i3 does not seat screens at login"
if grep -F 'exec_always --no-startup-id /usr/local/bin/up-desk seat' "$ROOT/configs/i3/config" >/dev/null; then
    fail "a reload would jump back to the first station"
fi

rm -f "$cfg/desk-counts"
bash "$ROOT/bin/up-desk" mode together
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 12
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ] \
    || fail "together show did not move the other screen to that station: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "together show did not finish on the clicked screen: $(sed -n '2p' "$I3_LOG")"

bash "$ROOT/bin/up-desk" mode each
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 15
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 15; move workspace to output eDP-1" ] \
    || fail "each screen show ignored that screen's workspace: $(sed -n '1p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "each screen show moved another display"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 2
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "each screen show did not treat 2 as that screen's station: $(sed -n '1p' "$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 12
[ ! -s "$I3_LOG" ] || fail "each screen show placed another screen's number on HDMI-1: $(cat "$I3_LOG")"

bash "$ROOT/bin/up-desk" mode list
printf 'HDMI-1 2\neDP-1 2\n' >"$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 3
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 3; move workspace to output eDP-1" ] \
    || fail "one list show did not use the screen that owns 3: $(sed -n '1p' "$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 5
[ ! -s "$I3_LOG" ] || fail "one list show invented a workspace: $(cat "$I3_LOG")"

if bash "$ROOT/bin/up-desk" show --bad 1 >/dev/null 2>&1; then
    fail "show accepted a bad output"
fi
if bash "$ROOT/bin/up-desk" show HDMI-1 0 >/dev/null 2>&1; then
    fail "show accepted workspace 0"
fi
if bash "$ROOT/bin/up-desk" show HDMI-1 101 >/dev/null 2>&1; then
    fail "show accepted workspace 101"
fi
if bash "$ROOT/bin/up-desk" show DP-9 1 >/dev/null 2>&1; then
    fail "show accepted an output i3 does not have"
fi

echo "desk: OK"

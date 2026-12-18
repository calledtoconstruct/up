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
        focused="${I3_FOCUSED:-HDMI-1 1}"
        fout=${focused%% *}
        fnum=${focused##* }
        case "$fnum" in
            ''|*[!0-9]*) fnum=1 ;;
        esac
        if [ "$fout" = "eDP-1" ] && [ "$fnum" = "12" ]; then
            printf '%s\n' '[{"num":12,"focused":true,"visible":true,"output":"eDP-1"}]'
        else
            if [ "$fout" = "eDP-1" ]; then
                other_vis=false
            else
                other_vis=true
            fi
            printf '%s\n' "[{\"num\":${fnum},\"focused\":true,\"visible\":true,\"output\":\"${fout}\"},{\"num\":12,\"focused\":false,\"visible\":${other_vis},\"output\":\"eDP-1\"}]"
        fi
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
keep_focused=$(sed -n '2p' "$I3_LOG")
[ "$keep_restart" = "restart" ] \
    || fail "keep did not reload the desktop: $(tr '\n' ' ' <"$I3_LOG")"
[ "$keep_focused" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "keep did not restore the focused screen: $keep_focused"
if grep -F 'eDP-1' "$I3_LOG" >/dev/null; then
    fail "keep moved the other screen: $(tr '\n' ' ' <"$I3_LOG")"
fi

bash "$ROOT/bin/up-desk" count HDMI-1 -
grep -qx 'HDMI-1 9' "$cfg/desk-counts" || fail "minus did not leave 9 workspaces: $(cat "$cfg/desk-counts")"
printf 'HDMI-1 1\n' >"$cfg/desk-counts"
bash "$ROOT/bin/up-desk" count HDMI-1 -
grep -qx 'HDMI-1 1' "$cfg/desk-counts" || fail "workspace count went below 1: $(cat "$cfg/desk-counts")"

printf 'each\n' >"$cfg/desk-mode"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 2
grep -qx 'each' "$cfg/desk-mode" || fail "reading a mode rewrote the file"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ] \
    || fail "separate switch left the focused screen: $(tr '\n' ' ' <"$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "separate switch moved another screen: $(tr '\n' ' ' <"$I3_LOG")"

bash "$ROOT/bin/up-desk" mode separate
grep -qx 'separate' "$cfg/desk-mode" || fail "separate was not saved"
if bash "$ROOT/bin/up-desk" mode each >/dev/null 2>&1; then
    fail "mode each was accepted"
fi

: >"$I3_LOG"
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" move 2
[ "$(sed -n '1p' "$I3_LOG")" = "move container to workspace number 12" ] \
    || fail "separate move left the focused screen: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "separate move did not show that screen's station: $(sed -n '2p' "$I3_LOG")"
if grep -F 'HDMI-1' "$I3_LOG" >/dev/null; then
    fail "separate move also changed HDMI-1: $(tr '\n' ' ' <"$I3_LOG")"
fi

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry right
[ "$(sed -n '1p' "$I3_LOG")" = "move container to workspace number 11; workspace number 11; move workspace to output eDP-1" ] \
    || fail "separate carry did not land on workspace 1 of the neighbor: $(sed -n '1p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "separate carry sent extra commands: $(tr '\n' ' ' <"$I3_LOG")"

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
bash "$ROOT/bin/up-desk" commit "mode separate count eDP-1 3 place eDP-1 below"
grep -qx 'separate' "$cfg/desk-mode" || fail "commit did not save the mode: $(cat "$cfg/desk-mode")"
grep -qx 'eDP-1 3' "$cfg/desk-counts" || fail "commit did not save the count: $(cat "$cfg/desk-counts")"
grep -F -- '--output eDP-1 --pos 0x1080' "$XRANDR_LOG" >/dev/null \
    || fail "commit did not place eDP-1 below: $(tr '\n' ' ' <"$XRANDR_LOG")"
commit_restart=$(sed -n '1p' "$I3_LOG")
commit_focus=$(sed -n '2p' "$I3_LOG")
[ "$commit_restart" = "restart" ] || fail "commit did not reload the desktop: $(tr '\n' ' ' <"$I3_LOG")"
[ "$commit_focus" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "commit did not restore the focused screen: $commit_focus"
if grep -F 'eDP-1' "$I3_LOG" >/dev/null; then
    fail "commit moved the other screen: $(tr '\n' ' ' <"$I3_LOG")"
fi
if bash "$ROOT/bin/up-desk" commit "mode sideways" >/dev/null 2>&1; then
    fail "commit accepted an unknown mode"
fi

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry above
above=$(sed -n '1p' "$I3_LOG")
[ "$above" = "move up" ] || fail "a direction with no screen did not move within the layout: $above"

if bash "$ROOT/bin/up-desk" carry sideways >/dev/null 2>&1; then
    fail "carry accepted an unknown direction"
fi

: >"$I3_LOG"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" seat
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "separate seat missed the other screen: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "separate seat did not finish on the focused screen: $(sed -n '2p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] || fail "separate seat moved an extra screen"
grep -F restart "$I3_LOG" >/dev/null && fail "seat restarted i3"
[ ! -s "$XRANDR_LOG" ] || fail "seat called xrandr"

if bash "$ROOT/bin/up-desk" seat extra >/dev/null 2>&1; then
    fail "seat accepted an extra argument"
fi
grep -F 'exec --no-startup-id /usr/local/bin/up-desk seat' "$ROOT/configs/i3/config" >/dev/null \
    || fail "i3 does not seat screens at login"
if grep -F 'exec_always --no-startup-id /usr/local/bin/up-desk seat' "$ROOT/configs/i3/config" >/dev/null; then
    fail "a reload would jump back to the first station"
fi

rm -f "$cfg/desk-counts"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show eDP-1 2
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "separate show did not use that screen's station: $(sed -n '1p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "separate show moved another display"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 12
[ ! -s "$I3_LOG" ] || fail "separate show placed another screen's number on HDMI-1: $(cat "$I3_LOG")"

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

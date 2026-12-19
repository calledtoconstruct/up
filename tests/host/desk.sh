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
        if [ "${I3_ONE:-}" = "1" ]; then
            printf '%s\n' '[{"name":"HDMI-1","primary":true,"active":true}]'
        else
            printf '%s\n' '[{"name":"eDP-1","primary":false,"active":true},{"name":"xroot-0","primary":false,"active":false},{"name":"HDMI-1","primary":true,"active":true}]'
        fi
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
# Criteria moves every window on the source workspace. A bare move takes only
# the focused window, which these checks do not use.
if [ -n "${I3_WINDOWS:-}" ] && [ -f "$I3_WINDOWS" ]; then
    cmd="$*"
    src=""
    dest=""
    case "$cmd" in
        \[workspace=\"*\"\]\ move\ container\ to\ workspace\ number\ *)
            src=${cmd#\[workspace=\"}
            src=${src%%\"*}
            dest=${cmd##* }
            ;;
    esac
    if [ -n "$src" ] && [ -n "$dest" ]; then
        tmpw=$(mktemp)
        while read -r id num; do
            [ -n "${id:-}" ] || continue
            if [ "$num" = "$src" ]; then
                printf '%s %s\n' "$id" "$dest"
            else
                printf '%s %s\n' "$id" "$num"
            fi
        done <"$I3_WINDOWS" >"$tmpw"
        mv "$tmpw" "$I3_WINDOWS"
    fi
fi
exit 0
EOF
chmod +x "$tmp/bin/xrandr" "$tmp/bin/i3-msg"

export PATH="$tmp/bin:$PATH"
export XDG_CONFIG_HOME="$tmp/config"
export HOME="$tmp/home"
# The suite calls chord-expire itself. A live two-second waiter would
# switch workspaces after later checks have already read the log.
export UP_DESK_CHORD_TIMER=off
export UP_DESK_PREVIEW=off
export XRANDR_LOG="$tmp/xrandr.log"
export I3_LOG="$tmp/i3.log"
export I3_WINDOWS="$tmp/i3-windows"
: >"$I3_WINDOWS"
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

usage=$(bash "$ROOT/bin/up-desk" 2>&1 || true)
grep -F 'split' <<<"$usage" >/dev/null || fail "usage does not mention split"

printf 'list\n' >"$cfg/desk-mode"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 7
grep -qx 'list' "$cfg/desk-mode" || fail "reading single rewrote the mode"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 7; move workspace to output HDMI-1" ] \
    || fail "single switch did not put 7 on the screen that owns it: $(tr '\n' ' ' <"$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "single switch sent extra commands"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" move 6
[ "$(sed -n '1p' "$I3_LOG")" = "move container to workspace number 6" ] \
    || fail "single move did not take the window first: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 6; move workspace to output HDMI-1" ] \
    || fail "single move did not show 6 on its screen: $(sed -n '2p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] || fail "single move sent extra commands"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" carry right
[ "$(sed -n '1p' "$I3_LOG")" = "move container to workspace number 11; workspace number 11; move workspace to output eDP-1" ] \
    || fail "single carry did not land on the neighbor's first workspace: $(sed -n '1p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "single carry sent extra commands"

: >"$I3_LOG"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" seat
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "single seat missed the other screen: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "single seat did not finish on the focused screen: $(sed -n '2p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] || fail "single seat moved an extra screen"
grep -F restart "$I3_LOG" >/dev/null && fail "seat restarted i3"
[ ! -s "$XRANDR_LOG" ] || fail "seat called xrandr"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 7
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 7; move workspace to output HDMI-1" ] \
    || fail "single show did not follow the owner: $(sed -n '1p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "single show sent extra commands"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 10
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 10; move workspace to output HDMI-1" ] \
    || fail "single show did not open workspace 10: $(cat "$I3_LOG")"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 12
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "single show did not follow workspace 12: $(cat "$I3_LOG")"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" show HDMI-1 21
[ ! -s "$I3_LOG" ] || fail "single show placed a number past 20: $(cat "$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" split 12 8
grep -qx '12 8' "$cfg/desk-split" || fail "split was not saved: $(cat "$cfg/desk-split" 2>/dev/null || true)"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 11; move workspace to output HDMI-1" ] \
    || fail "split did not move workspace 11: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 12; move workspace to output HDMI-1" ] \
    || fail "split did not move workspace 12: $(sed -n '2p' "$I3_LOG")"
[ "$(sed -n '3p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "split did not show the focused workspace again: $(sed -n '3p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 3 ] || fail "split sent extra commands: $(tr '\n' ' ' <"$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" split 12 8
[ ! -s "$I3_LOG" ] || fail "an unchanged split talked to i3: $(cat "$I3_LOG")"
grep -qx '12 8' "$cfg/desk-split" || fail "an unchanged split rewrote the counts"

: >"$I3_LOG"
if bash "$ROOT/bin/up-desk" split 9 0 >/dev/null 2>&1; then
    fail "a monitor was left with no workspace"
fi
if bash "$ROOT/bin/up-desk" split 5 5 >/dev/null 2>&1; then
    fail "a split that does not add to 20 was saved"
fi
grep -qx '12 8' "$cfg/desk-split" || fail "a bad split changed the file: $(cat "$cfg/desk-split")"
[ ! -s "$I3_LOG" ] || fail "a bad split talked to i3: $(cat "$I3_LOG")"

: >"$I3_LOG"
I3_FOCUSED='eDP-1 14' bash "$ROOT/bin/up-desk" split 8 12
grep -qx '8 12' "$cfg/desk-split" || fail "split 8 12 was not saved: $(cat "$cfg/desk-split")"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 9; move workspace to output eDP-1" ] \
    || fail "split did not move workspace 9: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '5p' "$I3_LOG")" = "workspace number 14; move workspace to output eDP-1" ] \
    || fail "split did not show the focused workspace again: $(sed -n '5p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 5 ] || fail "split sent extra commands: $(tr '\n' ' ' <"$I3_LOG")"

rm -f "$cfg/desk-split"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 6
grep -qx 'list' "$cfg/desk-mode" || fail "reading single rewrote the mode"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 6; move workspace to output HDMI-1" ] \
    || fail "a missing split did not use the even groups: $(tr '\n' ' ' <"$I3_LOG")"
[ ! -e "$cfg/desk-split" ] || fail "the even split was written: $(cat "$cfg/desk-split")"

printf '4\n' >"$cfg/desk-split"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" switch 6
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 6; move workspace to output HDMI-1" ] \
    || fail "a short split was used: $(tr '\n' ' ' <"$I3_LOG")"
grep -qx '4' "$cfg/desk-split" || fail "a short split was rewritten: $(cat "$cfg/desk-split")"

: >"$I3_LOG"
I3_FOCUSED='eDP-1 7' bash "$ROOT/bin/up-desk" keep
[ "$(sed -n '1p' "$I3_LOG")" = "restart" ] \
    || fail "single keep did not reload: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 7; move workspace to output HDMI-1" ] \
    || fail "single keep did not use the focused number: $(sed -n '2p' "$I3_LOG")"

: >"$I3_LOG"
I3_FOCUSED='eDP-1 12' bash "$ROOT/bin/up-desk" keep
[ "$(sed -n '1p' "$I3_LOG")" = "restart" ] \
    || fail "single keep did not reload: $(cat "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "single keep did not restore workspace 12: $(tr '\n' ' ' <"$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] \
    || fail "single keep sent extra commands: $(tr '\n' ' ' <"$I3_LOG")"

bash "$ROOT/bin/up-desk" mode separate
bash "$ROOT/bin/up-desk" name 3 Mail
grep -qx '3 Mail' "$cfg/desk-names"
bash "$ROOT/bin/up-desk" mode single
grep -qx '3 Mail' "$cfg/desk-names"
bash "$ROOT/bin/up-desk" name 3
[ ! -s "$cfg/desk-names" ]
if bash "$ROOT/bin/up-desk" name 3 'Mail/Box'; then fail "a slash was saved"; fi
if bash "$ROOT/bin/up-desk" name 3 'abcdefghijklmnopqrstuvwxy'; then fail "25 characters were saved"; fi
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" name 3 Notes
[ ! -s "$I3_LOG" ]
bash "$ROOT/bin/up-desk" name 2 Mail
bash "$ROOT/bin/up-desk" name 12 Code
grep -qx '2 Mail' "$cfg/desk-names" || fail "workspace 2 lost its name: $(cat "$cfg/desk-names")"
grep -qx '12 Code' "$cfg/desk-names" || fail "workspace 12 was not saved: $(cat "$cfg/desk-names")"
grep -qx '3 Notes' "$cfg/desk-names" || fail "naming 12 rewrote workspace 3: $(cat "$cfg/desk-names")"
bash "$ROOT/bin/up-desk" name 10 Ten
grep -qx '10 Ten' "$cfg/desk-names" || fail "workspace 10 was not saved: $(cat "$cfg/desk-names")"
if bash "$ROOT/bin/up-desk" name 21 Nope >/dev/null 2>&1; then fail "workspace 21 was saved"; fi
grep -qx '12 Code' "$cfg/desk-names" || fail "a rejected name changed workspace 12: $(cat "$cfg/desk-names")"
grep -qx '10 Ten' "$cfg/desk-names" || fail "a rejected name cleared workspace 10: $(cat "$cfg/desk-names")"
bash "$ROOT/bin/up-desk" name 12
grep -qx '2 Mail' "$cfg/desk-names" || fail "clearing workspace 12 cleared workspace 2: $(cat "$cfg/desk-names")"
if grep -qx '12 Code' "$cfg/desk-names"; then fail "clearing workspace 12 left the name"; fi

window_at() {
    local id="$1" num="$2"
    grep -qx "$id $num" "$I3_WINDOWS"
}

# Both modes share workspaces 1 through 20, so a mode switch seats and leaves windows put.
printf 'separate\n' >"$cfg/desk-mode"
rm -f "$cfg/desk-split"
printf 'hdmiwin 6\nedpwin 11\n' >"$I3_WINDOWS"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" mode single
grep -qx 'single' "$cfg/desk-mode" || fail "single was not saved"
window_at hdmiwin 6 || fail "mode switch moved the HDMI window: $(tr '\n' ' ' <"$I3_WINDOWS")"
window_at edpwin 11 || fail "mode switch moved the eDP window: $(tr '\n' ' ' <"$I3_WINDOWS")"
grep -F 'workspace number 11; move workspace to output eDP-1' "$I3_LOG" >/dev/null \
    || fail "Separate to Single did not seat: $(tr '\n' ' ' <"$I3_LOG")"
grep -F 'workspace number 1; move workspace to output HDMI-1' "$I3_LOG" >/dev/null \
    || fail "Separate to Single did not seat the primary: $(tr '\n' ' ' <"$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" mode single
[ ! -s "$I3_LOG" ] || fail "the same mode moved windows: $(tr '\n' ' ' <"$I3_LOG")"
window_at edpwin 11 || fail "the same mode moved the eDP window: $(tr '\n' ' ' <"$I3_WINDOWS")"
window_at hdmiwin 6 || fail "the same mode moved the HDMI window: $(tr '\n' ' ' <"$I3_WINDOWS")"

printf 'win6 6\n' >"$I3_WINDOWS"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" mode separate
grep -qx 'separate' "$cfg/desk-mode" || fail "separate was not saved"
window_at win6 6 || fail "mode switch moved workspace 6: $(tr '\n' ' ' <"$I3_WINDOWS")"
grep -F 'workspace number 11; move workspace to output eDP-1' "$I3_LOG" >/dev/null \
    || fail "Single to Separate did not seat: $(tr '\n' ' ' <"$I3_LOG")"
grep -F 'workspace number 1; move workspace to output HDMI-1' "$I3_LOG" >/dev/null \
    || fail "Single to Separate did not seat the primary: $(tr '\n' ' ' <"$I3_LOG")"

# One monitor maps 1-9 onto 1-9.
printf 'separate\n' >"$cfg/desk-mode"
printf 'only 6\n' >"$I3_WINDOWS"
: >"$I3_LOG"
I3_ONE=1 bash "$ROOT/bin/up-desk" mode single
grep -qx 'single' "$cfg/desk-mode" || fail "one-monitor single was not saved"
[ ! -s "$I3_LOG" ] || fail "one monitor moved or seated: $(tr '\n' ' ' <"$I3_LOG")"
window_at only 6 || fail "one monitor moved a window: $(tr '\n' ' ' <"$I3_WINDOWS")"

# One monitor owns 1 through 10. Two digits while Super is held make 11 through 20
# only when that pool exists.
printf 'single\n' >"$cfg/desk-mode"
rm -f "$cfg/desk-split" "$cfg/desk-chord"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 1 switch
bash "$ROOT/bin/up-desk" chord 1 switch
bash "$ROOT/bin/up-desk" chord-commit
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 1; move workspace to output HDMI-1" ] \
    || fail "a held 1 committed 11: $(tr '\n' ' ' <"$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "a held 1 sent extra commands: $(tr '\n' ' ' <"$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 1 switch
bash "$ROOT/bin/up-desk" chord-up 1
bash "$ROOT/bin/up-desk" chord 2 switch
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "1 then 2 did not open workspace 12: $(tr '\n' ' ' <"$I3_LOG")"
bash "$ROOT/bin/up-desk" chord-commit
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "releasing Super after 12 switched again: $(tr '\n' ' ' <"$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 1 move
bash "$ROOT/bin/up-desk" chord-up 1
bash "$ROOT/bin/up-desk" chord 1 switch
[ "$(sed -n '1p' "$I3_LOG")" = "move container to workspace number 11" ] \
    || fail "shift 1 then 1 did not move to 11: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "the move did not follow to 11: $(sed -n '2p' "$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 2 switch
bash "$ROOT/bin/up-desk" chord-up 2
bash "$ROOT/bin/up-desk" chord 0 switch
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 20; move workspace to output eDP-1" ] \
    || fail "2 then 0 did not open workspace 20: $(tr '\n' ' ' <"$I3_LOG")"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 0 switch
bash "$ROOT/bin/up-desk" chord-commit
[ ! -s "$I3_LOG" ] || fail "0 alone switched: $(cat "$I3_LOG")"

printf 'separate\n' >"$cfg/desk-mode"
: >"$I3_LOG"
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord 1 switch
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord-up 1
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord-commit
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 11; move workspace to output eDP-1" ] \
    || fail "separate 1 on the second screen did not open its chip 1: $(tr '\n' ' ' <"$I3_LOG")"

: >"$I3_LOG"
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord 1 switch
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord-up 1
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord 0 switch
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 20; move workspace to output eDP-1" ] \
    || fail "separate 10 on the second screen did not open workspace 20: $(tr '\n' ' ' <"$I3_LOG")"

# Mobile sends Super+2 and never the Super key-up. When the two seconds
# pass, that digit counts on its own.
printf 'single\n' >"$cfg/desk-mode"
rm -f "$cfg/desk-split"
old=$(( $(date +%s) - 3 ))
printf 'switch\n2\ndown\n%s\n' "$old" >"$cfg/desk-chord"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord-expire "$old"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ] \
    || fail "an expired 2 did not open workspace 2: $(tr '\n' ' ' <"$I3_LOG")"
[ ! -e "$cfg/desk-chord" ] || fail "an expired chord stayed armed"

printf 'switch\n2\ndown\n%s\n' "$old" >"$cfg/desk-chord"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord-expire "$((old - 1))"
[ ! -s "$I3_LOG" ] || fail "the wrong expiry stamp switched: $(tr '\n' ' ' <"$I3_LOG")"
grep -qx 'switch' <(sed -n '1p' "$cfg/desk-chord") || fail "the wrong stamp cleared the chord"

: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 5 switch
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ] \
    || fail "a later digit dropped the expired 2: $(tr '\n' ' ' <"$I3_LOG")"
grep -qx '5' <(sed -n '2p' "$cfg/desk-chord") || fail "the digit after an expired 2 was not armed"
: >"$I3_LOG"
fresh=$(sed -n '4p' "$cfg/desk-chord")
set +e
bash "$ROOT/bin/up-desk" chord-expire "$fresh"
status=$?
set -e
[ "$status" -eq 2 ] || fail "a fresh chord expired early (status $status): $(tr '\n' ' ' <"$I3_LOG")"
[ ! -s "$I3_LOG" ] || fail "a fresh chord sent a workspace command: $(tr '\n' ' ' <"$I3_LOG")"
grep -qx '5' <(sed -n '2p' "$cfg/desk-chord") || fail "an early expiry cleared the chord"

printf 'switch\n2\ndown\n%s\n' "$old" >"$cfg/desk-chord"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 0 switch
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 2; move workspace to output HDMI-1" ] \
    || fail "an expired 2 followed by 0 became another number: $(tr '\n' ' ' <"$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 1 ] || fail "0 after an expired 2 sent extra commands: $(tr '\n' ' ' <"$I3_LOG")"
[ ! -e "$cfg/desk-chord" ] || fail "0 armed a chord after the expired digit"

printf 'move\n4\nup\n%s\n' "$old" >"$cfg/desk-chord"
: >"$I3_LOG"
bash "$ROOT/bin/up-desk" chord 3 switch
[ "$(sed -n '1p' "$I3_LOG")" = "move container to workspace number 4" ] \
    || fail "an expired move was dropped: $(sed -n '1p' "$I3_LOG")"
[ "$(sed -n '2p' "$I3_LOG")" = "workspace number 4; move workspace to output HDMI-1" ] \
    || fail "an expired move did not follow: $(sed -n '2p' "$I3_LOG")"
[ "$(wc -l <"$I3_LOG")" -eq 2 ] || fail "the next digit ran before the expired one finished: $(tr '\n' ' ' <"$I3_LOG")"
grep -qx '3' <(sed -n '2p' "$cfg/desk-chord") || fail "the digit after an expiry was not armed"

printf 'separate\n' >"$cfg/desk-mode"
printf 'switch\n2\ndown\n%s\n' "$old" >"$cfg/desk-chord"
: >"$I3_LOG"
I3_FOCUSED='eDP-1 11' bash "$ROOT/bin/up-desk" chord-expire "$old"
[ "$(sed -n '1p' "$I3_LOG")" = "workspace number 12; move workspace to output eDP-1" ] \
    || fail "an expired separate 2 did not open chip 2: $(tr '\n' ' ' <"$I3_LOG")"

sched="$tmp/chord-schedule"
: >"$sched"
printf 'single\n' >"$cfg/desk-mode"
rm -f "$cfg/desk-chord"
UP_DESK_CHORD_SCHEDULE="$sched" bash "$ROOT/bin/up-desk" chord 2 switch
UP_DESK_CHORD_SCHEDULE="$sched" bash "$ROOT/bin/up-desk" chord 2 switch
[ "$(wc -l <"$sched")" -eq 2 ] || fail "holding the digit did not keep the expiry armed: $(wc -l <"$sched")"
grep -qx "$(sed -n '4p' "$cfg/desk-chord")" "$sched" || fail "the expiry stamp does not match the chord"

echo "desk: OK"

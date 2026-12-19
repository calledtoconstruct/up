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
state="${XRANDR_STATE:-}"
if [ "$1" = "--query" ]; then
    if [ "${XRANDR_LIVE:-}" = "1" ] && [ -n "$state" ] && [ -f "$state" ]; then
        while read -r name w h x y primary on; do
            [ -n "${name:-}" ] || continue
            if [ "$on" = "1" ]; then
                sx=$x
                sy=$y
                [ "$sx" -ge 0 ] && sx="+$sx"
                [ "$sy" -ge 0 ] && sy="+$sy"
                if [ "$primary" = "1" ]; then
                    printf '%s\n' "$name connected primary ${w}x${h}${sx}${sy} (normal left inverted right x axis y axis)"
                else
                    printf '%s\n' "$name connected ${w}x${h}${sx}${sy} (normal left inverted right x axis y axis)"
                fi
            else
                printf '%s\n' "$name connected"
                printf '   %sx%s     60.00 +\n' "$w" "$h"
            fi
        done <"$state"
    else
        printf '%s\n' 'HDMI-1 connected primary 1920x1080+0+0 (normal left inverted right x axis y axis) 510mm x 290mm'
        if [ "${XRANDR_ONE:-}" = "1" ]; then
            :
        elif [ "${XRANDR_EDP_OFF:-}" = "1" ]; then
            printf '%s\n' 'eDP-1 connected'
            printf '%s\n' '   1920x1080     60.00 +'
        else
            printf '%s\n' 'eDP-1 connected 1920x1080+1920+0 (normal left inverted right x axis y axis) 300mm x 170mm'
        fi
    fi
    exit 0
fi
if [ "${XRANDR_LIVE:-}" = "1" ] && [ -n "$state" ] && [ -f "$state" ]; then
    tmpstate=$(mktemp)
    cp "$state" "$tmpstate"
    while [ "$#" -gt 0 ]; do
        if [ "$1" = "--output" ]; then
            shift
            name="${1:-}"
            shift || true
            on=""
            pos=""
            rel=""
            relname=""
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    --output) break ;;
                    --off) on=0; shift ;;
                    --auto) on=1; shift ;;
                    --pos) shift; pos="${1:-}"; shift || true ;;
                    --right-of) shift; rel=right; relname="${1:-}"; shift || true ;;
                    --same-as) shift; rel=same; relname="${1:-}"; shift || true ;;
                    --primary) shift ;;
                    *) shift ;;
                esac
            done
            if [ -n "$relname" ]; then
                ref=$(awk -v n="$relname" '$1 == n { print $2, $4, $5; exit }' "$tmpstate")
                rw=${ref%% *}
                rest=${ref#* }
                rx=${rest%% *}
                ry=${rest#* }
                if [ "$rel" = "right" ]; then
                    pos="$((rx + rw))x${ry}"
                else
                    pos="${rx}x${ry}"
                fi
            fi
            awk -v n="$name" -v on="$on" -v pos="$pos" '
                $1 == n {
                    if (on != "") $7 = on
                    if (pos != "") {
                        split(pos, a, "x")
                        $4 = a[1]
                        $5 = a[2]
                    }
                }
                { print }
            ' "$tmpstate" >"$tmpstate.next"
            mv "$tmpstate.next" "$tmpstate"
            continue
        fi
        shift
    done
    mv "$tmpstate" "$state"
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

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" disable eDP-1
# after disable, later query checks may set XRANDR_EDP_OFF=1
grep -F -- '--output eDP-1 --off' "$XRANDR_LOG" >/dev/null \
    || fail "disable did not turn eDP-1 off: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -qx 'eDP-1 e off' "$cfg/desk-cells" \
    || fail "disable did not remember eDP-1's cell: $(cat "$cfg/desk-cells")"

: >"$XRANDR_LOG"
XRANDR_EDP_OFF=1 bash "$ROOT/bin/up-desk" place eDP-1 n
grep -F -- '--output eDP-1 --auto' "$XRANDR_LOG" && fail "moving an off screen turned it on"
grep -qx 'eDP-1 n off' "$cfg/desk-cells" \
    || fail "moving an off screen did not free its old cell: $(cat "$cfg/desk-cells")"

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" revert
grep -F -- '--output eDP-1 --auto' "$XRANDR_LOG" >/dev/null \
    || fail "revert did not turn eDP-1 back on: $(tr '\n' ' ' <"$XRANDR_LOG")"

: >"$XRANDR_LOG"
if ! XRANDR_ONE=1 bash "$ROOT/bin/up-desk" disable HDMI-1; then
    fail "disabling the last screen did not exit 0"
fi
grep -F -- '--off' "$XRANDR_LOG" && fail "the last screen was turned off: $(tr '\n' ' ' <"$XRANDR_LOG")"

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" place eDP-1 nw
grep -F -- '--output eDP-1 --pos -1920x-1080' "$XRANDR_LOG" >/dev/null \
    || fail "nw did not move eDP-1: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -F -- '--output HDMI-1 --pos 0x0' "$XRANDR_LOG" >/dev/null \
    || fail "nw moved the other screen: $(tr '\n' ' ' <"$XRANDR_LOG")"

live_cells() {
    python3 -c '
import re, subprocess
query = subprocess.check_output(["xrandr", "--query"], text=True)
on = []
for line in query.splitlines():
    match = re.match(r"^(\S+) connected(?: primary)? (\d+)x(\d+)([+-]\d+)([+-]\d+)", line)
    if match:
        on.append((match.group(1), int(match.group(2)), int(match.group(3)), int(match.group(4)), int(match.group(5))))
cells = []
if on:
    minx = min(x for _, _, _, x, _ in on)
    miny = min(y for _, _, _, _, y in on)
    maxr = max(x + w for _, w, _, x, _ in on)
    maxb = max(y + h for _, _, h, _, y in on)
    bw = max(maxr - minx, 1)
    bh = max(maxb - miny, 1)
    for name, w, h, x, y in on:
        cx = x + w // 2
        cy = y + h // 2
        col = "w" if (cx - minx) * 3 < bw else ("e" if (cx - minx) * 3 >= bw * 2 else "")
        row = "n" if (cy - miny) * 3 < bh else ("s" if (cy - miny) * 3 >= bh * 2 else "")
        cells.append("%s=%s" % (name, (row + col) or "c"))
print(" ".join(cells))
'
}

# A uniquified label is not the live cell. Stored cells must match the
# cell each on screen's live center occupies, and two names must not share a cell.
live_cells_unique() {
    local live="$1" cells
    cells=$(printf '%s\n' "$live" | tr ' ' '\n' | awk -F= 'NF == 2 { print $2 }' | sort)
    [ -n "$cells" ] || fail "live cells were empty"
    [ "$(printf '%s\n' "$cells" | uniq | wc -l)" -eq "$(printf '%s\n' "$cells" | wc -l)" ] \
        || fail "two live names share a cell: $live"
}

unique_desk_cells() {
    local cells
    cells=$(awk '{ print $2 }' "$cfg/desk-cells" | sort)
    [ "$(printf '%s\n' "$cells" | uniq | wc -l)" -eq "$(printf '%s\n' "$cells" | wc -l)" ] \
        || fail "two names share a cell: $(tr '\n' ' ' <"$cfg/desk-cells")"
}

desk_matches_live() {
    local live="$1" name cell
    for name in HDMI-1 eDP-1 DP-1; do
        cell=$(awk -v n="$name" '$1 == n { print $2; exit }' "$cfg/desk-cells")
        case " $live " in
            *" ${name}="*) ;;
            *) continue ;;
        esac
        case " $live " in
            *" ${name}=${cell} "*) ;;
            *) fail "desk-cells does not match live $name=$cell: live=$live cells=$(tr '\n' ' ' <"$cfg/desk-cells")" ;;
        esac
    done
}

export XRANDR_STATE="$tmp/xrandr.state"
printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1920 1080 1920 0 0 1' >"$XRANDR_STATE"
export XRANDR_LIVE=1

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" place eDP-1 c
live=$(live_cells)
case " $live " in
    *" eDP-1=c "*) ;;
    *) fail "place c did not leave eDP-1 in cell c: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
case " $live " in
    *" HDMI-1=c "*) fail "place c put both screens in c: $live" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" disable eDP-1
unique_desk_cells
grep -qx 'HDMI-1 c on' "$cfg/desk-cells" \
    || fail "lone HDMI-1 did not take the cell that matches its geometry: $(cat "$cfg/desk-cells")"
# The off screen cannot share c with the lone on screen. Put it back in c, then enable.
bash "$ROOT/bin/up-desk" place eDP-1 c
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" enable eDP-1
live=$(live_cells)
case " $live " in
    *" eDP-1=c "*) ;;
    *) fail "enable did not return eDP-1 in cell c: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
grep -F -- '--output eDP-1 --auto --pos 0x0' "$XRANDR_LOG" && fail "enable stacked the c screen on the other layout: $(tr '\n' ' ' <"$XRANDR_LOG")"

printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1280 720 1920 0 0 1' >"$XRANDR_STATE"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" place eDP-1 n
live=$(live_cells)
case " $live " in
    *" eDP-1=n "*) ;;
    *) fail "fitting place n did not leave the 1280x720 screen in cell n: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
[ ! -e "$cfg/desk-place-error" ] || fail "a fitting place left desk-place-error: $(cat "$cfg/desk-place-error")"

printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1280 720 1920 0 0 1' >"$XRANDR_STATE"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" place HDMI-1 c
live=$(live_cells)
case " $live " in
    *" HDMI-1=c "*) ;;
    *) fail "place c did not leave the larger HDMI-1 in cell c: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells

bash "$ROOT/bin/up-desk" keep
printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1280 720 1920 0 0 1' >"$XRANDR_STATE"
bash "$ROOT/bin/up-desk" place eDP-1 e >/dev/null
bash "$ROOT/bin/up-desk" keep
before_query=$(xrandr --query)
before_cells=$(cat "$cfg/desk-cells")
: >"$XRANDR_LOG"
if bash "$ROOT/bin/up-desk" place eDP-1 c; then
    fail "unequal place c should reject when eDP-1 cannot fit in c"
fi
[ "$(xrandr --query)" = "$before_query" ] \
    || fail "rejected place changed geometry: $(xrandr --query | tr '\n' ' ')"
[ "$(cat "$cfg/desk-cells")" = "$before_cells" ] \
    || fail "rejected place changed desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
[ -s "$cfg/desk-place-error" ] || fail "rejected place did not write desk-place-error"
[ "$(wc -l <"$cfg/desk-place-error")" -eq 1 ] \
    || fail "desk-place-error is not one line: $(tr '\n' ' ' <"$cfg/desk-place-error")"
[ ! -e "$cfg/desk-revert" ] || fail "rejected place started a layout preview"
grep -F -- '--pos' "$XRANDR_LOG" && fail "rejected place wrote a position: $(tr '\n' ' ' <"$XRANDR_LOG")"

printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1280 720 1920 0 0 1' >"$XRANDR_STATE"
bash "$ROOT/bin/up-desk" keep
before_query=$(xrandr --query)
before_cells=$(cat "$cfg/desk-cells")
: >"$XRANDR_LOG"
if bash "$ROOT/bin/up-desk" commit "place eDP-1 n place eDP-1 c"; then
    fail "commit should reject when the second place cannot fit"
fi
[ "$(xrandr --query)" = "$before_query" ] \
    || fail "partial commit changed geometry: $(xrandr --query | tr '\n' ' ')"
[ "$(cat "$cfg/desk-cells")" = "$before_cells" ] \
    || fail "partial commit changed desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
[ -s "$cfg/desk-place-error" ] || fail "partial commit did not leave desk-place-error"
grep -F 'eDP-1 cannot fit in c' "$cfg/desk-place-error" >/dev/null \
    || fail "partial commit lost the rejection line: $(tr '\n' ' ' <"$cfg/desk-place-error")"

printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1920 1080 1920 0 0 1' >"$XRANDR_STATE"
bash "$ROOT/bin/up-desk" keep
printf 'HDMI-1 n on\neDP-1 s on\n' >"$cfg/desk-cells"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" role extend
live=$(live_cells)
desk_matches_live "$live"
unique_desk_cells
if grep -qx 'HDMI-1 n on' "$cfg/desk-cells" || grep -qx 'eDP-1 s on' "$cfg/desk-cells"; then
    fail "extend left stale desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
fi

printf 'HDMI-1 n on\neDP-1 s on\n' >"$cfg/desk-cells"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" role mirror HDMI-1
live=$(live_cells)
desk_matches_live "$live"
if grep -qx 'HDMI-1 n on' "$cfg/desk-cells" || grep -qx 'eDP-1 s on' "$cfg/desk-cells"; then
    fail "mirror left stale desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
fi
bash "$ROOT/bin/up-desk" keep

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" place eDP-1 n
live=$(live_cells)
case " $live " in
    *" eDP-1=n "*) ;;
    *) fail "place after a rejection did not leave eDP-1 in cell n: $live" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
[ ! -e "$cfg/desk-place-error" ] || fail "a later successful place left desk-place-error: $(cat "$cfg/desk-place-error")"

# An off screen has no geometry, so enable uses the 1920x1080 fallback.
# Beside 2560x1440 that fallback still cannot occupy unique cell c.
printf '%s\n' 'HDMI-1 2560 1440 0 0 1 1' 'eDP-1 1920 1080 2560 0 0 0' >"$XRANDR_STATE"
printf 'HDMI-1 c on\neDP-1 c off\n' >"$cfg/desk-cells"
before_cells=$(cat "$cfg/desk-cells")
: >"$XRANDR_LOG"
if bash "$ROOT/bin/up-desk" enable eDP-1; then
    fail "enable should reject when eDP-1 cannot fit in saved cell c"
fi
xrandr --query | grep -F 'eDP-1 connected 1920x1080' && fail "rejected enable turned eDP-1 on: $(xrandr --query | tr '\n' ' ')"
[ "$(cat "$cfg/desk-cells")" = "$before_cells" ] \
    || fail "rejected enable changed desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
[ -s "$cfg/desk-place-error" ] || fail "rejected enable did not write desk-place-error"
grep -F -- '--auto' "$XRANDR_LOG" && fail "rejected enable wrote --auto: $(tr '\n' ' ' <"$XRANDR_LOG")"

printf '%s\n' 'HDMI-1 2560 1440 0 0 1 1' 'eDP-1 1920 1080 2560 0 0 1' >"$XRANDR_STATE"
bash "$ROOT/bin/up-desk" keep
before_query=$(xrandr --query)
before_cells=$(cat "$cfg/desk-cells")
if bash "$ROOT/bin/up-desk" place eDP-1 c; then
    fail "unequal place c should reject beside 2560x1440"
fi
[ "$(xrandr --query)" = "$before_query" ] \
    || fail "rejected 2560 place changed geometry: $(xrandr --query | tr '\n' ' ')"
[ "$(cat "$cfg/desk-cells")" = "$before_cells" ] \
    || fail "rejected 2560 place changed desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
[ -s "$cfg/desk-place-error" ] || fail "rejected 2560 place did not write desk-place-error"

printf '%s\n' 'HDMI-1 2560 1440 0 0 1 1' 'eDP-1 1920 1080 2560 0 0 1' >"$XRANDR_STATE"
: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" place HDMI-1 c
live=$(live_cells)
case " $live " in
    *" HDMI-1=c "*) ;;
    *) fail "place c did not leave HDMI-1 in cell c beside 1920x1080: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
[ ! -e "$cfg/desk-place-error" ] || fail "fitting HDMI-1 place left desk-place-error: $(cat "$cfg/desk-place-error")"

# A larger screen beside a smaller one can miss the clicked cell on a flush
# place, while a nearby alignment still puts that screen in the cell.
assert_large_place() {
    local cell="$1" live
    printf '%s\n' 'HDMI-1 2560 1440 0 0 1 1' 'eDP-1 1280 720 2560 0 0 1' >"$XRANDR_STATE"
    bash "$ROOT/bin/up-desk" keep >/dev/null
    : >"$XRANDR_LOG"
    if ! bash "$ROOT/bin/up-desk" place HDMI-1 "$cell"; then
        fail "place HDMI-1 $cell was rejected even though a nearby alignment fits: $(tr '\n' ' ' <"$XRANDR_LOG")"
    fi
    live=$(live_cells)
    case " $live " in
        *" HDMI-1=${cell} "*) ;;
        *) fail "place HDMI-1 $cell did not leave the 2560x1440 screen in cell $cell: $live query=$(xrandr --query | tr '\n' ' ')" ;;
    esac
    live_cells_unique "$live"
    desk_matches_live "$live"
    unique_desk_cells
    [ ! -e "$cfg/desk-place-error" ] || fail "fitting HDMI-1 $cell left desk-place-error: $(cat "$cfg/desk-place-error")"
}

assert_large_place n
assert_large_place w
assert_large_place nw
assert_large_place ne
assert_large_place sw
assert_large_place e
assert_large_place s
assert_large_place se

# Enable must fit with the off screen's real size, then return that screen
# in the saved cell. A 1920x1080 fallback can sit in n while 2560x1440 does not.
bash "$ROOT/bin/up-desk" keep >/dev/null
printf '%s\n' 'HDMI-1 2560 1440 0 0 1 0' 'eDP-1 1280 720 2560 0 0 1' >"$XRANDR_STATE"
printf 'HDMI-1 n off\neDP-1 c on\n' >"$cfg/desk-cells"
: >"$XRANDR_LOG"
if ! bash "$ROOT/bin/up-desk" enable HDMI-1; then
    fail "enable HDMI-1 into n was rejected even though the real 2560x1440 size can fit: $(tr '\n' ' ' <"$XRANDR_LOG")"
fi
live=$(live_cells)
case " $live " in
    *" HDMI-1=n "*) ;;
    *) fail "enable fitted with a fallback size and returned HDMI-1 in a different cell: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
grep -F -- '--output HDMI-1 --auto' "$XRANDR_LOG" >/dev/null \
    || fail "enable did not turn HDMI-1 on: $(tr '\n' ' ' <"$XRANDR_LOG")"

# Real 1280x720 cannot occupy unique cell c beside 1920x1080. A 1920x1080
# fallback would accept that enable and then restore the smaller screen.
bash "$ROOT/bin/up-desk" keep >/dev/null
printf '%s\n' 'HDMI-1 1920 1080 0 0 1 1' 'eDP-1 1280 720 1920 0 0 0' >"$XRANDR_STATE"
printf 'HDMI-1 w on\neDP-1 c off\n' >"$cfg/desk-cells"
before_cells=$(cat "$cfg/desk-cells")
: >"$XRANDR_LOG"
if bash "$ROOT/bin/up-desk" enable eDP-1; then
    fail "enable fitted eDP-1 with a fallback size instead of the real 1280x720 size"
fi
xrandr --query | grep -F 'eDP-1 connected 1280x720' && fail "rejected real-size enable turned eDP-1 on: $(xrandr --query | tr '\n' ' ')"
[ "$(cat "$cfg/desk-cells")" = "$before_cells" ] \
    || fail "rejected real-size enable changed desk-cells: $(tr '\n' ' ' <"$cfg/desk-cells")"
[ -s "$cfg/desk-place-error" ] || fail "rejected real-size enable did not write desk-place-error"
grep -F -- '--auto' "$XRANDR_LOG" && fail "rejected real-size enable wrote --auto: $(tr '\n' ' ' <"$XRANDR_LOG")"

# HDMI-1 3840x2160 beside eDP-1 1366x768 misses the 128-pixel nearby
# search. A fitting move must use a close alignment, not the first hit
# on the far edge of the padded board.
hdmi_place_pos() {
    local line pos
    line=$(grep -F -- '--output HDMI-1 --pos' "$XRANDR_LOG" | tail -n1 || true)
    [ -n "$line" ] || fail "HDMI-1 place wrote no --pos: $(tr '\n' ' ' <"$XRANDR_LOG")"
    pos=${line#*--output HDMI-1 --pos }
    pos=${pos%% *}
    printf '%s\n' "$pos"
}

assert_close_4k_place() {
    local cell="$1" live pos x y
    printf '%s\n' 'HDMI-1 3840 2160 0 0 1 1' 'eDP-1 1366 768 3840 0 0 1' >"$XRANDR_STATE"
    bash "$ROOT/bin/up-desk" keep >/dev/null
    : >"$XRANDR_LOG"
    if ! bash "$ROOT/bin/up-desk" place HDMI-1 "$cell"; then
        fail "place HDMI-1 $cell was rejected even though a closer 4K alignment fits: $(tr '\n' ' ' <"$XRANDR_LOG")"
    fi
    live=$(live_cells)
    case " $live " in
        *" HDMI-1=${cell} "*) ;;
        *) fail "place HDMI-1 $cell did not leave the 3840x2160 screen in cell $cell: $live query=$(xrandr --query | tr '\n' ' ')" ;;
    esac
    live_cells_unique "$live"
    desk_matches_live "$live"
    unique_desk_cells
    [ ! -e "$cfg/desk-place-error" ] || fail "fitting 4K HDMI-1 $cell left desk-place-error: $(cat "$cfg/desk-place-error")"
    pos=$(hdmi_place_pos)
    x=${pos%x*}
    y=${pos##*x}
    # Far-edge search starts at x=-3840, y=-4320 for this pair. Closer
    # fits exist at 2603,-2473 for n and -555,-696 for w.
    if [ "$cell" = n ] && [ "$y" -eq -4320 ]; then
        fail "place HDMI-1 n used the far edge of the search while a closer fit exists: --pos $pos"
    fi
    if [ "$cell" = w ] && [ "$x" -eq -3840 ]; then
        fail "place HDMI-1 w used the far edge of the search while a closer fit exists: --pos $pos"
    fi
}

assert_close_4k_place n
assert_close_4k_place w

bash "$ROOT/bin/up-desk" keep >/dev/null
printf '%s\n' 'HDMI-1 3840 2160 0 0 1 0' 'eDP-1 1366 768 3840 0 0 1' >"$XRANDR_STATE"
printf 'HDMI-1 n off\neDP-1 c on\n' >"$cfg/desk-cells"
: >"$XRANDR_LOG"
if ! bash "$ROOT/bin/up-desk" enable HDMI-1; then
    fail "enable HDMI-1 into n was rejected even though the real 3840x2160 size can fit: $(tr '\n' ' ' <"$XRANDR_LOG")"
fi
live=$(live_cells)
case " $live " in
    *" HDMI-1=n "*) ;;
    *) fail "enable did not return the 3840x2160 screen in cell n: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
pos=$(grep -F -- '--output HDMI-1 --auto --pos' "$XRANDR_LOG" | tail -n1 || true)
[ -n "$pos" ] || fail "enable did not turn HDMI-1 on: $(tr '\n' ' ' <"$XRANDR_LOG")"
pos=${pos#*--output HDMI-1 --auto --pos }
pos=${pos%% *}
y=${pos##*x}
[ "$y" -ne -4320 ] || fail "enable HDMI-1 into n used the far edge of the search while a closer fit exists: --pos $pos"

# Three screens on. A fitting place must finish in a few seconds and keep
# the closest alignment that puts the moved screen in the clicked cell.
printf '%s\n' 'HDMI-1 2560 1440 0 0 1 1' 'eDP-1 400 300 2560 0 0 1' 'DP-1 400 300 2960 0 0 1' >"$XRANDR_STATE"
query=$(xrandr --query)
printf '%s\n' "$query" | grep -F 'HDMI-1 connected' >/dev/null \
    || fail "fake xrandr did not list HDMI-1 for the three-screen place: $(printf '%s' "$query" | tr '\n' ' ')"
printf '%s\n' "$query" | grep -F 'eDP-1 connected' >/dev/null \
    || fail "fake xrandr did not list eDP-1 for the three-screen place: $(printf '%s' "$query" | tr '\n' ' ')"
printf '%s\n' "$query" | grep -F 'DP-1 connected' >/dev/null \
    || fail "fake xrandr did not list DP-1 for the three-screen place: $(printf '%s' "$query" | tr '\n' ' ')"
bash "$ROOT/bin/up-desk" keep >/dev/null
: >"$XRANDR_LOG"
set +e
timeout 5 bash "$ROOT/bin/up-desk" place HDMI-1 n
place_status=$?
set -e
if [ "$place_status" -eq 124 ]; then
    fail "fitting three-screen place HDMI-1 n took more than a few seconds"
fi
if [ "$place_status" -ne 0 ]; then
    fail "fitting three-screen place HDMI-1 n was rejected: $(tr '\n' ' ' <"$XRANDR_LOG")"
fi
live=$(live_cells)
case " $live " in
    *" HDMI-1=n "*) ;;
    *) fail "three-screen place HDMI-1 n did not leave HDMI-1 in cell n: $live query=$(xrandr --query | tr '\n' ' ')" ;;
esac
live_cells_unique "$live"
desk_matches_live "$live"
unique_desk_cells
[ ! -e "$cfg/desk-place-error" ] || fail "fitting three-screen HDMI-1 n left desk-place-error: $(cat "$cfg/desk-place-error")"
pos=$(hdmi_place_pos)
x=${pos%x*}
y=${pos##*x}
# The padded-board far edge for this layout is not the closest n fit.
if [ "$y" -le -2880 ]; then
    fail "three-screen place HDMI-1 n used the far edge of the search while a closer fit exists: --pos $pos"
fi

unset XRANDR_LIVE

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" disable eDP-1
: >"$XRANDR_LOG"
XRANDR_EDP_OFF=1 bash "$ROOT/bin/up-desk" enable eDP-1
grep -F -- '--output eDP-1 --auto' "$XRANDR_LOG" >/dev/null \
    || fail "enable did not turn eDP-1 on: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -F -- '--pos 1920x0' "$XRANDR_LOG" >/dev/null \
    || fail "enable did not return eDP-1 to its cell: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -qx 'eDP-1 e on' "$cfg/desk-cells" \
    || fail "enable did not mark eDP-1 on: $(cat "$cfg/desk-cells")"

bash "$ROOT/bin/up-desk" keep
[ ! -e "$cfg/desk-revert" ] || fail "keep left the preview layout"
[ ! -e "$cfg/desk-revert-cells" ] || fail "keep left the preview cells"

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" commit "disable eDP-1"
grep -F -- '--output eDP-1 --off' "$XRANDR_LOG" >/dev/null \
    || fail "commit did not disable eDP-1: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -qx 'eDP-1 e off' "$cfg/desk-cells" \
    || fail "commit disable did not remember the cell: $(cat "$cfg/desk-cells")"

: >"$XRANDR_LOG"
XRANDR_EDP_OFF=1 bash "$ROOT/bin/up-desk" commit "enable eDP-1"
grep -F -- '--output eDP-1 --auto' "$XRANDR_LOG" >/dev/null \
    || fail "commit did not enable eDP-1: $(tr '\n' ' ' <"$XRANDR_LOG")"

: >"$XRANDR_LOG"
bash "$ROOT/bin/up-desk" commit "place eDP-1 nw"
grep -F -- '--output eDP-1 --pos -1920x-1080' "$XRANDR_LOG" >/dev/null \
    || fail "commit did not place eDP-1 at nw: $(tr '\n' ' ' <"$XRANDR_LOG")"

if bash "$ROOT/bin/up-desk" disable --bad >/dev/null 2>&1; then
    fail "disable accepted a bad name"
fi
if bash "$ROOT/bin/up-desk" enable --bad >/dev/null 2>&1; then
    fail "enable accepted a bad name"
fi
if bash "$ROOT/bin/up-desk" place eDP-1 zz >/dev/null 2>&1; then
    fail "place accepted a bad cell"
fi

usage=$(bash "$ROOT/bin/up-desk" 2>&1 || true)
grep -F 'disable' <<<"$usage" >/dev/null || fail "usage does not mention disable"
grep -F 'enable' <<<"$usage" >/dev/null || fail "usage does not mention enable"

echo "desk: OK"

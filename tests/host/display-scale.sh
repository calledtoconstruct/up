#!/bin/bash
# Display scale applies an xrandr transform. It does not open rofi.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

mkdir -p "$tmp/bin"
cat >"$tmp/bin/xrandr" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${XRANDR_LOG:?}"
if [ "$1" = "--query" ]; then
    printf '%s\n' 'eDP-1 connected 1920x1080+1920+0 (normal left inverted right x axis y axis) 300mm x 170mm'
    printf '%s\n' 'HDMI-1 connected primary 1920x1080+0+0 (normal left inverted right x axis y axis) 510mm x 290mm'
    exit 0
fi
if [ "$1" = "--listmonitors" ] || [ "$1" = "--verbose" ]; then
    printf '%s\n' 'Monitors: 1'
    printf '%s\n' ' 0: +*WRONG-1 1920/510x1080/290+0+0  WRONG-1'
    exit 0
fi
exit 0
EOF
cat >"$tmp/bin/upquick" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"${MENU_LOG:?}"
EOF
cat >"$tmp/bin/rofi" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${ROFI_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/xrandr" "$tmp/bin/upquick" "$tmp/bin/rofi"

export PATH="$tmp/bin:$PATH"
export XRANDR_LOG="$tmp/xrandr.log"
export MENU_LOG="$tmp/menu.log"
export ROFI_LOG="$tmp/rofi.log"
export UPQUICK_BIN="$tmp/bin/upquick"
export UP_ROOT="$ROOT"

: >"$XRANDR_LOG"
: >"$ROFI_LOG"
rm -f "$MENU_LOG"
bash "$ROOT/bin/up-display-scale" --125
grep -F -- '--output HDMI-1 --scale 0.8x0.8' "$XRANDR_LOG" >/dev/null \
    || fail "125% did not enlarge the primary output: $(tr '\n' ' ' <"$XRANDR_LOG")"
grep -F 'WRONG-1' "$XRANDR_LOG" >/dev/null && fail "125% used the listmonitors name"
[ ! -s "$ROFI_LOG" ] || fail "125% opened rofi"

: >"$XRANDR_LOG"
rm -f "$MENU_LOG"
bash "$ROOT/bin/up-display-scale" --1.0
grep -F -- '--output HDMI-1 --scale 1x1' "$XRANDR_LOG" >/dev/null \
    || fail "100% did not scale the primary output: $(tr '\n' ' ' <"$XRANDR_LOG")"

if bash "$ROOT/bin/up-display-scale" --150 >/dev/null 2>&1; then
    fail "150% is not a scale step"
fi

: >"$XRANDR_LOG"
rm -f "$MENU_LOG"
bash "$ROOT/bin/up-display-scale"
grep -Fx -- '--menu' "$MENU_LOG" >/dev/null || fail "no-arg display scale did not open the menu"
grep -Fx -- 'monitors' "$MENU_LOG" >/dev/null || fail "no-arg display scale was not the monitors card"
[ ! -s "$XRANDR_LOG" ] || fail "opening the card scaled the display"
[ ! -s "$ROFI_LOG" ] || fail "opening the card launched rofi"

rm -f "$MENU_LOG"
bash "$ROOT/configs/scripts/system-menu.sh" --invoke 'setup/Display scale'
grep -Fx -- '--menu' "$MENU_LOG" >/dev/null || fail "Setup display scale did not open the menu"
grep -Fx -- 'monitors' "$MENU_LOG" >/dev/null || fail "Setup display scale was not the monitors card"

echo "display-scale: OK"

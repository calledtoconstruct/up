#!/bin/bash
# switch-theme writes UpQuick's theme file and still writes polybar colors.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home/.config/up"
printf '%s\n' 'fade = true' 'blur = true' 'dim = true' 'font = "DejaVu Sans Mono"' \
    >"$tmp/home/.config/up/config"

decoy="$tmp/xdg"
mkdir -p "$decoy"
if ! env -u DISPLAY -u WAYLAND_DISPLAY \
    XDG_CONFIG_HOME="$decoy" \
    UP_ROOT="$ROOT" \
    bash "$ROOT/configs/scripts/switch-theme.sh" \
    --theme abundant-earth --no-reload --home "$tmp/home" \
    >"$tmp/log" 2>&1; then
    printf 'FAIL switch-theme exited\n'
    cat "$tmp/log"
    exit 1
fi

theme="$tmp/home/.config/upquick/theme.json"
ini="$tmp/home/.config/polybar/config.ini"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

if [ -f "$theme" ]; then
    ok "theme.json exists"
else
    bad "theme.json missing"
fi

if [ ! -e "$decoy/upquick/theme.json" ]; then
    ok "caller XDG_CONFIG_HOME does not receive the theme"
else
    bad "theme.json was written outside --home"
fi

python3 - "$theme" <<'PY'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
want = {
    "background": "#1C1812",
    "foreground": "#E8DCC8",
    "accent": "#D97706",
    "urgent": "#C2410C",
    "fontFamily": "DejaVu Sans Mono",
    "iconFontFamily": "Symbols Nerd Font",
    "fontSize": 13,
}
if data != want:
    print("FAIL theme.json %r" % data)
    sys.exit(1)
print("OK  theme.json colors and font")
PY

if grep -q '^background = #1C1812$' "$ini" && grep -q '^foreground = #E8DCC8$' "$ini"; then
    ok "polybar config.ini still receives the theme"
else
    bad "polybar config.ini was not updated"
fi

if [ "$fail" -ne 0 ]; then
    echo "upquick-theme: FAIL"
    cat "$tmp/log"
    exit 1
fi
echo "upquick-theme: OK"

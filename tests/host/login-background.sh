#!/bin/bash
# The greeter keeps the Up login still. A theme wallpaper does not replace it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

still="$ROOT/configs/backgrounds/login.jpg"
export HOME="$tmp/home"
export UP_ROOT="$ROOT"
export UP_LOGIN_BACKGROUND="$still"
mkdir -p "$HOME/.config/up"
printf '%s\n' 'fade = true' 'blur = true' 'dim = true' 'font = "DejaVu Sans Mono"' \
    >"$HOME/.config/up/config"

# shellcheck source=../../configs/scripts/theme-utils.sh
source "$ROOT/configs/scripts/theme-utils.sh"

conf="$tmp/greeter.conf"
printf '%s\n' 'background = /usr/share/backgrounds/archlinux/geowaves.png' >"$conf"
apply_login_background "$conf"
grep -F "background = $still" "$conf" >/dev/null \
    || fail "greeter background was not the Up login still"
grep -F 'geowaves' "$conf" >/dev/null && fail "greeter still names the Arch wallpaper"

printf '%s\n' 'background = /tmp/theme-wallpaper.jpg' >"$conf"
UP_GREETER_CONF="$conf" set_lightdm_background /tmp/theme-wallpaper.jpg
grep -F "background = $still" "$conf" >/dev/null \
    || fail "a theme wallpaper replaced the login still"
grep -F 'theme-wallpaper' "$conf" >/dev/null && fail "greeter followed the theme wallpaper"

main_conf="$tmp/main.conf"
theme_conf="$tmp/theme.conf"
printf '%s\n' 'background = /usr/share/backgrounds/archlinux/geowaves.png' >"$main_conf"
printf '%s\n' 'background = /usr/share/backgrounds/archlinux/geowaves.png' >"$theme_conf"
if ! env -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$HOME" \
    UP_ROOT="$ROOT" \
    UP_LOGIN_BACKGROUND="$still" \
    UP_GREETER_CONF="$main_conf" \
    UP_GREETER_THEME_CONF="$theme_conf" \
    bash "$ROOT/configs/scripts/switch-theme.sh" \
    --theme abundant-earth --no-reload --home "$HOME" >"$tmp/theme-log" 2>&1; then
    cat "$tmp/theme-log" >&2
    fail "switch-theme exited"
fi
grep -F "background = $still" "$main_conf" >/dev/null \
    || fail "switch-theme left the main greeter on another image"
grep -F "background = $still" "$theme_conf" >/dev/null \
    || fail "switch-theme left the theme greeter on another image"
if [ -f "$HOME/.config/up-background" ]; then
    session=$(tr -d '\n' <"$HOME/.config/up-background")
    [ "$session" != "$still" ] || fail "the session wallpaper was replaced by the login still"
fi

grep -F 'background = /usr/share/backgrounds/up/login.jpg' \
    "$ROOT/configs/lightdm/lightdm-gtk-greeter.conf" >/dev/null \
    || fail "shipped greeter conf does not use the Up login still"
grep -F 'background = /usr/share/backgrounds/up/login.jpg' "$ROOT/setup.sh" >/dev/null \
    || fail "setup does not install the Up login still"

python3 - "$still" <<'PY'
import sys
path = sys.argv[1]
data = open(path, "rb").read(65536)
if data[:3] != b"\xff\xd8\xff":
    sys.exit("login still is not a jpeg")
# SOF0 / SOF2 markers carry the stored size.
i = 2
width = height = 0
while i + 9 < len(data):
    if data[i] != 0xFF:
        i += 1
        continue
    marker = data[i + 1]
    if marker in (0xC0, 0xC1, 0xC2):
        height = int.from_bytes(data[i + 5:i + 7], "big")
        width = int.from_bytes(data[i + 7:i + 9], "big")
        break
    if marker == 0xD8:
        i += 2
        continue
    if marker == 0xD9 or marker == 0xDA:
        break
    size = int.from_bytes(data[i + 2:i + 4], "big")
    if size < 2:
        break
    i += 2 + size
if width < 1280 or height < 720:
    sys.exit("login still is %dx%d" % (width, height))
ratio = width / height
if abs(ratio - (16 / 9)) > 0.02:
    sys.exit("login still ratio is %.3f" % ratio)
print("OK  login still %dx%d" % (width, height))
PY

if command -v ffmpeg >/dev/null 2>&1; then
    login="$tmp/login.jpg"
    session="$tmp/session.jpg"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=c=red:s=64x64" -frames:v 1 "$login"
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=c=blue:s=64x64" -frames:v 1 "$session"
    export XDG_STATE_HOME="$tmp/state"
    export UP_CURTAIN_FRAMES=4
    export UP_CURTAIN_BLEND_FRAMES=3
    unset UP_CURTAIN_LOGIN
    env -u UP_CURTAIN_LOGIN \
        HOME="$HOME" \
        XDG_STATE_HOME="$XDG_STATE_HOME" \
        UP_ROOT="$ROOT" \
        UP_LOGIN_BACKGROUND="$login" \
        UP_CURTAIN_FRAMES=4 \
        UP_CURTAIN_BLEND_FRAMES=3 \
        bash "$ROOT/configs/scripts/session-curtain.sh" prepare "$session"
    recorded=$(tr -d '\n' <"$XDG_STATE_HOME/up/session-curtain/login-source")
    [ "$recorded" = "$login" ] || fail "curtain login source is '$recorded'"
    [ -f "$XDG_STATE_HOME/up/session-curtain/blend/frame-01.jpg" ] \
        || fail "curtain did not blend the login still into the session wallpaper"
fi

echo "login-background: OK"

#!/bin/bash
# Super+Shift+K must generate an i3 bindsym for the keybindings list.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

export UP_ROOT="$ROOT"
export HOME="$tmp"
mkdir -p "$tmp/.config/up"

# shellcheck source=../../configs/scripts/keybinding-utils.sh
source "$ROOT/configs/scripts/keybinding-utils.sh"

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

toml="$ROOT/configs/keybindings.toml"
if grep -qE '^"Super\+Shift\+K"[[:space:]]*=' "$toml"; then
    ok "Super+Shift+K present in keybindings.toml"
else
    bad "Super+Shift+K missing from keybindings.toml"
fi

if grep -E '^"Super\+Shift\+K"[[:space:]]*=' "$toml" | grep -q 'up-show-keybindings'; then
    ok "Super+Shift+K command is up-show-keybindings"
else
    bad "Super+Shift+K does not invoke up-show-keybindings"
fi

out="$tmp/keybindings.conf"
if write_i3_keybindings_file "$out"; then
    ok "generated i3 keybindings.conf"
else
    bad "write_i3_keybindings_file failed"
fi

if grep -Eq '^bindsym Mod4\+Shift\+k exec --no-startup-id .*\bup-show-keybindings\b' "$out"; then
    ok "i3 bindsym Mod4+Shift+k -> up-show-keybindings"
else
    bad "generated conf missing Mod4+Shift+k up-show-keybindings"
    if [ -f "$out" ]; then
        grep -E 'Shift\+k|show-keybindings' "$out" || true
    fi
fi

if grep -Eq '^bindsym Mod4\+Control\+b exec --no-startup-id .*/system-menu.sh --invoke setup/Bluetooth$' "$out"; then
    ok "i3 bindsym Mod4+Control+b -> bluetooth page"
else
    bad "generated conf missing Mod4+Control+b bluetooth page"
    if [ -f "$out" ]; then
        grep -E 'Control\+b|Bluetooth' "$out" || true
    fi
fi

if grep -Eq '^bindsym Mod4\+1 exec --no-startup-id /usr/local/bin/up-desk switch 1$' "$out"; then
    ok "i3 bindsym Mod4+1 -> up-desk switch 1"
else
    bad "generated conf missing Mod4+1 up-desk switch"
    if [ -f "$out" ]; then
        grep -E 'Mod4\+1|up-desk' "$out" || true
    fi
fi

if grep -Eq '^bindsym Mod4\+9 exec --no-startup-id /usr/local/bin/up-desk switch 9$' "$out"; then
    ok "i3 bindsym Mod4+9 -> up-desk switch 9"
else
    bad "generated conf missing Mod4+9 up-desk switch"
fi

if grep -Eq 'Mod4\+Shift\+0|bindsym Mod4\+0 |move 10|switch 10' "$out"; then
    bad "generated conf still has Mod4+Shift+0 or move 10"
else
    ok "Mod4+Shift+0 and move 10 are absent"
fi

if grep -Eq '^bindsym Mod4\+Shift\+Control\+Right exec --no-startup-id /usr/local/bin/up-desk carry right$' "$out"; then
    ok "i3 bindsym Mod4+Shift+Control+Right -> up-desk carry right"
else
    bad "generated conf missing Mod4+Shift+Control+Right up-desk carry"
    if [ -f "$out" ]; then
        grep -E 'Shift\+0|up-desk' "$out" || true
    fi
fi

if [ "$fail" -ne 0 ]; then
    echo "keybindings: FAIL"
    exit 1
fi
echo "keybindings: OK"

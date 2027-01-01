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

if grep -Eq '^bindsym Mod4\+e exec --no-startup-id /usr/local/bin/upquick --desk-edit$' "$out"; then
    ok "i3 bindsym Mod4+e -> upquick --desk-edit"
else
    bad "generated conf missing Mod4+e desk edit"
    if [ -f "$out" ]; then
        grep -E 'Mod4\+e|desk-edit' "$out" || true
    fi
fi

if grep -Eq '^bindsym Mod4\+1 exec --no-startup-id /usr/local/bin/up-desk chord 1 switch$' "$out"; then
    ok "i3 bindsym Mod4+1 -> up-desk chord 1 switch"
else
    bad "generated conf missing Mod4+1 up-desk chord"
    if [ -f "$out" ]; then
        grep -E 'Mod4\+1|up-desk' "$out" || true
    fi
fi

if grep -Eq '^bindsym Mod4\+9 exec --no-startup-id /usr/local/bin/up-desk chord 9 switch$' "$out"; then
    ok "i3 bindsym Mod4+9 -> up-desk chord 9 switch"
else
    bad "generated conf missing Mod4+9 up-desk chord"
fi

if grep -Eq '^bindsym Mod4\+0 exec --no-startup-id /usr/local/bin/up-desk chord 0 switch$' "$out"; then
    ok "i3 bindsym Mod4+0 -> up-desk chord 0 switch"
else
    bad "generated conf missing Mod4+0 chord digit"
fi

if grep -Eq '^bindsym --release Mod4\+1 exec --no-startup-id /usr/local/bin/up-desk chord-up 1$' "$out"; then
    ok "release Mod4+1 -> chord-up 1"
else
    bad "generated conf missing release chord-up 1"
fi

if grep -Eq '^bindsym Mod4\+Shift\+1 exec --no-startup-id /usr/local/bin/up-desk chord 1 move$' "$out"; then
    ok "i3 bindsym Mod4+Shift+1 -> up-desk chord 1 move"
else
    bad "generated conf missing Mod4+Shift+1 chord move"
fi

if grep -Eq '^bindsym --release Mod4\+Shift\+0 exec --no-startup-id /usr/local/bin/up-desk chord-up 0$' "$out"; then
    ok "release Mod4+Shift+0 -> chord-up 0"
else
    bad "generated conf missing release Shift+0 chord-up"
fi

if grep -Eq '^bindsym --release Super_L exec --no-startup-id /usr/local/bin/up-desk chord-commit$' "$out" \
    && grep -Eq '^bindsym --release Super_R exec --no-startup-id /usr/local/bin/up-desk chord-commit$' "$out"; then
    ok "releasing Super commits a one-digit chord"
else
    bad "generated conf missing Super release chord-commit"
fi

if grep -Eq 'up-desk switch |up-desk move |move 10|switch 10' "$out"; then
    bad "generated conf still switches or moves a workspace immediately"
else
    ok "workspace keys arm a chord instead of switching immediately"
fi

if grep -Eq '^bindsym Mod4\+Shift\+Control\+Right exec --no-startup-id /usr/local/bin/up-desk carry right$' "$out"; then
    ok "i3 bindsym Mod4+Shift+Control+Right -> up-desk carry right"
else
    bad "generated conf missing Mod4+Shift+Control+Right up-desk carry"
    if [ -f "$out" ]; then
        grep -E 'Shift\+0|up-desk' "$out" || true
    fi
fi

# A user override replaces Up's key, or takes it away. i3 refuses the same key twice.
mkdir -p "$tmp/.config/up"
over="$tmp/.config/up/keybindings-overrides.toml"
over_out=$(mktemp)
cat >"$over" <<'EOF'
[user_apps]
"Shift+Super+B" = { desc = "Mine", command = "thunar" }
"Super+j" = { desc = "", command = "" }
"Super+Shift+Y" = { desc = "New", command = "vlc" }
EOF
if write_i3_keybindings_file "$over_out" \
    && [ "$(grep -Eic '^bindsym (Mod4\+Shift|Shift\+Mod4)\+b ' "$over_out")" = 1 ] \
    && grep -q 'exec --no-startup-id thunar$' "$over_out" \
    && ! grep -q '^bindsym Mod4+j ' "$over_out" \
    && grep -q '^bindsym Mod4+Shift+y exec --no-startup-id vlc$' "$over_out" \
    && grep -q '^bindsym --release Mod4+1 ' "$over_out" && grep -q '^bindsym Mod4+1 ' "$over_out"; then
    ok "an override replaces, disables and adds keys"
else
    bad "an override does not replace, disable or add keys"
fi
rm -f "$over" "$over_out"

# sudo up-update sources this file while HOME is still the updater's home,
# then generates each account's bindings with that account's HOME.
rootish=$(mktemp -d)
userish=$(mktemp -d)
mkdir -p "$userish/.config/up"
cat >"$userish/.config/up/keybindings-overrides.toml" <<'EOF'
[user_apps]
"Super+Return" = { desc = "Mine", command = "thunar" }
EOF
# The functions are already sourced. Generating again must follow the new HOME.
HOME="$rootish"
home_out="$userish/keybindings.conf"
HOME="$userish" write_i3_keybindings_file "$home_out"
HOME="$tmp"
if grep -q 'exec --no-startup-id thunar$' "$home_out" \
    && ! grep -Eq '^bindsym Mod4\+Return exec --no-startup-id .*alacritty$' "$home_out"; then
    ok "an update keeps the account's keybinding overrides"
else
    bad "an update drops the account's keybinding overrides"
    if [ -f "$home_out" ]; then
        grep -E 'Mod4\+Return|thunar|Overrides' "$home_out" || true
    fi
fi
rm -rf "$rootish" "$userish"

# A line with no command is incomplete. It must not remove the stock key.
# An explicit empty command still disables it.
mkdir -p "$tmp/.config/up"
incomplete="$tmp/.config/up/keybindings-overrides.toml"
cat >"$incomplete" <<'EOF'
[basic]
"Super+Return" = { desc = "Mine" }
EOF
incomplete_out="$tmp/incomplete.conf"
if write_i3_keybindings_file "$incomplete_out" \
    && grep -Eq '^bindsym Mod4\+Return exec --no-startup-id alacritty$' "$incomplete_out"; then
    ok "an override with no command leaves the stock key"
else
    bad "an override with no command removes the stock key"
    if [ -f "$incomplete_out" ]; then
        grep -E 'Mod4\+Return' "$incomplete_out" || true
    fi
fi

cat >"$incomplete" <<'EOF'
[basic]
"Super+Return" = { desc = "Files", command = "thunar" }
"Super+w" = { desc = "", command = "" }
EOF
help_out="$tmp/help.txt"
if write_i3_keybindings_file "$incomplete_out" \
    && grep -q 'exec --no-startup-id thunar$' "$incomplete_out" \
    && ! grep -q '^bindsym Mod4+w ' "$incomplete_out" \
    && generate_help_text plain >"$help_out" \
    && grep -q 'Files' "$help_out" \
    && ! grep -q 'Open terminal' "$help_out" \
    && ! grep -q 'Close window' "$help_out"; then
    ok "help text follows a replacement and a disabled key"
else
    bad "help text still shows a replaced or disabled key"
    grep -E 'Open terminal|Files|Close window|thunar' "$help_out" || true
fi
rm -f "$incomplete" "$incomplete_out" "$help_out"

# Help has to keep the press binding when a release line uses the same key,
# and it has to keep a mode binding separate from the global key.
stock_help="$tmp/stock-help.txt"
if generate_help_text plain >"$stock_help" \
    && grep -q 'Switch to workspace 1' "$stock_help" \
    && grep -q 'Move to workspace 1' "$stock_help" \
    && grep -q 'Enter resize mode' "$stock_help" \
    && grep -q 'Exit resize mode' "$stock_help"; then
    ok "help keeps workspace keys and both resize-mode lines"
else
    bad "help drops a workspace key or a resize-mode line"
    grep -E 'workspace 1|resize mode' "$stock_help" || true
fi

# An override can spell the same chord differently from the stock file.
mkdir -p "$tmp/.config/up"
cat >"$tmp/.config/up/keybindings-overrides.toml" <<'EOF'
[launcher]
"Super+Shift+b" = { desc = "My browser", command = "thunar" }
EOF
spell_help="$tmp/spell-help.txt"
if generate_help_text plain >"$spell_help" \
    && grep -q 'My browser' "$spell_help" \
    && ! grep -q 'Open browser' "$spell_help"; then
    ok "help treats a reordered override as the same shortcut"
else
    bad "help still shows the stock shortcut after a reordered override"
    grep -E 'browser|Browser' "$spell_help" || true
fi

# A replacement with a command and no description must stay listed.
cat >"$tmp/.config/up/keybindings-overrides.toml" <<'EOF'
[basic]
"Super+Return" = { command = "thunar" }
EOF
nodesc_help="$tmp/nodesc-help.txt"
nodesc_conf="$tmp/nodesc.conf"
if write_i3_keybindings_file "$nodesc_conf" \
    && grep -q 'exec --no-startup-id thunar$' "$nodesc_conf" \
    && generate_help_text plain >"$nodesc_help" \
    && grep -q 'Super+Return' "$nodesc_help" \
    && grep -q 'thunar' "$nodesc_help" \
    && ! grep -q 'Open terminal' "$nodesc_help"; then
    ok "help still lists a replacement that has no description"
else
    bad "help hides a replacement that has no description"
    grep -E 'Super\+Return|terminal|thunar' "$nodesc_help" || true
fi
rm -f "$tmp/.config/up/keybindings-overrides.toml" "$stock_help" "$spell_help" "$nodesc_help" "$nodesc_conf"

if [ "$fail" -ne 0 ]; then
    echo "keybindings: FAIL"
    exit 1
fi
echo "keybindings: OK"

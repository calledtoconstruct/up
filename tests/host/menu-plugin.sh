#!/bin/bash
# Host-safe: interactive opens exec Up Quick. Does not launch a window.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    echo "FAIL $*" >&2
    exit 1
}

grep -F 'menu = "/usr/local/share/up/configs/scripts/system-menu.sh --page apps"' \
    "$ROOT/configs/keybindings.toml" >/dev/null \
    || fail "Super+Alt+Space does not open the menu on Apps"

cat > "$tmp/upquick" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "${MENU_LOG:?}"
EOF
chmod +x "$tmp/upquick"

mkdir -p "$tmp/addons/sample"
cat > "$tmp/addons/sample/menu.sh" <<'EOF'
addon_main_items() { printf '%s\n' "EXTRA_ITEM"; }
addon_install_items() { printf '%s\n' "EXTRA_INSTALL"; }
EOF

export UP_ROOT="$ROOT"
export UP_ADDONS_DIR="$tmp/addons"
export MENU_LOG="$tmp/menu-log"
export UPQUICK_BIN="$tmp/upquick"

rm -f "$MENU_LOG"
out=$(bash "$ROOT/configs/scripts/system-menu.sh" --addon-index)
[ ! -f "$MENU_LOG" ] || fail "addon index launched the menu"
printf '%s\n' "$out" | grep -Fx $'main\tEXTRA_ITEM' >/dev/null \
    || fail "missing Go add-on: ${out}"
printf '%s\n' "$out" | grep -Fx $'install\tEXTRA_INSTALL' >/dev/null \
    || fail "missing Install add-on: ${out}"

rm -f "$MENU_LOG"
bash "$ROOT/configs/scripts/system-menu.sh" --page apps
grep -Fx -- '--menu' "$MENU_LOG" >/dev/null || fail "Apps did not request the menu"
grep -Fx -- 'apps' "$MENU_LOG" >/dev/null || fail "Apps was not the page"

rm -f "$MENU_LOG"
bash "$ROOT/configs/scripts/system-menu.sh"
grep -Fx -- '--menu' "$MENU_LOG" >/dev/null || fail "Go did not open the menu"
grep -Fx -- 'apps' "$MENU_LOG" >/dev/null && fail "Go pinned a page"

rm -f "$MENU_LOG"
bash "$ROOT/configs/scripts/system-menu.sh" --invoke learn/Help >/dev/null 2>&1 || true
if [ -f "$MENU_LOG" ] && grep -Fx -- '--menu' "$MENU_LOG" >/dev/null; then
    fail "invoke launched the menu"
fi

rm -f "$MENU_LOG"
bash "$ROOT/configs/scripts/system-menu.sh" --invoke setup/Bluetooth
grep -Fx -- '--menu' "$MENU_LOG" >/dev/null || fail "Bluetooth did not request the menu"
grep -Fx -- 'bluetooth' "$MENU_LOG" >/dev/null || fail "Bluetooth was not the page"
grep -F 'Exec=/usr/local/bin/upquick --menu bluetooth' \
    "$ROOT/configs/local/share/applications/bluetooth-controls.desktop" >/dev/null \
    || fail "bluetooth desktop file does not open the chip"
grep -F 'system-menu.sh --invoke setup/Bluetooth' "$ROOT/configs/keybindings.toml" >/dev/null \
    || fail "Super+Control+B does not open the bluetooth chip"

echo "menu-plugin: OK"

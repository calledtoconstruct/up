#!/bin/bash
# Host-safe: the menu plugin takes interactive opens, and the apps key
# stays on the Apps page. Does not launch a real rofi window.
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

cat > "$tmp/plugin" <<'EOF'
#!/bin/bash
if [ "$#" -eq 0 ]; then
    : > "${MENU_LOG:?}"
else
    printf '%s\n' "$@" > "${MENU_LOG:?}"
fi
EOF
chmod +x "$tmp/plugin"

cat > "$tmp/rofi" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "${ROFI_LOG:?}"
EOF
chmod +x "$tmp/rofi"

mkdir -p "$tmp/addons/sample"
cat > "$tmp/addons/sample/menu.sh" <<'EOF'
addon_main_items() { printf '%s\n' "EXTRA_ITEM"; }
addon_install_items() { printf '%s\n' "EXTRA_INSTALL"; }
EOF

export UP_ROOT="$ROOT"
export UP_ADDONS_DIR="$tmp/addons"
export MENU_LOG="$tmp/plugin-log"
export ROFI_LOG="$tmp/rofi-log"

rm -f "$MENU_LOG"
out=$(UP_MENU_BIN="$tmp/plugin" bash "$ROOT/configs/scripts/system-menu.sh" --addon-index)
[ ! -f "$MENU_LOG" ] || fail "addon index launched the plugin"
printf '%s\n' "$out" | grep -Fx $'main\tEXTRA_ITEM' >/dev/null \
    || fail "missing Go add-on: ${out}"
printf '%s\n' "$out" | grep -Fx $'install\tEXTRA_INSTALL' >/dev/null \
    || fail "missing Install add-on: ${out}"

rm -f "$MENU_LOG"
UP_MENU_BIN="$tmp/plugin" bash "$ROOT/configs/scripts/system-menu.sh" --page apps
grep -Fx -- '--page' "$MENU_LOG" >/dev/null || fail "plugin did not receive --page"
grep -Fx -- 'apps' "$MENU_LOG" >/dev/null || fail "plugin was not pinned to Apps"

rm -f "$MENU_LOG"
UP_MENU_BIN="$tmp/plugin" bash "$ROOT/configs/scripts/system-menu.sh"
[ -f "$MENU_LOG" ] || fail "Go did not open the plugin"
[ ! -s "$MENU_LOG" ] || fail "Go passed arguments to the plugin"

shell=$(command -v bash)
rm -f "$ROFI_LOG"
PATH="$tmp" UP_MENU_BIN="$tmp/missing-plugin" "$shell" "$ROOT/configs/scripts/system-menu.sh" --page apps
grep -Fx -- '-show' "$ROFI_LOG" >/dev/null || fail "fallback rofi was not -show"
grep -Fx -- 'drun' "$ROFI_LOG" >/dev/null || fail "fallback was not the application launcher"

rm -f "$MENU_LOG"
PATH="$tmp" UP_MENU_BIN="$tmp/plugin" "$shell" "$ROOT/configs/scripts/system-menu.sh" --invoke learn/Help \
    >/dev/null 2>&1 || true
[ ! -f "$MENU_LOG" ] || fail "invoke launched the plugin"

echo "menu-plugin: OK"

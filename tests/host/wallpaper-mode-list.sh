#!/bin/bash
# A theme lists only the backgrounds for its own mode.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/configs/themes" \
         "$tmp/configs/backgrounds/aetherweft/dark" \
         "$tmp/configs/backgrounds/aetherweft/light"
printf 'dark\n' >"$tmp/configs/backgrounds/aetherweft/dark/001.jpg"
printf 'light\n' >"$tmp/configs/backgrounds/aetherweft/light/002.jpg"
cat >"$tmp/configs/themes/aetherweft.toml" <<'EOF'
[background]
directory = "../backgrounds/aetherweft/dark"
EOF
cat >"$tmp/configs/themes/aetherweft-light.toml" <<'EOF'
[background]
directory = "../backgrounds/aetherweft/light"
EOF

export UP_ROOT="$tmp"
# shellcheck source=../../configs/scripts/theme-utils.sh
source "$ROOT/configs/scripts/theme-utils.sh"

fail=0
dark=$(list_theme_backgrounds aetherweft)
light=$(list_theme_backgrounds aetherweft-light)
if printf '%s\n' "$dark" | grep -q '/dark/001.jpg' && ! printf '%s\n' "$dark" | grep -q '/light/'; then
    echo "OK  aetherweft lists only dark"
else
    echo "FAIL aetherweft should list only dark:"
    printf '%s\n' "$dark"
    fail=1
fi
if printf '%s\n' "$light" | grep -q '/light/002.jpg' && ! printf '%s\n' "$light" | grep -q '/dark/'; then
    echo "OK  aetherweft-light lists only light"
else
    echo "FAIL aetherweft-light should list only light:"
    printf '%s\n' "$light"
    fail=1
fi

if [ "$fail" -ne 0 ]; then
    echo "wallpaper-mode-list: FAIL"
    exit 1
fi
echo "wallpaper-mode-list: OK"

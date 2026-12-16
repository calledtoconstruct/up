#!/bin/bash
# Existing systems get the UpQuick bar from up-pkgs. A fresh install already
# has it from UP_PACKAGES, so this exits without installing again.
set -euo pipefail

echo "=== Migration 004: install upquick ==="

if command -v upquick >/dev/null 2>&1 || pacman -Q upquick >/dev/null 2>&1; then
	echo "upquick already installed"
	exit 0
fi

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"
# shellcheck source=../configs/scripts/up-pkgs.sh
source "$UP_ROOT/configs/scripts/up-pkgs.sh"
setup_up_pkgs_repo
pacman -S --noconfirm --needed upquick

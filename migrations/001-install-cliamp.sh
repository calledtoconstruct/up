#!/bin/bash
# cliamp used to be installed from the AUR. Existing systems get it from up-pkgs.
set -euo pipefail

echo "=== Migration 001: install cliamp ==="

if command -v cliamp >/dev/null 2>&1 \
	|| pacman -Q cliamp >/dev/null 2>&1 \
	|| pacman -Q cliamp-bin >/dev/null 2>&1; then
	echo "cliamp already installed"
	exit 0
fi

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"
# shellcheck source=../configs/scripts/up-pkgs.sh
source "$UP_ROOT/configs/scripts/up-pkgs.sh"
setup_up_pkgs_repo
pacman -S --noconfirm --needed cliamp

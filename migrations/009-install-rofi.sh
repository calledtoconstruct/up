#!/bin/bash
# Existing installs get rofi back so leftover pickers and dunst actions work.
set -euo pipefail

echo "=== Migration 009: install rofi ==="

if command -v rofi >/dev/null 2>&1 || pacman -Q rofi >/dev/null 2>&1; then
	echo "rofi already installed"
	exit 0
fi

pacman -S --noconfirm --needed rofi

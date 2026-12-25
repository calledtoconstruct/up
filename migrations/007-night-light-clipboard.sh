#!/bin/bash
# Existing installs get night light and clipboard history.
set -euo pipefail

echo "=== Migration 007: night light and clipboard history ==="

pacman -S --noconfirm --needed redshift clipnotify xclip

echo "night light and clipboard history installed"

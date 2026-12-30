#!/bin/bash
# An updated install must not leave the greeter wallpaper directory writable by group up.
set -euo pipefail

echo "=== Migration 010: greeter wallpaper directory ==="

if [ -d /usr/share/backgrounds/up ] && [ ! -L /usr/share/backgrounds/up ]; then
	chown root:root /usr/share/backgrounds/up
	chmod 755 /usr/share/backgrounds/up
fi

echo "Greeter wallpaper directory locked"

#!/bin/bash
# Quick Start guide for Up Linux
# Usage: up-quickstart  (via bin/up-quickstart)

set -euo pipefail

export UP_ROOT="${UP_ROOT:-/usr/local/share/up}"

show_help() {
    cat << 'EOF'
Up Linux Quick Start
====================

Essential shortcuts
  Super + Space          System menu
  Super + Alt + Space    Menu, opened on Apps
  Super + Return         Terminal (Alacritty)
  Super + Shift + B      Web browser
  Super + Shift + G      Theme switcher
  Super + Shift + K      Show keybindings
  Super + Ctrl + R       Restart i3
  Super + 1              Switch workspace. Super + 1 then Super + 0 reaches 10.
                         Release Super to commit a one-digit workspace.

First steps
  1. Connect to WiFi (if needed):
       Super + Ctrl + W   or   nmtui
  2. Open the system menu:
       Super + Space
  3. Browse keybindings:
       up-show-keybindings
  4. Change theme:
       up-switch-theme
  5. Install extra software:
       up-pkg-install

Help
  up-help                 General help topics
  up-help keybindings     Keyboard shortcuts
  up-help themes          Theme system
  up-help packages        Package installer
  up-help troubleshooting Common fixes

Updates
  Prefer:  up-update   (or System Menu → Update)
  Avoid:   raw pacman -Syu without migrations

Logs
  Install log:  /var/log/up/install.log
  Install report: /var/log/up/install-report.txt (if present)

EOF
}

if [ ! -t 1 ] && [ -n "${DISPLAY:-}" ] && command -v alacritty >/dev/null 2>&1; then
    exec alacritty --class up-quickstart -e "$UP_ROOT/configs/scripts/quickstart.sh"
fi

if [ -t 1 ]; then
    show_help | less -R
else
    show_help
fi

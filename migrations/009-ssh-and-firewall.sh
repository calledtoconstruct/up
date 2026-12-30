#!/bin/bash
# Bare-metal installs refuse SSH passwords. A cloud-init image keeps the seed's
# password choice. Port 22 opens only when sshd is on.
set -euo pipefail

echo "=== Migration 009: SSH keys and firewall ==="

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"
bash "$UP_ROOT/configs/scripts/ssh-harden.sh"
bash "$UP_ROOT/configs/scripts/setup-firewall.sh"

echo "SSH and firewall updated"

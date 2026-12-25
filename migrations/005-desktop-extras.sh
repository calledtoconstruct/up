#!/bin/bash
# Existing machines get printers, scanners, codecs, Timeshift, and fingerprint unlock.
set -euo pipefail

echo "=== Migration 005: printers, codecs, snapshots, fingerprint ==="

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"

packages=(
    cups cups-pdf cups-pk-helper avahi nss-mdns system-config-printer
    sane sane-airscan ipp-usb simple-scan
    gst-libav gst-plugin-pipewire gst-plugin-va
    gst-plugins-bad gst-plugins-base gst-plugins-good gst-plugins-ugly
    timeshift fprintd
)

pacman -S --noconfirm --needed "${packages[@]}"

if systemctl cat cups.service >/dev/null 2>&1; then
    systemctl enable cups.service
    systemctl start cups.service || true
fi
if systemctl cat avahi-daemon.service >/dev/null 2>&1; then
    systemctl enable avahi-daemon.service
    systemctl start avahi-daemon.service || true
fi

# shellcheck source=../configs/scripts/desktop-extras.sh
source "$UP_ROOT/configs/scripts/desktop-extras.sh"
setup_nss_mdns
setup_fingerprint_pam
setup_timeshift_config || true

echo "desktop extras installed"

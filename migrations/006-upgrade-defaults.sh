#!/bin/bash
# Existing installs get the current default packages, the signed up-pkgs
# repo, and the desktop extras a new install already has.
set -euo pipefail

echo "=== Migration 006: upgrade to current default packages ==="

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"
# shellcheck source=../configs/scripts/package-groups.sh
source "$UP_ROOT/configs/scripts/package-groups.sh"
# shellcheck source=../configs/scripts/up-pkgs.sh
source "$UP_ROOT/configs/scripts/up-pkgs.sh"
# shellcheck source=../configs/scripts/desktop-extras.sh
source "$UP_ROOT/configs/scripts/desktop-extras.sh"
# shellcheck source=../configs/scripts/up-upgrade-prep.sh
source "$UP_ROOT/configs/scripts/up-upgrade-prep.sh"

setup_up_pkgs_repo
# shellcheck disable=SC2086
up_clear_pending_package_conflicts $(essential_packages_for_machine) $SYSTEM_PACKAGES $SHELL_TOOLS $COSMETIC_PACKAGES $UP_PACKAGES
pacman -Syu --noconfirm

# shellcheck disable=SC2086
up_clear_unowned_package_files $(essential_packages_for_machine) $SYSTEM_PACKAGES $SHELL_TOOLS $COSMETIC_PACKAGES $UP_PACKAGES
# shellcheck disable=SC2086
pacman -S --noconfirm --needed $(essential_packages_for_machine) $SYSTEM_PACKAGES $SHELL_TOOLS $COSMETIC_PACKAGES
# shellcheck disable=SC2086
pacman -S --noconfirm --needed $UP_PACKAGES

if systemctl cat cups.service >/dev/null 2>&1; then
	systemctl enable cups.service
	systemctl start cups.service || true
fi
if systemctl cat avahi-daemon.service >/dev/null 2>&1; then
	systemctl enable avahi-daemon.service
	systemctl start avahi-daemon.service || true
fi

setup_nss_mdns
setup_fingerprint_pam
setup_timeshift_config || true

echo "default packages and hosted repo are current"

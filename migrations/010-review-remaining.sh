#!/bin/bash
# Existing installs get the private sudoers mode and the root-owned greeter config.
set -euo pipefail

echo "=== Migration 010: sudoers and greeter modes ==="

if [ -f /etc/sudoers.d/wheel ]; then
	chown root:root /etc/sudoers.d/wheel
	chmod 440 /etc/sudoers.d/wheel
fi

if [ -f /etc/lightdm/lightdm-gtk-greeter.conf ]; then
	chown root:root /etc/lightdm/lightdm-gtk-greeter.conf
	chmod 644 /etc/lightdm/lightdm-gtk-greeter.conf
fi
if [ -f /etc/lightdm/lightdm-gtk-greeter.conf.d/theme.conf ]; then
	chown root:root /etc/lightdm/lightdm-gtk-greeter.conf.d/theme.conf
	chmod 644 /etc/lightdm/lightdm-gtk-greeter.conf.d/theme.conf
fi
if [ -d /usr/share/backgrounds/up ] && [ ! -L /usr/share/backgrounds/up ]; then
	chown root:root /usr/share/backgrounds/up
	chmod 755 /usr/share/backgrounds/up
fi

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"
if [ -f "$UP_ROOT/configs/sudoers/up-greeter" ]; then
	install -m 440 "$UP_ROOT/configs/sudoers/up-greeter" /etc/sudoers.d/up-greeter
fi

echo "Sudoers and greeter modes updated"

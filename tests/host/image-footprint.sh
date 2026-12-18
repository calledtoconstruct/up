#!/bin/bash
# The desktop people see stays installed. Unused packages and the compiler
# toolchain do not. Vendor firmware stays on a laptop install and leaves
# the published virtio image.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../../configs/scripts/package-groups.sh
source "$ROOT/configs/scripts/package-groups.sh"

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

in_list() {
	local needle="$1"
	local list="$2"
	# shellcheck disable=SC2086
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

installed="$BOOTSTRAP_PACKAGES $ESSENTIAL_PACKAGES $SYSTEM_PACKAGES $SHELL_TOOLS $COSMETIC_PACKAGES $UP_PACKAGES"

for pkg in lazygit blueman playerctl lxappearance rsync pipewire-jack base-devel; do
	if in_list "$pkg" "$installed"; then
		bad "$pkg is still an install package"
	else
		ok "$pkg is not installed"
	fi
done

for pkg in firefox polybar git sudo networkmanager network-manager-applet; do
	if in_list "$pkg" "$ESSENTIAL_PACKAGES"; then
		ok "$pkg stays in the desktop"
	else
		bad "$pkg missing from ESSENTIAL_PACKAGES"
	fi
done

for pkg in pavucontrol pulsemixer bluez gpick ffmpeg python qalculate-gtk thunar \
	pipewire pipewire-alsa pipewire-pulse wireplumber; do
	if in_list "$pkg" "$SYSTEM_PACKAGES"; then
		ok "$pkg stays in the desktop"
	else
		bad "$pkg missing from SYSTEM_PACKAGES"
	fi
done

if grep -q 'base-devel' "$ROOT/configs/scripts/install-yay.sh" \
	&& grep -q 'base-devel' "$ROOT/configs/scripts/install/install-ghcup.sh"; then
	ok "yay and ghcup still install the compiler when asked"
else
	bad "the on-demand compiler install was removed"
fi

if grep -F 'audio-controls.desktop pavucontrol' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'wifi-controls.desktop nm-connection-editor' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'Exec=alacritty --class audio-controls -e pulsemixer' \
		"$ROOT/configs/local/share/applications/audio-controls.desktop" >/dev/null \
	&& grep -F 'Exec=alacritty --class wifi-controls -e nmtui' \
		"$ROOT/configs/local/share/applications/wifi-controls.desktop" >/dev/null \
	&& ! grep -F 'blueman' "$ROOT/configs/scripts/system-menu.sh" >/dev/null; then
	ok "audio and wifi keep their windows and bluetooth does not launch blueman"
else
	bad "a desktop window command changed"
fi

for pkg in noto-fonts papirus-icon-theme materia-gtk-theme archlinux-wallpaper; do
	if in_list "$pkg" "$COSMETIC_PACKAGES"; then
		ok "$pkg stays in the desktop"
	else
		bad "$pkg missing from COSMETIC_PACKAGES"
	fi
done

if in_list linux-firmware "$BOOTSTRAP_PACKAGES" && in_list git "$BOOTSTRAP_PACKAGES"; then
	ok "laptop bootstrap keeps firmware and git"
else
	bad "bootstrap dropped linux-firmware or git"
fi

boot_words=$(printf '%s\n' $BOOTSTRAP_PACKAGES | wc -w)
if [ "$boot_words" = "$BOOTSTRAP_PACKAGE_COUNT" ]; then
	ok "bootstrap package count matches the list"
else
	bad "BOOTSTRAP_PACKAGE_COUNT is $BOOTSTRAP_PACKAGE_COUNT, list has $boot_words"
fi

if grep -F 'run_pacstrap_with_progress -K /mnt $BOOTSTRAP_PACKAGES' "$ROOT/bootstrap.sh" >/dev/null; then
	ok "pacstrap uses the bootstrap list"
else
	bad "bootstrap.sh pacstrap list drifted from BOOTSTRAP_PACKAGES"
fi

seal="$ROOT/tests/vm/seal-modc.sh"
if grep -F 'pacman -Rns --noconfirm linux-firmware' "$seal" >/dev/null \
	&& grep -F 'linux-firmware-nvidia' "$seal" >/dev/null \
	&& grep -F 'linux-firmware-intel' "$seal" >/dev/null; then
	ok "cloud image removes vendor firmware"
else
	bad "seal-modc.sh still publishes vendor firmware"
fi

if [ "$fail" -ne 0 ]; then
	echo "image-footprint: FAIL"
	exit 1
fi
echo "image-footprint: OK"

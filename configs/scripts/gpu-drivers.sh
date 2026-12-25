#!/bin/bash
# Detect GPUs and install the matching Arch driver packages.
set -euo pipefail

_GPU_SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
UP_ROOT="${UP_ROOT:-$(cd "$_GPU_SCRIPT_DIR/../.." && pwd)}"
SYSROOT="${UP_GPU_SYSROOT:-}"

gpu_lspci() {
	if command -v lspci >/dev/null 2>&1; then
		lspci -nn 2>/dev/null || lspci 2>/dev/null || true
	fi
}

gpu_lines() {
	gpu_lspci | grep -iE 'VGA|3D|Display' || true
}

has_vendor() {
	local lines="$1"
	local pattern="$2"
	printf '%s\n' "$lines" | grep -qiE "$pattern"
}

nvidia_open_supported() {
	local lines="$1"
	printf '%s\n' "$lines" | grep -i nvidia | grep -qiE 'RTX|GTX 16|TU1|GA1|AD1|GB2'
}

nvidia_is_display() {
	local lines="$1"
	printf '%s\n' "$lines" | grep -i nvidia | grep -qiE 'VGA|Display'
}

gpu_driver_packages() {
	local lines pkgs
	lines=$(gpu_lines)
	pkgs="mesa"
	if has_vendor "$lines" 'Intel|8086'; then
		pkgs="$pkgs vulkan-intel"
	fi
	if has_vendor "$lines" 'AMD|1002:|\[1002'; then
		pkgs="$pkgs vulkan-radeon"
	fi
	if has_vendor "$lines" 'Virtio|1af4|Red Hat'; then
		pkgs="$pkgs vulkan-virtio"
	fi
	if has_vendor "$lines" 'NVIDIA|10de' && nvidia_open_supported "$lines"; then
		pkgs="$pkgs nvidia-open nvidia-utils nvidia-settings"
	fi
	printf '%s\n' "$pkgs"
}

gpu_remove_stock_nvidia_xorg() {
	local dest="$1"
	if [ -f "$dest/20-nvidia.conf" ] && [ -f "$UP_ROOT/configs/X11/xorg.conf.d/20-nvidia.conf" ] \
		&& cmp -s "$dest/20-nvidia.conf" "$UP_ROOT/configs/X11/xorg.conf.d/20-nvidia.conf"; then
		rm -f "$dest/20-nvidia.conf"
	fi
}

gpu_hybrid_cleanup() {
	local lines dest
	lines=$(gpu_lines)
	dest="${SYSROOT}/etc/X11/xorg.conf.d"
	# Hybrid laptops keep the Intel or AMD display driver. Forcing nvidia
	# in Xorg breaks the panel when NVIDIA is only a 3D controller.
	# This cleanup does not depend on nvidia-open or a successful package install.
	if has_vendor "$lines" 'NVIDIA|10de' && ! nvidia_is_display "$lines"; then
		gpu_remove_stock_nvidia_xorg "$dest"
	fi
}

gpu_driver_configure() {
	local lines dest
	gpu_hybrid_cleanup
	lines=$(gpu_lines)
	if ! has_vendor "$lines" 'NVIDIA|10de' || ! nvidia_open_supported "$lines"; then
		return 0
	fi
	dest="${SYSROOT}/etc/modprobe.d"
	mkdir -p "$dest"
	printf '%s\n' 'blacklist nouveau' 'options nouveau modeset=0' >"$dest/blacklist-nouveau.conf"
	if ! nvidia_is_display "$lines"; then
		return 0
	fi
	dest="${SYSROOT}/etc/X11/xorg.conf.d"
	mkdir -p "$dest"
	if [ ! -f "$dest/20-nvidia.conf" ] && [ -f "$UP_ROOT/configs/X11/xorg.conf.d/20-nvidia.conf" ]; then
		cp "$UP_ROOT/configs/X11/xorg.conf.d/20-nvidia.conf" "$dest/20-nvidia.conf"
	fi
}

gpu_driver_install() {
	local pkgs status=0
	pkgs=$(gpu_driver_packages)
	# shellcheck disable=SC2086
	pacman -S --noconfirm --needed $pkgs || status=$?
	# Blacklisting nouveau and forcing the NVIDIA Xorg driver needs the
	# NVIDIA packages. Hybrid cleanup does not.
	if [ "$status" -eq 0 ]; then
		gpu_driver_configure
	else
		gpu_hybrid_cleanup
	fi
	return "$status"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
	case "${1:-}" in
		--packages) gpu_driver_packages ;;
		--install) gpu_driver_install ;;
		--configure) gpu_driver_configure ;;
		*)
			echo "Usage: $0 --packages|--install|--configure" >&2
			exit 1
			;;
	esac
fi

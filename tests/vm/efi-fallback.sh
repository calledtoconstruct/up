#!/bin/bash
# Copy the installed GRUB EFI binary to the fallback name firmware loads
# when a new VM has empty settings. aarch64 looks for BOOTAA64.EFI.
set -euo pipefail

boot=${1:-}
arch=${2:-}
if [ -z "$boot" ] || [ -z "$arch" ]; then
	echo "usage: efi-fallback.sh BOOTDIR ARCH" >&2
	exit 1
fi

case "$arch" in
	aarch64)
		src="$boot/EFI/GRUB/grubaa64.efi"
		dst="$boot/EFI/BOOT/BOOTAA64.EFI"
		;;
	x86_64)
		src="$boot/EFI/GRUB/grubx64.efi"
		dst="$boot/EFI/BOOT/BOOTX64.EFI"
		;;
	*)
		echo "efi-fallback: no EFI fallback for $arch" >&2
		exit 1
		;;
esac

if [ ! -s "$src" ]; then
	echo "efi-fallback: missing $src" >&2
	exit 1
fi
mkdir -p "$boot/EFI/BOOT"
cp -f "$src" "$dst"
if [ ! -s "$dst" ]; then
	echo "efi-fallback: no EFI fallback boot file" >&2
	exit 1
fi

#!/bin/bash
# A 64-bit ARM install uses Arch Linux ARM's kernel, keys, and UEFI GRUB.
# The x86 bootstrap list stays on the x86 kernel.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

in_list() {
	local needle="$1"
	local list="$2"
	local p
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

arm_boot=$(
	UP_MACHINE_ARCH=aarch64 bash -c '
		source "$1/configs/scripts/package-groups.sh"
		printf "%s\n%s\n" "$BOOTSTRAP_PACKAGES" "$BOOTSTRAP_PACKAGE_COUNT"
	' _ "$ROOT"
)
arm_list=$(printf '%s\n' "$arm_boot" | sed -n '1p')
arm_count=$(printf '%s\n' "$arm_boot" | sed -n '2p')

if in_list linux-aarch64 "$arm_list"; then
	ok "aarch64 bootstrap installs linux-aarch64"
else
	bad "aarch64 bootstrap list is missing linux-aarch64: $arm_list"
fi
if in_list linux "$arm_list"; then
	bad "aarch64 bootstrap still installs the x86 kernel package"
else
	ok "aarch64 bootstrap does not install linux"
fi
if in_list archlinuxarm-keyring "$arm_list"; then
	ok "aarch64 bootstrap installs the Arch Linux ARM keyring"
else
	bad "aarch64 bootstrap list is missing archlinuxarm-keyring: $arm_list"
fi
arm_words=$(printf '%s\n' $arm_list | wc -w)
if [ "$arm_count" = 7 ] && [ "$arm_words" = 7 ]; then
	ok "aarch64 bootstrap count is 7"
else
	bad "aarch64 BOOTSTRAP_PACKAGE_COUNT is $arm_count, list has $arm_words"
fi

x86_boot=$(
	env -u UP_MACHINE_ARCH bash -c '
		source "$1/configs/scripts/package-groups.sh"
		printf "%s\n%s\n" "$BOOTSTRAP_PACKAGES" "$BOOTSTRAP_PACKAGE_COUNT"
	' _ "$ROOT"
)
x86_list=$(printf '%s\n' "$x86_boot" | sed -n '1p')
x86_count=$(printf '%s\n' "$x86_boot" | sed -n '2p')
if in_list linux "$x86_list" && ! in_list linux-aarch64 "$x86_list"; then
	ok "x86 bootstrap still installs linux"
else
	bad "x86 bootstrap list changed: $x86_list"
fi
x86_words=$(printf '%s\n' $x86_list | wc -w)
if [ "$x86_count" = "$x86_words" ]; then
	ok "x86 bootstrap count matches the list"
else
	bad "x86 BOOTSTRAP_PACKAGE_COUNT is $x86_count, list has $x86_words"
fi

setup="$ROOT/setup.sh"
if grep -q 'arm64-efi' "$setup"; then
	ok "setup installs GRUB for arm64 UEFI"
else
	bad "setup.sh does not use the arm64-efi GRUB target"
fi
if grep -q 'x86_64-efi' "$setup" && grep -q 'i386-pc' "$setup"; then
	ok "setup keeps the x86 GRUB targets"
else
	bad "setup.sh lost an x86 GRUB target"
fi
if grep -q 'up-arm-kernel' "$setup" && grep -q '95-up-arm-kernel.hook' "$setup"; then
	ok "setup installs the ARM kernel hook"
else
	bad "setup.sh does not install the ARM kernel hook"
fi
if grep -q 'pacman-key --populate archlinuxarm' "$setup"; then
	ok "setup populates the Arch Linux ARM keys"
else
	bad "setup.sh does not populate archlinuxarm"
fi
if grep -q 'No XLibre packages' "$setup"; then
	ok "setup skips XLibre when the machine is not x86"
else
	bad "setup.sh does not skip XLibre on ARM"
fi
if grep -q 'Start the installer in UEFI mode' "$setup"; then
	ok "setup refuses BIOS boot on ARM"
else
	bad "setup.sh does not refuse BIOS boot on ARM"
fi

hook="$ROOT/configs/pacman/up-arm-kernel"
if [ -x "$hook" ]; then
	tmp=$(mktemp -d)
	trap 'rm -rf "$tmp"' EXIT
	# No kernel image: the hook must leave the boot directory alone.
	if UP_BOOT_DIR="$tmp" "$hook" && [ ! -e "$tmp/vmlinuz-linux" ]; then
		ok "the kernel hook does nothing without /boot/Image"
	else
		bad "the kernel hook wrote a kernel name when Image was absent"
	fi
	printf 'arm-kernel\n' >"$tmp/Image"
	if UP_BOOT_DIR="$tmp" "$hook" && grep -qx 'arm-kernel' "$tmp/vmlinuz-linux"; then
		ok "the kernel hook names Image as vmlinuz-linux"
	else
		bad "the kernel hook did not copy Image to vmlinuz-linux"
	fi
else
	bad "configs/pacman/up-arm-kernel is missing"
fi

if [ -f "$ROOT/configs/pacman/up-arm-kernel.hook" ] \
	&& grep -q 'boot/Image' "$ROOT/configs/pacman/up-arm-kernel.hook" \
	&& grep -q '/usr/local/lib/up/arm-kernel' "$ROOT/configs/pacman/up-arm-kernel.hook"; then
	ok "the pacman hook runs after the ARM kernel is installed"
else
	bad "the ARM kernel pacman hook is missing or points at the wrong path"
fi

if [ "$fail" -ne 0 ]; then
	echo "arm64: FAIL"
	exit 1
fi
echo "arm64: OK"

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

# Ask for the x86 list explicitly. Unsetting UP_MACHINE_ARCH follows the
# host, so an aarch64 builder would see linux-aarch64 and fail this check.
fake_bin=$(mktemp -d)
cat >"$fake_bin/uname" <<'EOF'
#!/bin/bash
if [ "${1:-}" = "-m" ]; then
	echo aarch64
else
	/usr/bin/uname "$@"
fi
EOF
chmod +x "$fake_bin/uname"
x86_boot=$(
	PATH="$fake_bin:/usr/bin:/bin" UP_MACHINE_ARCH=x86_64 bash -c '
		source "$1/configs/scripts/package-groups.sh"
		printf "%s\n%s\n" "$BOOTSTRAP_PACKAGES" "$BOOTSTRAP_PACKAGE_COUNT"
	' _ "$ROOT"
)
rm -rf "$fake_bin"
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

# The Arch Linux ARM rootfs can lag the mirror. pacman -Sy without -u
# then installing git tries to pull a newer openssl and breaks curl,
# openssh, and pacman, because those still need libcrypto.so.3.
boot="$ROOT/bootstrap.sh"
prereqs() {
	# Run only the prerequisite block with a recording run_and_log.
	UP_MACHINE_ARCH=$1 bash -c '
		source "$1/configs/scripts/package-groups.sh"
		run_and_log() { echo "$*"; }
		eval "$(sed -n "/^# BEGIN prerequisites/,/^# END prerequisites/p" "$1/bootstrap.sh")"
	' _ "$ROOT"
}
if [ "$(prereqs aarch64)" = 'pacman -Syu --noconfirm --needed --quiet git gptfdisk cryptsetup dosfstools' ]; then
	ok "bootstrap upgrades the ARM installer before adding git, gptfdisk, cryptsetup, and dosfstools"
else
	bad "bootstrap installs ARM prerequisites without upgrading the installer"
fi
# Upgrading the x86 live ISO can remove the modules of its running kernel.
if [ "$(prereqs x86_64)" = 'pacman -Sy --noconfirm --needed --quiet git gptfdisk cryptsetup' ]; then
	ok "bootstrap does not upgrade the x86 live ISO"
else
	bad "bootstrap changed the x86 prerequisite install"
fi
# The Arch Linux ARM rootfs has no mkfs.fat. The x86 live ISO already ships it.
if grep -q 'dosfstools' "$boot" && grep -q 'mkfs.fat -F32' "$boot"; then
	ok "bootstrap installs dosfstools before it formats the EFI partition"
else
	bad "bootstrap formats EFI without installing dosfstools"
fi
fstab_for() {
	UP_MACHINE_ARCH=$1 bash -c '
		source "$1/configs/scripts/package-groups.sh"
		FSTAB_OUTPUT=$(printf "# /dev/vdb2\nUUID=aaaa\t/\text4\trw,relatime\t0 1\n\nUUID=BBBB-CCCC\t/boot\tvfat\trw,fmask=0022\t0 2")
		eval "$(sed -n "/^# BEGIN fstab/,/^# END fstab/p" "$1/bootstrap.sh")"
		printf "%s\n" "$FSTAB_OUTPUT"
	' _ "$ROOT"
}
# Under emulation udev can take longer than 90 seconds to publish /boot.
arm_fstab=$(fstab_for aarch64)
if printf '%s\n' "$arm_fstab" | grep -qP '^UUID=BBBB-CCCC\s+/boot\s+vfat\s+rw,fmask=0022,x-systemd.device-timeout=10min\s+0 2$' \
	&& printf '%s\n' "$arm_fstab" | grep -qP '^UUID=aaaa\s+/\s+ext4\s+rw,relatime\s+0 1$' \
	&& printf '%s\n' "$arm_fstab" | grep -qx '# /dev/vdb2'; then
	ok "aarch64 waits longer for the /boot device"
else
	bad "aarch64 fstab does not wait longer for /boot: $arm_fstab"
fi
if ! fstab_for x86_64 | grep -q 'device-timeout'; then
	ok "x86 fstab is unchanged"
else
	bad "x86 fstab changed"
fi
arm_builder="$ROOT/tests/vm/run-arm.py"
if grep -q 'pacman -Syu --needed --noconfirm arch-install-scripts' "$arm_builder" \
	&& ! grep -q 'pacman -Sy --needed --noconfirm arch-install-scripts' "$arm_builder"; then
	ok "the aarch64 builder upgrades the installer before arch-install-scripts"
else
	bad "the aarch64 builder installs arch-install-scripts without upgrading"
fi

# The disk is partitioned in bootstrap.sh. Refusing BIOS only in setup.sh
# is after the disk has already been erased.
refuse_line=$(grep -n 'Start the installer in UEFI mode' "$boot" | head -1 | cut -d: -f1 || true)
part_line=$(grep -n 'partition-standard.sh' "$boot" | head -1 | cut -d: -f1 || true)
if [ -n "$refuse_line" ] && [ -n "$part_line" ] && [ "$refuse_line" -lt "$part_line" ] \
	&& grep -q 'up_machine_arch' "$boot"; then
	ok "bootstrap refuses ARM BIOS before partitioning"
else
	bad "bootstrap does not refuse ARM BIOS before partitioning"
fi
# install.sh and the input pane wait for install_failed.txt or install_cancelled.txt.
if awk '/Start the installer in UEFI mode/,/exit 1/' "$boot" | grep -q 'install_failed.txt'; then
	ok "ARM BIOS refusal tells the installer the install failed"
else
	bad "ARM BIOS refusal exits without a failure marker"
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

# A new VM has empty firmware settings, so the sealed disk must boot the
# architecture fallback. aarch64 firmware looks for BOOTAA64.EFI, not BOOTX64.EFI.
fallback="$ROOT/tests/vm/efi-fallback.sh"
if [ -x "$fallback" ]; then
	tmp=$(mktemp -d)
	mkdir -p "$tmp/arm/EFI/GRUB" "$tmp/x86/EFI/GRUB"
	printf 'arm-grub\n' >"$tmp/arm/EFI/GRUB/grubaa64.efi"
	printf 'x86-grub\n' >"$tmp/x86/EFI/GRUB/grubx64.efi"
	if "$fallback" "$tmp/arm" aarch64 \
		&& grep -qx 'arm-grub' "$tmp/arm/EFI/BOOT/BOOTAA64.EFI" \
		&& [ ! -e "$tmp/arm/EFI/BOOT/BOOTX64.EFI" ]; then
		ok "aarch64 seal writes the ARM fallback boot file"
	else
		bad "aarch64 seal did not write EFI/BOOT/BOOTAA64.EFI"
	fi
	if "$fallback" "$tmp/x86" x86_64 \
		&& grep -qx 'x86-grub' "$tmp/x86/EFI/BOOT/BOOTX64.EFI"; then
		ok "x86 seal still writes the x86 fallback boot file"
	else
		bad "x86 seal no longer writes EFI/BOOT/BOOTX64.EFI"
	fi
	rm -rf "$tmp"
else
	bad "tests/vm/efi-fallback.sh is missing"
fi
if grep -q 'efi-fallback.sh' "$ROOT/tests/vm/seal-modc.sh" \
	&& grep -q 'uname -m' "$ROOT/tests/vm/seal-modc.sh"; then
	ok "seal installs the fallback boot file for the guest architecture"
else
	bad "seal-modc.sh still requires only the x86 fallback boot file"
fi

if [ "$fail" -ne 0 ]; then
	echo "arm64: FAIL"
	exit 1
fi
echo "arm64: OK"

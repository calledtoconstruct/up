#!/bin/bash
# A desktop install encrypts the root disk when a passphrase is set.
# The cloud image stays unencrypted so it can boot with no console.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

boot="$ROOT/bootstrap.sh"
setup="$ROOT/setup.sh"
watch="$ROOT/configs/scripts/input-watcher.sh"
unattended="$ROOT/install-unattended.sh"
helper="$ROOT/configs/scripts/disk-encrypt.sh"

if [ -f "$helper" ] && grep -q 'cryptsetup luksFormat' "$helper" \
	&& grep -q 'cryptsetup open' "$helper"; then
	ok "the disk helper formats and opens LUKS"
else
	bad "the disk helper does not set up LUKS"
fi

if grep -q 'disk-encrypt.sh' "$boot" && grep -q 'disk_passphrase' "$boot" \
	&& grep -q 'cryptsetup' "$boot"; then
	ok "bootstrap encrypts root when a passphrase is set"
else
	bad "bootstrap still formats every root disk as plain ext4"
fi

if grep -q 'disk-encrypt.sh' "$setup" && grep -q 'up_enable_encrypted_boot' "$setup" \
	&& grep -q 'encrypt' "$helper" && grep -q 'cryptdevice=' "$helper" \
	&& grep -q 'mkinitcpio' "$helper" \
	&& grep -q 'PARTUUID' "$boot" \
	&& grep -q 'PARTUUID=' "$helper"; then
	ok "setup unlocks the encrypted root at boot"
else
	bad "setup does not unlock an encrypted root at boot"
fi

if grep -q 'disk_passphrase' "$watch" && grep -q 'Encrypt the disk?' "$watch" \
	&& grep -q 'write_answer "disk_passphrase" ""' "$watch"; then
	ok "the installer lets the owner choose disk encryption"
else
	bad "the installer does not let the owner decline disk encryption"
fi

if grep -q 'disk_passphrase=$PASS' "$ROOT/install-iso.sh"; then
	bad "the ISO install encrypts the disk without asking"
elif grep -q 'disk_passphrase' "$ROOT/install-iso.sh" && grep -q -- '--encrypt' "$ROOT/install-iso.sh"; then
	ok "the ISO install encrypts only when the owner asks"
else
	bad "the ISO install does not offer a disk encryption choice"
fi

if grep -q 'answer_get disk_passphrase ""' "$unattended" \
	&& ! grep -q 'disk_passphrase=' "$ROOT/tests/vm/fixtures/uefi-virtio.conf" \
	&& grep -q 'if \[ -n "\$DISK_PASSPHRASE" \]' "$boot"; then
	ok "the automated install leaves the disk plain unless a passphrase is set"
else
	bad "the automated install can encrypt the disk with no passphrase"
fi

if grep -q 'cryptsetup' "$ROOT/configs/scripts/package-groups.sh" \
	|| grep -q 'cryptsetup' "$boot"; then
	ok "the installer can run cryptsetup"
else
	bad "cryptsetup is not available to the installer"
fi

# Arch's default initramfs uses systemd, which ignores the encrypt hook.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# shellcheck source=../../configs/scripts/disk-encrypt.sh
source "$helper"
mkinitcpio() { :; }
enable() {
	printf '%s\n' '#    HOOKS=(base systemd block sd-encrypt filesystems)' "$1" >"$tmp/hooks"
	printf 'GRUB_CMDLINE_LINUX=""\n' >"$tmp/grub"
	UP_MKINITCPIO_CONF="$tmp/hooks" UP_GRUB_DEFAULT="$tmp/grub" UP_CRYPTTAB="$tmp/crypttab" up_enable_encrypted_boot abcd-12
}
enable 'HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck)' || true
enable "$(grep '^HOOKS' "$tmp/hooks")" || true
if grep -qx 'HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)' "$tmp/hooks" \
	&& grep -qx 'GRUB_CMDLINE_LINUX="rd.luks.name=abcd-12=up-root root=/dev/mapper/up-root"' "$tmp/grub"; then
	ok "a systemd initramfs unlocks the root with sd-encrypt"
else
	bad "a systemd initramfs cannot unlock the root"
fi
enable 'HOOKS=(base udev autodetect modconf block filesystems fsck)' || true
if grep -q '^HOOKS=(.*block keyboard keymap encrypt filesystems' "$tmp/hooks" \
	&& grep -q 'cryptdevice=UUID=abcd-12:up-root' "$tmp/grub"; then
	ok "a udev initramfs unlocks the root with encrypt"
else
	bad "a udev initramfs cannot unlock the root"
fi
if enable 'HOOKS=(base systemd)' 2>/dev/null; then
	bad "an install goes on when the unlock step cannot be added"
else
	ok "an install stops when the unlock step cannot be added"
fi

if [ "$fail" -eq 0 ]; then
	echo "disk-encrypt: PASS"
else
	echo "disk-encrypt: FAIL"
	exit 1
fi

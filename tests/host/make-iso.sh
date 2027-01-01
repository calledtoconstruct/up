#!/bin/bash
# make-iso.sh works with any Arch ISO, whatever build time its name carries.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
for tool in xorriso mkfs.fat mcopy mmd python3; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "make-iso: SKIP ($tool is not installed)"
		exit 0
	fi
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL %s\n' "$*" >&2
	exit 1
}

# The parts of an Arch ISO that make-iso.sh changes, with another build time.
search="archisosearchuuid=2027-02-01-08-09-10-00"
mkdir -p "$tmp/iso/boot/syslinux"
cat >"$tmp/iso/boot/syslinux/archiso_sys-linux.cfg" <<EOF
LABEL arch
MENU LABEL Arch Linux install medium (x86_64, BIOS)
APPEND archisobasedir=arch $search
LABEL archspeech
MENU LABEL Arch Linux install medium (x86_64, BIOS) with ^speech
APPEND archisobasedir=arch $search accessibility=on
EOF
mkfs.fat -C -F 32 "$tmp/efi.img" 61440 >/dev/null
export MTOOLS_SKIP_CHECK=1
mmd -i "$tmp/efi.img" ::/loader ::/loader/entries
printf 'title    Arch Linux install medium (x86_64, UEFI)\noptions archisobasedir=arch %s\n' "$search" >"$tmp/01.conf"
printf 'title    Arch Linux install medium (x86_64, UEFI) with speech\noptions archisobasedir=arch %s accessibility=on\n' "$search" >"$tmp/02.conf"
mcopy -i "$tmp/efi.img" "$tmp/01.conf" "$tmp/02.conf" ::/loader/entries/
xorriso -as mkisofs -quiet -R -o "$tmp/arch.iso" -append_partition 2 0xef "$tmp/efi.img" "$tmp/iso" 2>/dev/null

bash "$ROOT/make-iso.sh" "$tmp/arch.iso" "$tmp/up.iso" >"$tmp/log" 2>&1 \
	|| { tail -5 "$tmp/log" >&2; fail "make-iso.sh stopped on an Arch ISO from another day"; }
xorriso -osirrox on -indev "$tmp/up.iso" -extract /boot/syslinux/archiso_sys-linux.cfg "$tmp/out.cfg" >/dev/null 2>&1
[ "$(grep -c "$search script=/run/archiso/bootmnt/up/iso-live.sh" "$tmp/out.cfg")" -eq 2 ] \
	|| fail "the BIOS menu does not start Up"
[ "$(grep -ac "$search script=/run/archiso/bootmnt/up/iso-live.sh" "$tmp/up.iso")" -eq 4 ] \
	|| fail "the UEFI menu does not start Up"
echo "make-iso: OK"

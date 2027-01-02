#!/bin/bash
# The VM runner must not boot a cached kernel that no longer matches the ISO.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

make_iso() {
	local dir=$1
	local kernel=$2
	local initrd=$3
	mkdir -p "$dir/arch/boot/x86_64"
	printf '%s' "$kernel" > "$dir/arch/boot/x86_64/vmlinuz-linux"
	printf '%s' "$initrd" > "$dir/arch/boot/x86_64/initramfs-linux.img"
	( cd "$dir" && bsdtar -cf "$dir.iso" arch/boot/x86_64/vmlinuz-linux arch/boot/x86_64/initramfs-linux.img )
}

extract() {
	local iso=$1
	local dest=$2
	python3 - "$ROOT" "$iso" "$dest" <<'PY'
import importlib.util
import sys
from pathlib import Path

root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run", root / "tests" / "vm" / "run.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
mod.extract_kernel(Path(sys.argv[2]), Path(sys.argv[3]))
PY
}

make_iso "$tmp/one" "kernel-one" "initrd-one"
make_iso "$tmp/two" "kernel-two-longer" "initrd-two-longer"

extract "$tmp/one.iso" "$tmp/boot"
if [ "$(cat "$tmp/boot/vmlinuz-linux")" = "kernel-one" ]; then
	ok "first extract stores the ISO kernel"
else
	bad "first extract stored $(cat "$tmp/boot/vmlinuz-linux" 2>/dev/null || echo missing)"
fi

extract "$tmp/two.iso" "$tmp/boot"
if [ "$(cat "$tmp/boot/vmlinuz-linux")" = "kernel-two-longer" ] \
	&& [ "$(cat "$tmp/boot/initramfs-linux.img")" = "initrd-two-longer" ]; then
	ok "a newer ISO replaces the cached kernel and initramfs"
else
	bad "cache stayed at $(cat "$tmp/boot/vmlinuz-linux" 2>/dev/null || echo missing)"
fi

before=$(sha256sum "$tmp/boot/vmlinuz-linux" "$tmp/boot/initramfs-linux.img")
extract "$tmp/two.iso" "$tmp/boot"
after=$(sha256sum "$tmp/boot/vmlinuz-linux" "$tmp/boot/initramfs-linux.img")
if [ "$before" = "$after" ]; then
	ok "a matching ISO leaves the cached kernel bytes unchanged"
else
	bad "a matching ISO changed the cached kernel"
fi

exit "$fail"

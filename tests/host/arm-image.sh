#!/bin/bash
# The aarch64 image builder makes an Arch Linux ARM UEFI disk and targets
# the second virtio disk, so the installer disk is not wiped.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

export MTOOLS_SKIP_CHECK=1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/root/boot" "$tmp/root/usr/lib/systemd/boot/efi" "$tmp/root/etc"
printf 'fake-image' > "$tmp/root/boot/Image"
printf 'fake-initrd' > "$tmp/root/boot/initramfs-linux.img"
printf 'fake-systemd-boot' > "$tmp/root/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
printf 'old-fstab\n' > "$tmp/root/etc/fstab"
( cd "$tmp/root" && bsdtar -czf "$tmp/alarm.tar.gz" boot usr etc )

if python3 - "$ROOT" "$tmp/alarm.tar.gz" "$tmp/alarm.img" "$tmp/work" <<'PY'
import importlib.util
import sys
from pathlib import Path

root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
mod.build_alarm_disk(Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4]))
PY
then
	ok "build_alarm_disk finished"
else
	bad "build_alarm_disk failed"
	exit "$fail"
fi

table=$(sfdisk -d "$tmp/alarm.img")
if printf '%s\n' "$table" | grep -q 'label: gpt' \
	&& printf '%s\n' "$table" | grep -q 'type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B' \
	&& printf '%s\n' "$table" | grep -q 'type=0FC63DAF-8483-4772-8E79-3D69D8477DE4'; then
	ok "installer disk is GPT with EFI and Linux root partitions"
else
	bad "installer disk partition table is wrong"
	printf '%s\n' "$table"
fi

part_field() {
	local type=$1
	local key=$2
	printf '%s\n' "$table" | awk -v type="$type" -v key="$key" '
		index($0, "type=" type) {
			if (match($0, key "=[ ]*[^, ]+")) {
				s = substr($0, RSTART, RLENGTH)
				sub(/^[^=]*=[ ]*/, "", s)
				print s
			}
		}'
}
root_uuid=$(part_field 0FC63DAF-8483-4772-8E79-3D69D8477DE4 uuid)
efi_start=$(part_field C12A7328-F81F-11D2-BA4B-00A0C93EC93B start)
efi_size=$(part_field C12A7328-F81F-11D2-BA4B-00A0C93EC93B size)
root_start=$(part_field 0FC63DAF-8483-4772-8E79-3D69D8477DE4 start)
root_size=$(part_field 0FC63DAF-8483-4772-8E79-3D69D8477DE4 size)

dd if="$tmp/alarm.img" of="$tmp/efi.img" bs=512 skip="$efi_start" count="$efi_size" status=none
dd if="$tmp/alarm.img" of="$tmp/root.img" bs=512 skip="$root_start" count="$root_size" status=none

mcopy_bin=$(command -v mcopy || true)
if [ -z "$mcopy_bin" ] && [ -x /home/joseph/.cache/up-vm/aarch64-tools/root/usr/bin/mcopy ]; then
	mcopy_bin=/home/joseph/.cache/up-vm/aarch64-tools/root/usr/bin/mcopy
fi
if [ -z "$mcopy_bin" ]; then
	bad "mcopy is missing"
else
	"$mcopy_bin" -i "$tmp/efi.img" ::/EFI/BOOT/BOOTAA64.EFI "$tmp/bootaa64.efi"
	"$mcopy_bin" -i "$tmp/efi.img" ::/Image "$tmp/Image"
	"$mcopy_bin" -i "$tmp/efi.img" ::/initramfs-linux.img "$tmp/initramfs"
	"$mcopy_bin" -i "$tmp/efi.img" ::/loader/entries/alarm.conf "$tmp/alarm.conf"
	if [ "$(cat "$tmp/bootaa64.efi")" = "fake-systemd-boot" ] \
		&& [ "$(cat "$tmp/Image")" = "fake-image" ] \
		&& [ "$(cat "$tmp/initramfs")" = "fake-initrd" ]; then
		ok "EFI partition has the bootloader, kernel, and initramfs"
	else
		bad "EFI partition is missing a boot file"
	fi
	# udev creates /dev/disk/by-partuuid from the lowercase GPT UUID.
	# An uppercase PARTUUID never appears, and the initramfs drops to emergency mode.
	root_uuid_lower=$(printf '%s' "$root_uuid" | tr 'A-F' 'a-f')
	efi_uuid=$(part_field C12A7328-F81F-11D2-BA4B-00A0C93EC93B uuid)
	efi_uuid_lower=$(printf '%s' "$efi_uuid" | tr 'A-F' 'a-f')
	if grep -q "root=PARTUUID=$root_uuid_lower" "$tmp/alarm.conf" \
		&& ! grep -q "root=PARTUUID=$root_uuid" "$tmp/alarm.conf" \
		&& grep -q 'console=ttyAMA0' "$tmp/alarm.conf"; then
		ok "loader entry boots the lowercase root PARTUUID on ttyAMA0"
	else
		bad "loader entry is wrong: $(cat "$tmp/alarm.conf" 2>/dev/null || echo missing)"
	fi
	fstab=$(debugfs -R 'cat /etc/fstab' "$tmp/root.img" 2>/dev/null || true)
	if printf '%s\n' "$fstab" | grep -q "PARTUUID=$root_uuid_lower / " \
		&& printf '%s\n' "$fstab" | grep -q "PARTUUID=$efi_uuid_lower /boot/efi " \
		&& ! printf '%s\n' "$fstab" | grep -q "PARTUUID=$root_uuid" \
		&& ! printf '%s\n' "$fstab" | grep -q "PARTUUID=$efi_uuid"; then
		ok "installer fstab uses the lowercase PARTUUIDs udev creates"
	else
		bad "installer fstab PARTUUID case is wrong: ${fstab:-missing}"
	fi
	# udev can publish the EFI PARTUUID after the default 90s device timeout.
	# That wait dropped the aarch64 installer into emergency mode.
	if printf '%s\n' "$fstab" | grep -q "PARTUUID=$efi_uuid_lower /boot/efi vfat rw,x-systemd.device-timeout=5min "; then
		ok "installer fstab waits five minutes for the EFI PARTUUID"
	else
		bad "installer fstab EFI timeout is too short: ${fstab:-missing}"
	fi
fi

owner=$(debugfs -R 'stat /etc/fstab' "$tmp/root.img" 2>/dev/null | awk '/User:/ {print $2}')
if [ "$owner" = "0" ]; then
	ok "root filesystem files are owned by uid 0"
else
	bad "root /etc/fstab owner is ${owner:-missing}"
fi

answers="$ROOT/tests/vm/fixtures/uefi-virtio-arm.conf"
if grep -qx 'disk=/dev/vdb' "$answers" && ! grep -qx 'disk=auto' "$answers"; then
	ok "ARM answers install onto /dev/vdb"
else
	bad "ARM answers do not pin the install disk to /dev/vdb"
fi

output=$(python3 "$ROOT/tests/vm/run-arm.py" --print-output || true)
case "$output" in
	*up-0.6.10-aarch64.qcow2) ok "ARM image output is the aarch64 qcow2" ;;
	*) bad "ARM image output is $output" ;;
esac

install_cmd=$(python3 "$ROOT/tests/vm/run-arm.py" --print-install-command || true)
if printf '%s\n' "$install_cmd" | grep -q 'UP_ALLOW_UNATTENDED=1' \
	&& printf '%s\n' "$install_cmd" | grep -q -- '--disk /dev/vdb'; then
	ok "ARM install command allows the guest install and targets /dev/vdb"
else
	bad "ARM install command is $install_cmd"
fi

good_log=$'UNATTENDED_INSTALL_OK\nSUITE_OK smoke\nSUITE_OK appearance\nSUITE_OK apps\nNO_TEST_RESIDUE\nSEAL_MODC_OK\n'
printf 'small' > "$tmp/small.qcow2"
truncate -s 2147483648 "$tmp/big.qcow2"
if python3 - "$ROOT" "$good_log" "$tmp/small.qcow2" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
raise SystemExit(0 if mod.image_ready(sys.argv[2], Path(sys.argv[3])) else 1)
PY
then
	ok "a sealed image under 2 GiB is ready to ship"
else
	bad "image_ready rejected a passing image"
fi

missing_seal=${good_log/SEAL_MODC_OK/}
if python3 - "$ROOT" "$missing_seal" "$tmp/small.qcow2" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
raise SystemExit(0 if mod.image_ready(sys.argv[2], Path(sys.argv[3])) else 1)
PY
then
	bad "image_ready accepted a log without SEAL_MODC_OK"
else
	ok "image_ready rejects a log without SEAL_MODC_OK"
fi

if python3 - "$ROOT" "$good_log" "$tmp/big.qcow2" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
raise SystemExit(0 if mod.image_ready(sys.argv[2], Path(sys.argv[3])) else 1)
PY
then
	bad "image_ready accepted a 2 GiB image"
else
	ok "image_ready rejects an image that is not under 2 GiB"
fi

if UP_AARCH64_CODE=/no/such/up-aarch64-firmware UP_AARCH64_VARS=/no/such/up-aarch64-vars \
	python3 "$ROOT/tests/vm/run-arm.py" --check-tools >"$tmp/tools.out" 2>"$tmp/tools.err"; then
	bad "missing firmware did not stop the ARM builder"
else
	if grep -qi firmware "$tmp/tools.err" "$tmp/tools.out"; then
		ok "missing aarch64 firmware stops the build"
	else
		bad "missing firmware error did not mention firmware: $(cat "$tmp/tools.err" "$tmp/tools.out")"
	fi
fi

if grep -q 'There is no ARM Up ISO' "$ROOT/docs/INSTALL.md" \
	&& grep -q 'aarch64.qcow2' "$ROOT/docs/INSTALL.md"; then
	ok "install docs keep the ARM ISO note and name the aarch64 image"
else
	bad "install docs do not name the aarch64 image"
fi

if grep -q 'run-arm.py --modc-template' "$ROOT/tests/vm/README.md"; then
	ok "VM README documents the aarch64 image build"
else
	bad "VM README does not document run-arm.py --modc-template"
fi

cache=$(HOME=/tmp/up-arm-temp-home python3 - "$ROOT" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print(mod.cache_root())
PY
) || true
if [ ! -d /home/joseph/.cache/up-vm ]; then
	echo "SKIP no local Up VM cache on this host"
elif [ "$cache" = "/home/joseph/.cache/up-vm" ]; then
	ok "a temporary HOME still uses the Up VM cache"
else
	bad "VM cache resolved to $cache"
fi

qemu_args=$(python3 - "$ROOT" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
args = mod.qemu_args(
    qemu=Path("/usr/bin/qemu-system-aarch64"),
    ram_mb=1024,
    cpus=1,
    disks=[Path("/tmp/up-arm-disk.qcow2")],
    code=Path("/tmp/QEMU_EFI.fd"),
    variables=Path("/tmp/QEMU_VARS.fd"),
    ssh_port=2222,
    work=Path("/tmp/up-arm-work"),
    display="ramfb",
)
print(" ".join(args))
PY
) || true
if printf '%s\n' "$qemu_args" | grep -q -- '-L /usr/share/qemu'; then
	ok "aarch64 QEMU loads option ROMs from /usr/share/qemu"
else
	bad "aarch64 QEMU args omit the option ROM directory: $qemu_args"
fi

discard_args=$(python3 - "$ROOT" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
args = mod.qemu_args(
    qemu=Path("/usr/bin/qemu-system-aarch64"),
    ram_mb=1024,
    cpus=1,
    disks=[Path("/tmp/up-arm-disk.qcow2")],
    code=Path("/tmp/QEMU_EFI.fd"),
    variables=Path("/tmp/QEMU_VARS.fd"),
    ssh_port=2222,
    work=Path("/tmp/up-arm-work"),
    display="ramfb",
    discard=True,
)
print(" ".join(args))
PY
) || true
if printf '%s\n' "$discard_args" | grep -q 'discard=unmap'; then
	ok "the aarch64 seal boot can discard freed blocks"
else
	bad "aarch64 seal QEMU args omit discard=unmap: $discard_args"
fi

if grep -q 'copy2(vars_install, vars_suite)' "$ROOT/tests/vm/run-arm.py" \
	&& grep -q 'copy2(vars_install, vars_seal)' "$ROOT/tests/vm/run-arm.py"; then
	ok "later aarch64 boots reuse the firmware variables written during install"
else
	bad "aarch64 suite or seal boot starts with empty firmware variables"
fi

# The display check needs the aarch64 emulator, which CI runners do not have.
if command -v qemu-system-aarch64 >/dev/null || command -v pacman >/dev/null; then
display=$(python3 - "$ROOT" <<'PY'
import importlib.util
import sys
from pathlib import Path
root = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests" / "vm" / "run-arm.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
qemu, _code, _vars = mod.find_aarch64_tools()
print(mod.display_device(qemu))
module = mod.tools_root() / "usr" / "lib" / "qemu" / "hw-display-virtio-gpu-pci.so"
print("MODULE" if module.is_file() else "NO_MODULE")
PY
) || true
if printf '%s\n' "$display" | grep -qx 'virtio-gpu-pci'; then
	ok "aarch64 QEMU uses virtio-gpu-pci"
else
	bad "aarch64 QEMU display is not virtio-gpu-pci: $display"
fi
if printf '%s\n' "$display" | grep -qx 'MODULE'; then
	ok "the extracted aarch64 tools include the virtio-gpu-pci module"
else
	bad "the extracted aarch64 tools are missing hw-display-virtio-gpu-pci.so"
fi
else
	echo "SKIP no aarch64 emulator on this host"
fi

if grep -q 'check browser_window wait_tree Firefox 180' "$ROOT/tests/vm/guest-apps.sh" \
	&& grep -q 'check files_window wait_tree Thunar 60' "$ROOT/tests/vm/guest-apps.sh"; then
	ok "the apps suite waits for the Firefox and Thunar windows under aarch64 TCG"
else
	bad "the apps suite window waits are too short for aarch64 TCG"
fi

exit "$fail"

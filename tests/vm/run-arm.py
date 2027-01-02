#!/usr/bin/env python3
"""Build an Up aarch64 disk image from Arch Linux ARM.

The host stays x86_64. This script writes a GPT disk, and later boots that
disk under aarch64 UEFI. It never partitions a real host disk.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SECTOR = 512
EFI_START = 2048
EFI_SECTORS = 131072  # 64 MiB
ROOT_START = EFI_START + EFI_SECTORS
MIN_DISK_BYTES = 256 * 1024 * 1024
EFI_TYPE = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
LINUX_TYPE = "0FC63DAF-8483-4772-8E79-3D69D8477DE4"
TOOLS_ROOT = Path.home() / ".cache" / "up-vm" / "aarch64-tools" / "root"


def tool(name: str) -> str:
    found = shutil.which(name)
    if found:
        return found
    cached = TOOLS_ROOT / "usr" / "bin" / name
    if cached.is_file():
        return str(cached)
    raise SystemExit(f"{name} not found. Install mtools, or extract it under {TOOLS_ROOT}.")


def disk_bytes_for(tarball: Path) -> int:
    # The compressed tarball expands, and the live installer needs room for packages.
    size = max(MIN_DISK_BYTES, tarball.stat().st_size * 4 + 1024 * 1024 * 1024)
    # Keep the disk a whole number of sectors.
    return size - (size % SECTOR)


def sfdisk_table(disk: Path) -> str:
    return subprocess.check_output(["sfdisk", "-d", str(disk)], text=True)


def partition_field(table: str, type_guid: str, field: str) -> str:
    for line in table.splitlines():
        if f"type={type_guid}" not in line:
            continue
        for part in line.replace(",", " ").split():
            if part.startswith(field + "="):
                value = part.split("=", 1)[1]
                if value:
                    return value
        # sfdisk -d pads start= and size= with spaces before the number.
        tokens = line.replace(",", " ").split()
        for index, token in enumerate(tokens):
            if token == field + "=" and index + 1 < len(tokens):
                return tokens[index + 1]
    raise SystemExit(f"partition {type_guid} has no {field}")


def copy_slice(disk: Path, start: int, count: int, dest: Path) -> None:
    subprocess.check_call(
        [
            "dd",
            f"if={disk}",
            f"of={dest}",
            f"bs={SECTOR}",
            f"skip={start}",
            f"count={count}",
            "status=none",
        ]
    )


def write_slice(slice_path: Path, disk: Path, start: int) -> None:
    subprocess.check_call(
        [
            "dd",
            f"if={slice_path}",
            f"of={disk}",
            f"bs={SECTOR}",
            f"seek={start}",
            "conv=notrunc",
            "status=none",
        ]
    )


def mtools(args: list[str]) -> None:
    env = os.environ.copy()
    env["MTOOLS_SKIP_CHECK"] = "1"
    subprocess.check_call(args, env=env)


def build_alarm_disk(tarball: Path, disk: Path, work: Path) -> None:
    if not tarball.is_file():
        raise SystemExit(f"Arch Linux ARM tarball not found: {tarball}")
    work.mkdir(parents=True, exist_ok=True)
    rootfs = work / "rootfs"
    if rootfs.exists():
        shutil.rmtree(rootfs)
    rootfs.mkdir()

    size = disk_bytes_for(tarball)
    disk.parent.mkdir(parents=True, exist_ok=True)
    with disk.open("wb") as fh:
        fh.truncate(size)

    root_sectors = (size // SECTOR) - ROOT_START - 2048
    if root_sectors <= 0:
        raise SystemExit("installer disk is too small for the root partition")
    subprocess.run(
        ["sfdisk", str(disk)],
        input=(
            "label: gpt\n"
            "unit: sectors\n"
            f"start={EFI_START}, size={EFI_SECTORS}, type=uefi, name=EFI\n"
            f"start={ROOT_START}, size={root_sectors}, type=linux, name=root\n"
        ),
        text=True,
        check=True,
        stdout=subprocess.DEVNULL,
    )
    table = sfdisk_table(disk)
    root_uuid = partition_field(table, LINUX_TYPE, "uuid")
    efi_uuid = partition_field(table, EFI_TYPE, "uuid")

    efi_img = work / "efi.img"
    root_img = work / "root.img"
    if efi_img.exists():
        efi_img.unlink()
    if root_img.exists():
        root_img.unlink()
    with efi_img.open("wb") as fh:
        fh.truncate(EFI_SECTORS * SECTOR)
    with root_img.open("wb") as fh:
        fh.truncate(root_sectors * SECTOR)

    fstab_text = (
        f"PARTUUID={root_uuid} / ext4 rw 0 1\n"
        f"PARTUUID={efi_uuid} /boot/efi vfat rw 0 2\n"
    )
    # One fakeroot session keeps extracted ownership and device nodes at uid 0.
    subprocess.check_call(
        [
            "fakeroot",
            "--",
            "bash",
            "-c",
            'set -euo pipefail; bsdtar -xpf "$1" -C "$2"; chown -R 0:0 "$2"; printf "%s" "$3" > "$2/etc/fstab"; mkfs.ext4 -F -d "$2" "$4"',
            "bash",
            str(tarball),
            str(rootfs),
            fstab_text,
            str(root_img),
        ]
    )
    kernel = rootfs / "boot" / "Image"
    initrd = rootfs / "boot" / "initramfs-linux.img"
    bootloader = rootfs / "usr" / "lib" / "systemd" / "boot" / "efi" / "systemd-bootaa64.efi"
    for path in (kernel, initrd, bootloader):
        if not path.is_file():
            raise SystemExit(f"Arch Linux ARM tarball is missing {path.relative_to(rootfs)}")

    subprocess.check_call(["mkfs.vfat", "-F", "32", "-n", "UPARM", str(efi_img)])
    mcopy = tool("mcopy")
    mmd = tool("mmd")
    mtools([mmd, "-i", str(efi_img), "::/EFI", "::/EFI/BOOT", "::/loader", "::/loader/entries"])
    mtools([mcopy, "-i", str(efi_img), str(bootloader), "::/EFI/BOOT/BOOTAA64.EFI"])
    mtools([mcopy, "-i", str(efi_img), str(kernel), "::/Image"])
    mtools([mcopy, "-i", str(efi_img), str(initrd), "::/initramfs-linux.img"])
    loader = work / "loader.conf"
    entry = work / "alarm.conf"
    loader.write_text("default alarm\ntimeout 0\n", encoding="utf-8")
    entry.write_text(
        "title Arch Linux ARM\n"
        "linux /Image\n"
        "initrd /initramfs-linux.img\n"
        f"options root=PARTUUID={root_uuid} rw console=ttyAMA0\n",
        encoding="utf-8",
    )
    mtools([mcopy, "-i", str(efi_img), str(loader), "::/loader/loader.conf"])
    mtools([mcopy, "-i", str(efi_img), str(entry), "::/loader/entries/alarm.conf"])

    write_slice(efi_img, disk, EFI_START)
    write_slice(root_img, disk, ROOT_START)


def main() -> int:
    raise SystemExit("run-arm.py build entry is not implemented yet")


if __name__ == "__main__":
    sys.exit(main())

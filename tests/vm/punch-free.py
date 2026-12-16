#!/usr/bin/env python3
"""Drop ext4 free clusters that a qcow2 is still storing.

fstrim in the guest misses frees that have not reached the block bitmap yet.
Those clusters are deleted package files, and they push the compressed cloud
image over GitHub's 2 GiB limit. This reads the filesystem bitmap and discards
only 64 KiB clusters that are entirely free.
"""
from __future__ import annotations

import json
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

CLUSTER = 65536


def disk_reader(path: Path):
    fh = path.open("rb")

    def read(off: int, size: int) -> bytes:
        fh.seek(off)
        data = fh.read(size)
        if len(data) != size:
            raise EOFError(off)
        return data

    return read


def root_offset(read) -> int:
    hdr = read(512, 92)
    if hdr[0:8] != b"EFI PART":
        raise SystemExit("punch-free: no GPT")
    entry_lba, count, esize = struct.unpack_from("<QII", hdr, 72)
    best = None
    for index in range(count):
        ent = read(entry_lba * 512 + index * esize, esize)
        if ent[:16] == b"\x00" * 16:
            continue
        start, end = struct.unpack_from("<QQ", ent, 32)
        size = (end - start + 1) * 512
        if best is None or size > best[0]:
            best = (size, start * 512)
    if best is None:
        raise SystemExit("punch-free: no partition")
    return best[1]


def free_blocks(read, fs_off: int) -> tuple[int, int, bytearray]:
    sb = read(fs_off + 1024, 0x160)
    magic, = struct.unpack_from("<H", sb, 0x38)
    if magic != 0xEF53:
        raise SystemExit(f"punch-free: bad ext4 magic {magic:#x}")
    block_size = 1024 << struct.unpack_from("<I", sb, 0x18)[0]
    nblocks, = struct.unpack_from("<I", sb, 0x04)
    blocks_per_group, = struct.unpack_from("<I", sb, 0x20)
    inodes_count, = struct.unpack_from("<I", sb, 0x00)
    inodes_per_group, = struct.unpack_from("<I", sb, 0x28)
    desc_size, = struct.unpack_from("<H", sb, 0xFE)
    first_data, = struct.unpack_from("<I", sb, 0x14)
    if desc_size < 32:
        desc_size = 32
    groups = (inodes_count + inodes_per_group - 1) // inodes_per_group
    gdt = read(fs_off + (first_data + 1) * block_size, groups * desc_size)
    free = bytearray(nblocks)
    for group in range(groups):
        off = group * desc_size
        lo, hi = struct.unpack_from("<I", gdt, off)[0], struct.unpack_from("<I", gdt, off + 32)[0]
        bitmap = lo | (hi << 32)
        group_start = group * blocks_per_group
        group_blocks = min(blocks_per_group, nblocks - group_start)
        raw = read(fs_off + bitmap * block_size, block_size)
        for bit in range(group_blocks):
            if ((raw[bit // 8] >> (bit % 8)) & 1) == 0:
                free[group_start + bit] = 1
    return block_size, nblocks, free


def discard_ranges(image: Path, read, fs_off: int, block_size: int, nblocks: int, free: bytearray):
    rows = json.loads(subprocess.check_output(["qemu-img", "map", "--output=json", str(image)]))
    per = CLUSTER // block_size
    fs_end = fs_off + nblocks * block_size
    seen = set()
    ranges = []
    dirty = 0
    for row in rows:
        if not row.get("data"):
            continue
        start = row["start"]
        end = start + row["length"]
        for cluster in range(start // CLUSTER, (end + CLUSTER - 1) // CLUSTER):
            if cluster in seen:
                continue
            off = cluster * CLUSTER
            if off < fs_off or off + CLUSTER > fs_end:
                continue
            block = (off - fs_off) // block_size
            if block + per > nblocks:
                continue
            if any(free[block + index] == 0 for index in range(per)):
                continue
            seen.add(cluster)
            dirty += CLUSTER
            if ranges and ranges[-1][0] + ranges[-1][1] == off:
                ranges[-1][1] += CLUSTER
            else:
                ranges.append([off, CLUSTER])
    return ranges, dirty


def mount_raw(image: Path, tmp: Path) -> tuple[Path, subprocess.Popen]:
    sock = tmp / "nbd.sock"
    mount = tmp / "mnt"
    mount.mkdir()
    subprocess.check_call(
        [
            "qemu-nbd",
            "--fork",
            "--persistent",
            "--read-only",
            "--socket",
            str(sock),
            "--pid-file",
            str(tmp / "nbd.pid"),
            str(image),
        ]
    )
    fuse = subprocess.Popen(["nbdfuse", "-r", str(mount), "--unix", str(sock)])
    raw = mount / "nbd"
    for _ in range(50):
        if raw.exists():
            return raw, fuse
        if fuse.poll() is not None:
            break
        time.sleep(0.1)
    raise SystemExit("punch-free: disk export did not appear")


def unmount(tmp: Path, fuse: subprocess.Popen) -> None:
    subprocess.call(["fusermount3", "-u", str(tmp / "mnt")])
    try:
        fuse.wait(timeout=5)
    except subprocess.TimeoutExpired:
        fuse.terminate()
    pid_path = tmp / "nbd.pid"
    if pid_path.exists():
        pid = int(pid_path.read_text(encoding="utf-8").strip() or "0")
        if pid:
            subprocess.call(["kill", str(pid)])


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: punch-free.py DISK.qcow2")
    image = Path(sys.argv[1]).resolve()
    if not image.is_file():
        raise SystemExit(f"punch-free: no such image {image}")
    with tempfile.TemporaryDirectory(prefix="up-punch-") as tmp_name:
        tmp = Path(tmp_name)
        raw, fuse = mount_raw(image, tmp)
        try:
            read = disk_reader(raw)
            fs_off = root_offset(read)
            block_size, nblocks, free = free_blocks(read, fs_off)
            ranges, dirty = discard_ranges(image, read, fs_off, block_size, nblocks, free)
        finally:
            unmount(tmp, fuse)
    if ranges:
        script = "".join(f"discard -q {off} {length}\n" for off, length in ranges)
        subprocess.run(
            ["qemu-io", "-f", "qcow2", str(image)],
            input=script,
            text=True,
            check=True,
            stdout=subprocess.DEVNULL,
        )
    print(f"PUNCH_OK ranges={len(ranges)} bytes={dirty}")


if __name__ == "__main__":
    main()

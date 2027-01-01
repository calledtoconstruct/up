#!/bin/bash
# Build the downloadable Up ISO from the cached Arch ISO.
# Booting it logs root in on tty1 and starts the guided tmux installer.
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/version")"
SRC="${1:-$HOME/.cache/up-vm/archlinux-x86_64.iso}"
OUT="${2:-$ROOT/dist/up-${VERSION}-amd64.iso}"
SCRIPT_ARG="script=/run/archiso/bootmnt/up/iso-live.sh"

if [ ! -f "$SRC" ]; then
	echo "Arch ISO not found: $SRC" >&2
	exit 1
fi
if [ ! -x "$ROOT/iso-live.sh" ] || [ ! -x "$ROOT/install.sh" ]; then
	echo "iso-live.sh and install.sh must be executable." >&2
	exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
stage="$work/tree"
mkdir -p "$stage" "$(dirname "$OUT")"
git -C "$ROOT" archive HEAD | tar -C "$stage" -xf -
# The archive is HEAD. The boot hook and the installer it starts are taken
# from this tree even when they are not committed yet.
cp "$ROOT/iso-live.sh" "$ROOT/make-iso.sh" "$ROOT/install.sh" "$ROOT/bootstrap.sh" "$stage/"
chmod +x "$stage/iso-live.sh" "$stage/make-iso.sh" "$stage/install.sh" \
	"$stage/install-unattended.sh" "$stage/bootstrap.sh" "$stage/setup.sh"

# BIOS menu. The file is on the ISO, so it can grow.
xorriso -osirrox on -indev "$SRC" \
	-extract /boot/syslinux/archiso_sys-linux.cfg "$work/syslinux.cfg" >/dev/null
chmod u+w "$work/syslinux.cfg"
# Each Arch ISO names itself by its build time. Read it instead of expecting one.
SEARCH_ARG="$(grep -oE 'archisosearchuuid=[^[:space:]]+' "$work/syslinux.cfg" | sort -u || true)"
if [ "$(printf '%s\n' "$SEARCH_ARG" | grep -c .)" -ne 1 ]; then
	echo "Expected one archisosearchuuid in $SRC, found: ${SEARCH_ARG:-none}" >&2
	exit 1
fi
python3 - "$work/syslinux.cfg" "$SCRIPT_ARG" "$SEARCH_ARG" <<'PY'
import pathlib, sys
path, script, old = sys.argv[1], sys.argv[2], sys.argv[3]
text = pathlib.Path(path).read_text()
text = text.replace(
    "MENU LABEL Arch Linux install medium (x86_64, BIOS)\n",
    "MENU LABEL Up Linux\n",
)
text = text.replace(
    "MENU LABEL Arch Linux install medium (x86_64, BIOS) with ^speech\n",
    "MENU LABEL Up Linux with ^speech\n",
)
if script not in text:
    text = text.replace(old, old + " " + script)
pathlib.Path(path).write_text(text)
if text.count(script) != 2:
    raise SystemExit(f"expected script= on both BIOS entries, saw {text.count(script)}")
PY

# UEFI menu lives in the appended FAT image. Keep that image the same size.
python3 - "$SRC" "$work/efi.img" "$SCRIPT_ARG" "$SEARCH_ARG" <<'PY'
import pathlib, struct, sys

src, dest, script, search = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
iso = pathlib.Path(src).read_bytes()
# The EFI system partition is appended after the ISO. Its boot sector is the
# last mkfs.fat / FAT32 header. Copies of the menu text also sit inside the
# squashfs, earlier in the file, and those are not what the firmware reads.
# The first header is the partition. The second is its backup boot sector.
start = -1
scan = 0
while True:
    found = iso.find(b"mkfs.fat", scan)
    if found < 0:
        break
    boot = found - 3
    scan = found + 1
    if boot < 0 or iso[boot + 0x52:boot + 0x5A] != b"FAT32   ":
        continue
    bps = struct.unpack_from("<H", iso, boot + 11)[0]
    total = struct.unpack_from("<I", iso, boot + 32)[0]
    if bps == 512 and 100000 < total < 400000:
        start = boot
        break
if start < 0:
    raise SystemExit("EFI filesystem header not found")
bps = struct.unpack_from("<H", iso, start + 11)[0]
total = struct.unpack_from("<I", iso, start + 32)[0]
size = total * bps
efi = bytearray(iso[start:start + size])

def u16(off):
    return struct.unpack_from("<H", efi, off)[0]

def u32(off):
    return struct.unpack_from("<I", efi, off)[0]

bps = u16(11)
spc = efi[13]
reserved = u16(14)
fats = efi[16]
fat_sectors = u32(36)
root = u32(44)
fat_off = reserved * bps
data_off = (reserved + fats * fat_sectors) * bps
cluster_size = bps * spc

def fat_get(cluster):
    return u32(fat_off + cluster * 4) & 0x0FFFFFFF

def cluster_off(cluster):
    return data_off + (cluster - 2) * cluster_size

def read_chain(cluster, size):
    out = bytearray()
    guard = 0
    while cluster < 0x0FFFFFF8 and len(out) < size and guard < 100000:
        off = cluster_off(cluster)
        out += efi[off:off + cluster_size]
        cluster = fat_get(cluster)
        guard += 1
    return bytes(out[:size])

def write_chain(cluster, data):
    remaining = data
    guard = 0
    while cluster < 0x0FFFFFF8 and guard < 100000:
        off = cluster_off(cluster)
        chunk = remaining[:cluster_size]
        efi[off:off + len(chunk)] = chunk
        if len(chunk) < cluster_size:
            efi[off + len(chunk):off + cluster_size] = b"\x00" * (cluster_size - len(chunk))
        remaining = remaining[len(chunk):]
        cluster = fat_get(cluster)
        guard += 1
        if not remaining:
            break
    if remaining:
        raise SystemExit("boot entry grew past its clusters")

def walk(cluster, visit):
    seen = set()
    while cluster < 0x0FFFFFF8 and cluster not in seen:
        seen.add(cluster)
        off = cluster_off(cluster)
        for slot in range(0, cluster_size, 32):
            ent = off + slot
            name = efi[ent:ent + 11]
            if name[0] == 0:
                return
            if name[0] == 0xE5 or efi[ent + 11] == 0x0F:
                continue
            attr = efi[ent + 11]
            high = u16(ent + 20)
            low = u16(ent + 26)
            first = (high << 16) | low
            size = u32(ent + 28)
            if attr & 0x10:
                if name[:2] != b".\x20" and name[:2] != b"..":
                    walk(first, visit)
            elif size:
                visit(ent, first, size)
        cluster = fat_get(cluster)

patched = 0

def visit(ent, first, size):
    global patched
    body = read_chain(first, size)
    if search.encode() not in body:
        return
    text = body.decode()
    text = text.replace(
        "title    Arch Linux install medium (x86_64, UEFI) with speech",
        "title    Up Linux with speech",
    )
    text = text.replace(
        "title    Arch Linux install medium (x86_64, UEFI)",
        "title    Up Linux",
    )
    if script not in text:
        text = text.replace(
            search,
            search + " " + script,
        )
    new = text.encode()
    capacity = ((size + cluster_size - 1) // cluster_size) * cluster_size
    if len(new) > capacity:
        raise SystemExit(f"UEFI entry grew by {len(new) - size} and does not fit")
    write_chain(first, new)
    struct.pack_into("<I", efi, ent + 28, len(new))
    patched += 1

walk(root, visit)
if patched != 2:
    raise SystemExit(f"expected 2 UEFI entries, patched {patched}")
pathlib.Path(dest).write_bytes(efi)
PY

rm -f "$OUT"
xorriso -indev "$SRC" -outdev "$OUT" \
	-map "$stage" /up \
	-map "$work/syslinux.cfg" /boot/syslinux/archiso_sys-linux.cfg \
	-boot_image any replay
# Replay keeps the original EFI partition. Replace those bytes in place.
python3 - "$OUT" "$work/efi.img" "$SCRIPT_ARG" <<'PY'
import pathlib, sys
iso_path, efi_path, script = sys.argv[1], sys.argv[2], sys.argv[3]
efi = pathlib.Path(efi_path).read_bytes()
iso = pathlib.Path(iso_path).read_bytes()
start = -1
scan = 0
while True:
    found = iso.find(b"mkfs.fat", scan)
    if found < 0:
        break
    boot = found - 3
    scan = found + 1
    if boot < 0 or iso[boot + 0x52:boot + 0x5A] != b"FAT32   ":
        continue
    bps = int.from_bytes(iso[boot + 11:boot + 13], "little")
    total = int.from_bytes(iso[boot + 32:boot + 36], "little")
    if bps == 512 and 100000 < total < 400000:
        start = boot
        break
if start < 0:
    raise SystemExit("could not find the EFI partition in the new ISO")
if iso[start:start + 11] != efi[:11]:
    raise SystemExit("EFI geometry changed")
iso = bytearray(iso)
iso[start:start + len(efi)] = efi
chunk = bytes(iso[start:start + len(efi)])
if chunk.count(script.encode()) != 2 or b"title    Up Linux\n" not in chunk:
    raise SystemExit("UEFI menu was not patched")
pathlib.Path(iso_path).write_bytes(iso)
PY
xorriso -osirrox on -indev "$OUT" -extract /boot/syslinux/archiso_sys-linux.cfg "$work/check.cfg" >/dev/null
grep -q "$SCRIPT_ARG" "$work/check.cfg"
grep -q "MENU LABEL Up Linux" "$work/check.cfg"
ls -lh "$OUT"
echo "ISO_BUILD_OK $OUT"

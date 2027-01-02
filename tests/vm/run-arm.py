#!/usr/bin/env python3
"""Build an Up aarch64 disk image from Arch Linux ARM.

The host stays x86_64. This script writes a GPT disk, and later boots that
disk under aarch64 UEFI. It never partitions a real host disk.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import unquote

REPO = Path(__file__).resolve().parents[2]
SECTOR = 512
EFI_START = 2048
EFI_SECTORS = 131072  # 64 MiB
ROOT_START = EFI_START + EFI_SECTORS
MIN_DISK_BYTES = 256 * 1024 * 1024
EFI_TYPE = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
LINUX_TYPE = "0FC63DAF-8483-4772-8E79-3D69D8477DE4"
def cache_root() -> Path:
    """The agent shell HOME is sometimes a temporary directory."""
    home = Path(os.environ.get("HOME", "/home/joseph"))
    candidate = home / ".cache" / "up-vm"
    if candidate.is_dir():
        return candidate
    stable = Path("/home/joseph/.cache/up-vm")
    if stable.is_dir():
        return stable
    return candidate


def tools_root() -> Path:
    return cache_root() / "aarch64-tools" / "root"


def tool(name: str) -> str:
    found = shutil.which(name)
    if found:
        return found
    cached = tools_root() / "usr" / "bin" / name
    if cached.is_file():
        return str(cached)
    raise SystemExit(f"{name} not found. Install mtools, or extract it under {tools_root()}.")


def disk_bytes_for(tarball: Path) -> int:
    # The compressed tarball expands, and the live installer needs room for packages.
    size = max(MIN_DISK_BYTES, tarball.stat().st_size * 6 + 2 * 1024 * 1024 * 1024)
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


def build_alarm_disk(tarball: Path, disk: Path, work: Path, pubkey: Path | None = None) -> None:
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
    # udev names /dev/disk/by-partuuid with the lowercase GPT UUID.
    root_uuid = partition_field(table, LINUX_TYPE, "uuid").lower()
    efi_uuid = partition_field(table, EFI_TYPE, "uuid").lower()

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
        f"PARTUUID={efi_uuid} /boot/efi vfat rw,x-systemd.device-timeout=5min 0 2\n"
    )
    pubkey_text = pubkey.read_text(encoding="utf-8") if pubkey else ""
    # One fakeroot session keeps extracted ownership and device nodes at uid 0.
    subprocess.check_call(
        [
            "fakeroot",
            "--",
            "bash",
            "-c",
            'set -euo pipefail; bsdtar -xpf "$1" -C "$2"; chown -R 0:0 "$2"; printf "%s" "$3" > "$2/etc/fstab"; if [ -n "$5" ]; then mkdir -p "$2/root/.ssh" "$2/etc/ssh/sshd_config.d"; printf "%s" "$5" > "$2/root/.ssh/authorized_keys"; chmod 700 "$2/root/.ssh"; chmod 600 "$2/root/.ssh/authorized_keys"; printf "%s\\n" "PermitRootLogin prohibit-password" "PubkeyAuthentication yes" > "$2/etc/ssh/sshd_config.d/10-up-arm.conf"; fi; mkfs.ext4 -F -d "$2" "$4"',
            "bash",
            str(tarball),
            str(rootfs),
            fstab_text,
            str(root_img),
            pubkey_text,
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


CACHE = cache_root()
TARBALL_NAME = "ArchLinuxARM-aarch64-latest.tar.gz"
# os.archlinuxarm.org serves plain HTTP only, so use mirrors that serve HTTPS.
TARBALL_MIRRORS = (
    "https://fl.us.mirror.archlinuxarm.org/os/",
    "https://ca.us.mirror.archlinuxarm.org/os/",
    "https://mirrors.ocf.berkeley.edu/archlinuxarm/os/",
    "https://mirrors.dotsrc.org/archlinuxarm/os/",
)
# Arch Linux ARM Build System, 68B3537F39A313B3E574D06777193F152BDBE6A6.
TARBALL_KEY = REPO / "tests" / "vm" / "archlinuxarm-builder.asc"
WORK = REPO / "tests" / "vm" / "work-modc-arm"
REPORT = REPO / "tests" / "vm" / "reports" / "aarch64-modc.json"
INSTALL_TIMEOUT = 28800
SHIP_MARKERS = (
    "UNATTENDED_INSTALL_OK",
    "SUITE_OK smoke",
    "SUITE_OK appearance",
    "SUITE_OK apps",
    "NO_TEST_RESIDUE",
    "SEAL_MODC_OK",
)
INSTALL_COMMAND = (
    "UP_ALLOW_UNATTENDED=1 /root/up/install-unattended.sh "
    "--answers /root/up/tests/vm/fixtures/uefi-virtio-arm.conf "
    "--vm-test --disk /dev/vdb --ssh-pubkey /root/up-vm.pub"
)

# On a busy host an emulated guest can take longer than systemd's 90 seconds
# to find its disks, and then stops in emergency mode.
PATIENT = "systemd.default_device_timeout_sec=600"
PATIENT_BOOT_COMMAND = (
    f"sed -i 's/^\\(GRUB_CMDLINE_LINUX_DEFAULT=\"[^\"]*\\)\"/\\1 {PATIENT}\"/' /mnt/etc/default/grub && "
    f"sed -i '/^[[:space:]]*linux[[:space:]]/s/$/ {PATIENT}/' /mnt/boot/grub/grub.cfg && "
    f"grep -q '{PATIENT}' /mnt/etc/default/grub && grep -q '{PATIENT}' /mnt/boot/grub/grub.cfg && "
    "echo PATIENT_BOOT_OK"
)
FLUSH_COMMAND = "sync && { umount -R /mnt || true; } && sync && echo FLUSHED"


def version() -> str:
    return (REPO / "version").read_text(encoding="utf-8").strip()


def default_output() -> Path:
    return REPO / "dist" / f"up-{version()}-aarch64.qcow2"


def image_ready(log: str, image: Path) -> bool:
    if not image.is_file():
        return False
    if image.stat().st_size >= 2 * 1024 * 1024 * 1024:
        return False
    return all(marker in log for marker in SHIP_MARKERS)


def _first_file(candidates: list[Path]) -> Path | None:
    for path in candidates:
        if path.is_file():
            return path
    return None


def gpu_module_dir() -> Path:
    return tools_root() / "usr" / "lib" / "qemu"


def gpu_modules_ready() -> bool:
    module_dir = gpu_module_dir()
    return (module_dir / "hw-display-virtio-gpu.so").is_file() and (
        module_dir / "hw-display-virtio-gpu-pci.so"
    ).is_file()


PACMAN_KEYRING = Path("/etc/pacman.d/gnupg")
TOOL_PACKAGES = (
    "qemu-system-aarch64",
    "edk2-aarch64",
    "mtools",
    "qemu-hw-display-virtio-gpu",
    "qemu-hw-display-virtio-gpu-pci",
)


def package_urls(names: list[str]) -> list[str]:
    out = subprocess.check_output(["pacman", "-Sp", "--print-format", "%l", *names], text=True)
    return [line.strip() for line in out.splitlines() if line.strip()]


def package_signed(pkg: Path, sig: Path) -> bool:
    """True when a key the host pacman keyring fully trusts signed this package."""
    if not pkg.is_file() or not sig.is_file():
        return False
    out = subprocess.run(
        [
            "gpg", "--homedir", str(PACMAN_KEYRING), "--batch", "--no-permission-warning",
            "--no-auto-key-retrieve", "--status-fd", "1", "--verify", str(sig), str(pkg),
        ],
        capture_output=True,
        text=True,
        errors="replace",
    )
    status = out.stdout
    return (
        out.returncode == 0
        and "[GNUPG:] VALIDSIG " in status
        and ("[GNUPG:] TRUST_FULLY" in status or "[GNUPG:] TRUST_ULTIMATE" in status)
    )


def fetch_package(url: str, dest: Path) -> None:
    try:
        if url.startswith("file://"):
            # pacman -Sp names its own cache when the package is already there.
            shutil.copyfile(unquote(url[len("file://"):]), dest)
        else:
            fetch(url, dest)
    except (subprocess.CalledProcessError, OSError) as exc:
        raise SystemExit(f"could not fetch {url}: {exc}") from None


def extract_packages(names: list[str]) -> None:
    """Rebuild the extracted tools from packages with a valid pacman signature."""
    root = tools_root()
    pkg_dir = cache_root() / "aarch64-tools" / "pkgs"
    pkg_dir.mkdir(parents=True, exist_ok=True)
    verified = []
    for url in package_urls(names):
        if not url.startswith(("https://", "file://")):
            raise SystemExit(f"refusing to fetch a tool package without HTTPS: {url}")
        pkg = pkg_dir / url.rsplit("/", 1)[-1]
        sig = pkg.with_name(pkg.name + ".sig")
        if not sig.is_file():
            fetch_package(url + ".sig", sig)
        if not package_signed(pkg, sig):
            partial = pkg.with_name(pkg.name + ".partial")
            fetch_package(url + ".sig", sig)
            fetch_package(url, partial)
            if not package_signed(partial, sig):
                partial.unlink(missing_ok=True)
                raise SystemExit(f"{url} has no valid pacman signature")
            partial.replace(pkg)
        verified.append(pkg)
    fresh = root.with_name(root.name + ".new")
    if fresh.exists():
        shutil.rmtree(fresh)
    fresh.mkdir(parents=True)
    for pkg in verified:
        subprocess.check_call(["bsdtar", "-xf", str(pkg), "-C", str(fresh)])
    if root.exists():
        shutil.rmtree(root)
    fresh.replace(root)


def ensure_extracted_tools(refresh: bool = False) -> None:
    root = tools_root()
    present = all(
        (root / name).is_file()
        for name in ("usr/bin/qemu-system-aarch64", "usr/share/edk2/aarch64/QEMU_EFI.fd", "usr/bin/mcopy")
    )
    if refresh or not present or not gpu_modules_ready():
        extract_packages(list(TOOL_PACKAGES))


def prepare_qemu_modules() -> None:
    """Extracted qemu does not search the host module directory."""
    if gpu_modules_ready():
        os.environ["QEMU_MODULE_DIR"] = str(gpu_module_dir())


def find_aarch64_tools(refresh: bool = False) -> tuple[Path, Path, Path]:
    code_override = os.environ.get("UP_AARCH64_CODE")
    vars_override = os.environ.get("UP_AARCH64_VARS")
    if code_override or vars_override:
        code = Path(code_override or "")
        variables = Path(vars_override or "")
        if not code.is_file() or not variables.is_file():
            raise SystemExit("aarch64 firmware not found")
    ensure_extracted_tools(refresh)
    prepare_qemu_modules()
    qemu = _first_file(
        [
            Path(shutil.which("qemu-system-aarch64") or ""),
            tools_root() / "usr" / "bin" / "qemu-system-aarch64",
        ]
    )
    code = _first_file(
        [
            Path(code_override) if code_override else Path("/usr/share/edk2/aarch64/QEMU_EFI.fd"),
            tools_root() / "usr" / "share" / "edk2" / "aarch64" / "QEMU_EFI.fd",
        ]
    )
    variables = _first_file(
        [
            Path(vars_override) if vars_override else Path("/usr/share/edk2/aarch64/QEMU_VARS.fd"),
            tools_root() / "usr" / "share" / "edk2" / "aarch64" / "QEMU_VARS.fd",
        ]
    )
    if qemu is None:
        raise SystemExit("qemu-system-aarch64 not found")
    if code is None or variables is None:
        raise SystemExit("aarch64 firmware not found")
    return qemu, code, variables


def qemu_device_present(qemu: Path, name: str) -> bool:
    prepare_qemu_modules()
    out = subprocess.run(
        [str(qemu), "-device", "help"],
        capture_output=True,
        text=True,
    )
    return f'name "{name}"' in (out.stdout + out.stderr)


def display_device(qemu: Path) -> str:
    for name in ("virtio-gpu-pci", "virtio-gpu-device", "ramfb"):
        if qemu_device_present(qemu, name):
            return name
    raise SystemExit("aarch64 QEMU has no virtio-gpu or ramfb display")


def load_vm():
    import importlib.util

    spec = importlib.util.spec_from_file_location("up_vm_run", REPO / "tests" / "vm" / "run.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def load_slow_vm(load=load_vm):
    """run.py helpers with SSH limits that suit an emulated guest."""
    vm = load()
    ssh_cmd, ssh_ok, ssh_script = vm.ssh_cmd, vm.ssh_ok, vm.ssh_script
    push_live_tools = vm.push_live_tools

    def slow_cmd(*a, **k):
        return ["ConnectTimeout=60" if arg == "ConnectTimeout=5" else arg for arg in ssh_cmd(*a, **k)]

    def slow_ok(key, port, remote, timeout=30, user=None):
        return ssh_ok(key, port, remote, timeout=max(timeout, 120), user=user)

    def slow_script(key, port, script, arg, timeout=90, env=None):
        return ssh_script(key, port, script, arg, timeout=max(timeout, 120), env=env)

    vm.ssh_cmd, vm.ssh_ok, vm.ssh_script = slow_cmd, slow_ok, slow_script
    vm.push_live_tools = lambda key, port: push_live_tools(key, port, timeout=600)
    return vm


def ssh_base(key: Path, port: int, user: str) -> list[str]:
    return [
        "ssh",
        "-i",
        str(key),
        "-p",
        str(port),
        "-o",
        "StrictHostKeyChecking=no",
        "-o",
        "UserKnownHostsFile=/dev/null",
        "-o",
        "ConnectTimeout=60",
        "-o",
        "LogLevel=ERROR",
        f"{user}@127.0.0.1",
    ]


def wait_ssh_user(key: Path, port: int, user: str, timeout: float, guest=None) -> bool:
    import time

    deadline = time.time() + timeout
    while time.time() < deadline:
        if guest is not None and guest.proc.poll() is not None:
            return False
        try:
            out = subprocess.run(
                ssh_base(key, port, user) + ["echo up-ssh-ok"],
                capture_output=True,
                text=True,
                timeout=90,
            )
            if out.returncode == 0 and "up-ssh-ok" in out.stdout:
                return True
        except (subprocess.TimeoutExpired, OSError):
            pass
        time.sleep(3)
    return False


def ssh_run(key: Path, port: int, user: str, remote: str, timeout: int) -> tuple[bool, str]:
    try:
        out = subprocess.run(
            ssh_base(key, port, user) + [remote],
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        text = (out.stdout + out.stderr).strip()
        return out.returncode == 0, text
    except (subprocess.TimeoutExpired, OSError) as exc:
        return False, str(exc)


def fetch(url: str, dest: Path) -> None:
    subprocess.check_call(
        [
            "curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
            "--connect-timeout", "20", "--retry", "2",
            "-o", str(dest), url,
        ]
    )


def tarball_signed(tarball: Path, sig: Path) -> int:
    """When the pinned Arch Linux ARM key signed this tarball, or 0 if it did not."""
    if not tarball.is_file() or not sig.is_file():
        return 0
    with tempfile.TemporaryDirectory(prefix="up-alarm-gpg-") as home:
        keyring = Path(home) / "keyring.gpg"
        subprocess.check_call(
            ["gpg", "--homedir", home, "--batch", "--dearmor", "-o", str(keyring), str(TARBALL_KEY)]
        )
        out = subprocess.run(
            ["gpgv", "--homedir", home, "--status-fd", "1", "--keyring", str(keyring), str(sig), str(tarball)],
            capture_output=True,
            text=True,
            errors="replace",
        )
    if out.returncode != 0:
        return 0
    for line in out.stdout.splitlines():
        if line.startswith("[GNUPG:] VALIDSIG "):
            return int(line.split()[4])
    return 0


def signature_time(sig: Path) -> int:
    """Claimed signing time, used only to order mirrors before verifying."""
    out = subprocess.run(["gpg", "--batch", "--list-packets", str(sig)], capture_output=True, text=True, errors="replace")
    found = re.search(r"created (\d+)", out.stdout)
    return int(found.group(1)) if found else 0


def ensure_tarball() -> Path:
    cache = cache_root()
    cache.mkdir(parents=True, exist_ok=True)
    tarball = cache / TARBALL_NAME
    sig = cache / (TARBALL_NAME + ".sig")
    partial = cache / (TARBALL_NAME + ".partial")
    with tempfile.TemporaryDirectory(prefix="alarm-sig-", dir=cache) as scratch:
        offers = []
        for index, mirror in enumerate(TARBALL_MIRRORS):
            url = mirror + TARBALL_NAME
            offer = Path(scratch) / f"{index}.sig"
            try:
                fetch(url + ".sig", offer)
            except subprocess.CalledProcessError as exc:
                print(f"{mirror} failed: {exc}")
                continue
            offers.append((signature_time(offer), url, offer))
        if not offers:
            raise SystemExit("no mirror served the Arch Linux ARM tarball signature")
        offers.sort(key=lambda offer: -offer[0])

        cached_at = tarball_signed(tarball, sig)
        if not cached_at:
            seen = set()
            for _, _, offer in offers:
                body = offer.read_bytes()
                if body in seen:
                    continue
                seen.add(body)
                cached_at = tarball_signed(tarball, offer)
                if cached_at:
                    shutil.copyfile(offer, sig)
                    break

        for claimed, url, offer in offers:
            # A mirror that is behind must not replace a newer cached tarball.
            if cached_at and claimed <= cached_at:
                break
            print(f"Downloading {url}")
            try:
                fetch(url, partial)
            except subprocess.CalledProcessError as exc:
                print(f"{url} failed: {exc}")
                continue
            signed_at = tarball_signed(partial, offer)
            if signed_at > cached_at:
                partial.replace(tarball)
                shutil.copyfile(offer, sig)
                return tarball
            print(f"{url} is not a newer tarball signed by the Arch Linux ARM build key")
        partial.unlink(missing_ok=True)
        if cached_at:
            return tarball
    raise SystemExit("no mirror served an Arch Linux ARM tarball with a valid signature")


def qemu_args(
    *,
    qemu: Path,
    ram_mb: int,
    cpus: int,
    disks: list[Path],
    code: Path,
    variables: Path,
    ssh_port: int,
    work: Path,
    display: str,
    discard: bool = False,
) -> list[str]:
    args = [
        str(qemu),
        "-L",
        "/usr/share/qemu",
        "-machine",
        "virt",
        "-cpu",
        "max",
        "-accel",
        "tcg",
        "-m",
        str(ram_mb),
        "-smp",
        str(cpus),
        "-drive",
        f"if=pflash,format=raw,readonly=on,file={code}",
        "-drive",
        f"if=pflash,format=raw,file={variables}",
    ]
    for disk in disks:
        drive = f"file={disk},if=virtio,format=qcow2"
        if discard:
            drive += ",discard=unmap"
        args.extend(["-drive", drive])
    args.extend(
        [
            "-netdev",
            f"user,id=net0,hostfwd=tcp:127.0.0.1:{ssh_port}-:22",
            "-device",
            "virtio-net-pci,netdev=net0",
            "-device",
            display,
            "-device",
            "virtio-keyboard-pci",
            "-device",
            "virtio-tablet-pci",
            "-device",
            "virtio-rng-pci",
            "-display",
            "none",
            "-serial",
            "stdio",
            "-monitor",
            f"unix:{work / 'qemu-mon.sock'},server,nowait",
        ]
    )
    return args


def copy_repo(key: Path, port: int) -> None:
    tar = subprocess.Popen(
        [
            "tar",
            "-C",
            str(REPO),
            "--exclude=tests/vm/work",
            "--exclude=tests/vm/work-modc",
            "--exclude=tests/vm/work-modc-arm",
            "--exclude=dist",
            "--exclude=.git",
            "--exclude=*.qcow2",
            "--exclude=*.iso",
            "-cf",
            "-",
            ".",
        ],
        stdout=subprocess.PIPE,
    )
    assert tar.stdout is not None
    ssh = subprocess.Popen(
        ssh_base(key, port, "root") + ["mkdir -p /root/up && tar -C /root/up -xf -"],
        stdin=tar.stdout,
    )
    tar.stdout.close()
    if ssh.wait() != 0 or tar.wait() != 0:
        raise SystemExit("failed to copy the Up tree into the ARM guest")


def boot_qemu(vm, args: list[str], serial: Path, mon: Path):
    import threading

    if mon.exists():
        mon.unlink()
    guest = vm.Qemu(args, serial, monitor=mon)

    def drain() -> None:
        while guest.proc.poll() is None:
            guest.read_some(1.0)
        guest.read_some(0.1)

    threading.Thread(target=drain, daemon=True).start()
    return guest


def source_digest() -> str:
    """Fingerprint what the install puts on the disk, leaving out test-only files."""
    skip_dirs = {".git", ".github", "dist", "docs", "tests"}
    digest = hashlib.sha256()
    for top, dirs, files in os.walk(REPO):
        here = Path(top)
        skip = skip_dirs if here == REPO else set()
        dirs[:] = sorted(d for d in dirs if d not in skip and d != "__pycache__")
        for name in sorted(files):
            path = here / name
            if here == REPO and name.endswith(".md"):
                continue
            digest.update(str(path.relative_to(REPO)).encode() + b"\0")
            digest.update(os.readlink(path).encode() if path.is_symlink() else path.read_bytes())
            digest.update(b"\0")
    # The install reads the answers, and seal runs the installed fallback helper.
    for name in ("fixtures/uefi-virtio-arm.conf", "efi-fallback.sh"):
        digest.update((REPO / "tests" / "vm" / name).read_bytes() + b"\0")
    return digest.hexdigest()


def load_installed() -> dict:
    """Read the record a finished install left, or stop."""
    record_path = WORK / "installed.json"
    if not record_path.is_file():
        raise SystemExit(f"no finished aarch64 install to resume in {WORK}")
    record = json.loads(record_path.read_text(encoding="utf-8"))
    if record.get("install") != "UNATTENDED_INSTALL_OK":
        raise SystemExit(f"no finished aarch64 install to resume in {WORK}")
    for name in ("up-target.qcow2", "install.vars.fd", "id_ed25519"):
        if not (WORK / name).is_file():
            raise SystemExit(f"cannot resume: {WORK / name} is missing")
    if record.get("source") != source_digest():
        raise SystemExit(
            f"the Up sources changed since {record.get('commit')} was installed; run a full build"
        )
    return record


def wait_guest_exit(guest, timeout: float = 180, grace: float = 120) -> None:
    """Let the guest shut itself down, then press the power button."""
    try:
        guest.proc.wait(timeout=timeout)
        return
    except subprocess.TimeoutExpired:
        pass
    guest.powerdown()
    guest.wait_exit(timeout=grace)


def run_modc(args) -> int:
    vm = load_slow_vm(load_vm)
    vm.SUITE_TIMEOUT = 1800
    vm.DESKTOP_TIMEOUT = 900
    report = vm.Report("aarch64-modc")
    report_path = REPORT
    log_lines: list[str] = []

    def note(line: str) -> None:
        print(line)
        log_lines.append(line)

    def fail(name: str, exc: BaseException, guest=None) -> int:
        if guest is not None:
            guest.terminate()
        report.add(name, False, str(exc) or type(exc).__name__)
        report.write(report_path)
        print(exc)
        return 1

    try:
        qemu_bin, code, vars_src = find_aarch64_tools(refresh=True)
        display = display_device(qemu_bin)
        report.add("host_tools", True, f"qemu={qemu_bin} display={display}")
    except (Exception, SystemExit) as exc:
        return fail("host_tools", exc)

    target = WORK / "up-target.qcow2"
    ssh_port = vm.free_port()
    mon = WORK / "qemu-mon.sock"
    vars_install = WORK / "install.vars.fd"

    def boot(disks: list[Path], variables: Path, serial: str, discard: bool = False):
        return boot_qemu(
            vm,
            qemu_args(
                qemu=qemu_bin,
                ram_mb=args.ram_mb,
                cpus=args.cpus,
                disks=disks,
                code=code,
                variables=variables,
                ssh_port=ssh_port,
                work=WORK,
                display=display,
                discard=discard,
            ),
            WORK / serial,
            mon,
        )

    if getattr(args, "resume", False):
        try:
            record = load_installed()
        except (Exception, SystemExit) as exc:
            return fail("resume", exc)
        key = WORK / "id_ed25519"
        note(f"Resuming the aarch64 install from {record.get('commit')}")
        note("UNATTENDED_INSTALL_OK")
        report.add("unattended_install", True, f"UNATTENDED_INSTALL_OK (resumed, {record.get('commit')})")
    else:
        source = source_digest()
        if WORK.exists():
            shutil.rmtree(WORK)
        WORK.mkdir(parents=True)
        key, pub = vm.generate_ssh_key(WORK)
        tarball = ensure_tarball()
        raw = WORK / "alarm-installer.img"
        build_alarm_disk(tarball, raw, WORK / "disk", pub)
        installer = WORK / "alarm-installer.qcow2"
        subprocess.check_call(["qemu-img", "convert", "-O", "qcow2", str(raw), str(installer)])
        subprocess.check_call(["qemu-img", "create", "-f", "qcow2", str(target), f"{args.disk_gb}G"])

        serial_install = WORK / "serial-install.log"
        shutil.copy2(vars_src, vars_install)
        note("Starting aarch64 QEMU (Arch Linux ARM, unattended install)...")
        guest = boot([installer, target], vars_install, serial_install.name)
        try:
            if not wait_ssh_user(key, ssh_port, "root", 900, guest):
                tail = serial_install.read_text(errors="replace")[-1500:]
                raise SystemExit(f"ARM installer SSH did not come up\n{tail}")
            copy_repo(key, ssh_port)
            with pub.open("rb") as fh:
                subprocess.check_call(ssh_base(key, ssh_port, "root") + ["cat > /root/up-vm.pub"], stdin=fh)
            ok, out = ssh_run(
                key,
                ssh_port,
                "root",
                "ping -c 1 -W 3 1.1.1.1 >/dev/null && "
                "pacman-key --init && pacman-key --populate archlinuxarm && "
                "pacman -Syu --needed --noconfirm arch-install-scripts && "
                + INSTALL_COMMAND,
                args.install_timeout,
            )
            note(out)
            if not ok or "UNATTENDED_INSTALL_OK" not in out:
                note("UNATTENDED_INSTALL_FAIL")
                return fail("unattended_install", SystemExit(out[-500:]), guest)
            note("UNATTENDED_INSTALL_OK")
            report.add("unattended_install", True, "UNATTENDED_INSTALL_OK")
            ok, out = ssh_run(key, ssh_port, "root", PATIENT_BOOT_COMMAND, 300)
            if not ok or "PATIENT_BOOT_OK" not in out:
                raise SystemExit(f"could not lengthen the disk timeout: {out[-500:]}")
            # Unmounting the new root can take minutes under emulation.
            ok, out = ssh_run(key, ssh_port, "root", FLUSH_COMMAND, 1800)
            if not ok or "FLUSHED" not in out:
                raise SystemExit(f"could not flush the installed disk: {out[-500:]}")
            ssh_run(key, ssh_port, "root", "systemctl poweroff", 120)
            try:
                wait_guest_exit(guest, timeout=600)
            except subprocess.TimeoutExpired:
                raise SystemExit("the ARM installer did not shut down cleanly") from None
            (WORK / "installed.json").write_text(
                json.dumps(
                    {"install": "UNATTENDED_INSTALL_OK", "commit": report.commit, "source": source}
                )
                + "\n",
                encoding="utf-8",
            )
        except (Exception, SystemExit, KeyboardInterrupt) as exc:
            return fail("unattended_install", exc, guest)

    # The installed disk stays as the installer left it. Suites change the
    # theme, layout, and browser profile, and seal copies the home directory
    # into /etc/skel, so every later boot uses a scratch disk.
    suite_disk = WORK / "up-suite.qcow2"
    vars_suite = WORK / "suite.vars.fd"
    try:
        vm.create_overlay(suite_disk, target.resolve())
        shutil.copy2(vars_install, vars_suite)
    except (Exception, SystemExit) as exc:
        return fail("suite_overlay", exc)

    for suite in ("smoke", "appearance", "apps"):
        note(f"Booting an overlay of the installed aarch64 disk for suite: {suite}")
        guest = None
        try:
            guest = boot([suite_disk], vars_suite, "serial-boot.log")
            if not wait_ssh_user(key, ssh_port, "tester", 900, guest):
                raise SystemExit(f"{suite}: SSH did not come up")
            ok, out = vm.ssh_script(
                key, ssh_port, REPO / "tests" / "vm" / "guest-desktop.sh", "wait-i3", timeout=930
            )
            note(out)
            if not ok or "I3_OK" not in out:
                raise SystemExit(f"{suite}: i3 did not start")
            if suite == "smoke":
                passed = vm.run_smoke_suite(guest, key, ssh_port, report)
            else:
                passed = vm.run_named_suite(suite, key, ssh_port, report)
            if not passed:
                raise SystemExit(f"{suite} suite failed")
            note(f"SUITE_OK {suite}")
            report.add(f"{suite}_suite", True, f"SUITE_OK {suite}")
            try:
                wait_guest_exit(guest)
            except subprocess.TimeoutExpired:
                # The overlay is thrown away, so a forced stop loses nothing.
                note(f"{suite}: guest did not shut down; stopped QEMU")
                guest.terminate()
        except (Exception, SystemExit, KeyboardInterrupt) as exc:
            return fail(f"{suite}_suite", exc, guest)

    note("Booting a clean copy of the installed disk to seal the aarch64 image...")
    seal_disk = WORK / "up-seal.qcow2"
    vars_seal = WORK / "seal.vars.fd"
    guest = None
    try:
        suite_disk.unlink(missing_ok=True)
        seal_disk.unlink(missing_ok=True)
        subprocess.check_call(
            ["cp", "--reflink=auto", "--sparse=always", str(target), str(seal_disk)]
        )
        shutil.copy2(vars_install, vars_seal)
        guest = boot([seal_disk], vars_seal, "serial-seal.log", discard=True)
        if not wait_ssh_user(key, ssh_port, "tester", 900, guest):
            raise SystemExit("seal SSH did not come up")
        ok, out = vm.ssh_script(
            key, ssh_port, REPO / "tests" / "vm" / "check-residue.sh", "", timeout=300
        )
        if not ok or "NO_TEST_RESIDUE" not in out:
            raise SystemExit(f"the disk to seal has test residue: {out[-500:]}")
        note("NO_TEST_RESIDUE")
        report.add("modc.no_residue", True, "NO_TEST_RESIDUE")
        ok, out = vm.ssh_script(
            key, ssh_port, REPO / "tests" / "vm" / "seal-modc.sh", "tester", timeout=3600
        )
        note(out)
        if not ok or "SEAL_MODC_OK" not in out:
            raise SystemExit("seal failed")
        note("SEAL_MODC_OK")
        guest.powerdown()
        try:
            guest.wait_exit(timeout=600)
        except Exception:
            guest.terminate()
    except (Exception, SystemExit, KeyboardInterrupt) as exc:
        return fail("modc.seal", exc, guest)

    output = (args.output or default_output()).resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    partial = output.with_name(output.name + ".partial")
    if partial.exists():
        partial.unlink()
    subprocess.check_call([sys.executable, str(REPO / "tests" / "vm" / "punch-free.py"), str(seal_disk)])
    subprocess.check_call(
        [
            "qemu-img",
            "convert",
            "-c",
            "-O",
            "qcow2",
            "-o",
            "compression_type=zstd",
            str(seal_disk),
            str(partial),
        ]
    )
    log = "\n".join(log_lines)
    if not image_ready(log, partial):
        partial.unlink(missing_ok=True)
        report.add("modc.image", False, "ship checks failed")
        report.write(report_path)
        print("aarch64 image failed the ship checks")
        return 1
    partial.replace(output)
    digest = vm.sha256_file(output)
    sums = output.with_name(output.name + ".sha256")
    sums.write_text(f"{digest}  {output.name}\n", encoding="utf-8")
    report.add("modc.image", True, f"{output} {digest}")
    report.result = "pass"
    report.write(report_path)
    note(f"sha256 {digest}")
    note(f"image {output} ({output.stat().st_size} bytes)")
    return 0


def main() -> int:
    import argparse

    parser = argparse.ArgumentParser(description="Build the Up aarch64 disk image")
    parser.add_argument("--modc-template", action="store_true")
    parser.add_argument(
        "--resume",
        action="store_true",
        help="Reuse the finished install and rerun every suite and the seal",
    )
    parser.add_argument("--print-output", action="store_true")
    parser.add_argument("--print-install-command", action="store_true")
    parser.add_argument("--check-tools", action="store_true")
    parser.add_argument("--cpus", type=int, default=4)
    parser.add_argument("--ram-mb", type=int, default=8192)
    parser.add_argument("--disk-gb", type=int, default=40)
    parser.add_argument("--install-timeout", type=int, default=INSTALL_TIMEOUT)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.print_output:
        print(default_output())
        return 0
    if args.print_install_command:
        print(INSTALL_COMMAND)
        return 0
    if args.check_tools:
        find_aarch64_tools()
        print("aarch64 tools ready")
        return 0
    if not args.modc_template:
        parser.error("pass --modc-template to build the aarch64 image")
    return run_modc(args)


if __name__ == "__main__":
    sys.exit(main())

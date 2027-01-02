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
TARBALL_URL = "http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
WORK = REPO / "tests" / "vm" / "work-modc-arm"
INSTALL_TIMEOUT = 28800
SHIP_MARKERS = (
    "UNATTENDED_INSTALL_OK",
    "SUITE_OK smoke",
    "SUITE_OK appearance",
    "SUITE_OK apps",
    "SEAL_MODC_OK",
)
INSTALL_COMMAND = (
    "UP_ALLOW_UNATTENDED=1 /root/up/install-unattended.sh "
    "--answers /root/up/tests/vm/fixtures/uefi-virtio-arm.conf "
    "--vm-test --disk /dev/vdb --ssh-pubkey /root/up-vm.pub"
)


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


def extract_packages(names: list[str]) -> None:
    root = tools_root()
    pkg_dir = cache_root() / "aarch64-tools" / "pkgs"
    pkg_dir.mkdir(parents=True, exist_ok=True)
    urls = subprocess.check_output(["pacman", "-Sp", *names], text=True).splitlines()
    root.mkdir(parents=True, exist_ok=True)
    for url in urls:
        url = url.strip()
        if not url:
            continue
        pkg = pkg_dir / url.rsplit("/", 1)[-1]
        if not pkg.is_file() or pkg.stat().st_size == 0:
            partial = pkg.with_name(pkg.name + ".partial")
            subprocess.check_call(["curl", "-L", "--fail", "-o", str(partial), url])
            partial.replace(pkg)
        subprocess.check_call(["bsdtar", "-xf", str(pkg), "-C", str(root)])


def ensure_extracted_tools() -> None:
    root = tools_root()
    qemu = root / "usr" / "bin" / "qemu-system-aarch64"
    firmware = root / "usr" / "share" / "edk2" / "aarch64" / "QEMU_EFI.fd"
    mcopy = root / "usr" / "bin" / "mcopy"
    missing = []
    if not (qemu.is_file() and firmware.is_file() and mcopy.is_file()):
        missing.extend(["qemu-system-aarch64", "edk2-aarch64", "mtools"])
    if not gpu_modules_ready():
        missing.extend(
            ["qemu-hw-display-virtio-gpu", "qemu-hw-display-virtio-gpu-pci"]
        )
    if missing:
        extract_packages(missing)


def prepare_qemu_modules() -> None:
    """Extracted qemu does not search the host module directory."""
    if gpu_modules_ready():
        os.environ["QEMU_MODULE_DIR"] = str(gpu_module_dir())


def find_aarch64_tools() -> tuple[Path, Path, Path]:
    code_override = os.environ.get("UP_AARCH64_CODE")
    vars_override = os.environ.get("UP_AARCH64_VARS")
    if code_override or vars_override:
        code = Path(code_override or "")
        variables = Path(vars_override or "")
        if not code.is_file() or not variables.is_file():
            raise SystemExit("aarch64 firmware not found")
    if not shutil.which("qemu-system-aarch64") or not (
        Path("/usr/share/edk2/aarch64/QEMU_EFI.fd").is_file()
    ):
        ensure_extracted_tools()
    elif not gpu_modules_ready():
        ensure_extracted_tools()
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
        "ConnectTimeout=5",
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
                timeout=10,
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


def ensure_tarball() -> Path:
    cache = cache_root()
    cache.mkdir(parents=True, exist_ok=True)
    tarball = cache / TARBALL_NAME
    if not tarball.is_file() or tarball.stat().st_size < 100_000_000:
        partial = tarball.with_name(tarball.name + ".partial")
        subprocess.check_call(["curl", "-L", "--fail", "-o", str(partial), TARBALL_URL])
        partial.replace(tarball)
    sidecar = tarball.with_name(tarball.name + ".md5")
    subprocess.check_call(["curl", "-fsSL", "-o", str(sidecar), TARBALL_URL + ".md5"])
    want = sidecar.read_text(encoding="utf-8").split()[0]
    got = subprocess.check_output(["md5sum", str(tarball)], text=True).split()[0]
    if got != want:
        raise SystemExit(f"Arch Linux ARM tarball md5 mismatch: {got} != {want}")
    return tarball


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


def run_modc(args) -> int:
    vm = load_vm()
    vm.SUITE_TIMEOUT = 1800
    vm.DESKTOP_TIMEOUT = 900
    report = vm.Report("aarch64-modc")
    report_path = REPO / "tests" / "vm" / "reports" / "aarch64-modc.json"
    log_lines: list[str] = []

    def note(line: str) -> None:
        print(line)
        log_lines.append(line)

    try:
        qemu_bin, code, vars_src = find_aarch64_tools()
        display = display_device(qemu_bin)
        report.add("host_tools", True, f"qemu={qemu_bin} display={display}")
    except SystemExit as exc:
        report.add("host_tools", False, str(exc))
        report.write(report_path)
        print(exc)
        return 1

    if WORK.exists():
        shutil.rmtree(WORK)
    WORK.mkdir(parents=True)
    key, pub = vm.generate_ssh_key(WORK)
    tarball = ensure_tarball()
    raw = WORK / "alarm-installer.img"
    build_alarm_disk(tarball, raw, WORK / "disk", pub)
    installer = WORK / "alarm-installer.qcow2"
    subprocess.check_call(["qemu-img", "convert", "-O", "qcow2", str(raw), str(installer)])
    target = WORK / "up-target.qcow2"
    subprocess.check_call(["qemu-img", "create", "-f", "qcow2", str(target), f"{args.disk_gb}G"])

    ssh_port = vm.free_port()
    mon = WORK / "qemu-mon.sock"
    serial_install = WORK / "serial-install.log"
    vars_install = WORK / "install.vars.fd"
    shutil.copy2(vars_src, vars_install)
    note("Starting aarch64 QEMU (Arch Linux ARM, unattended install)...")
    guest = boot_qemu(
        vm,
        qemu_args(
            qemu=qemu_bin,
            ram_mb=args.ram_mb,
            cpus=args.cpus,
            disks=[installer, target],
            code=code,
            variables=vars_install,
            ssh_port=ssh_port,
            work=WORK,
            display=display,
        ),
        serial_install,
        mon,
    )
    try:
        if not wait_ssh_user(key, ssh_port, "root", 900, guest):
            tail = serial_install.read_text(errors="replace")[-1500:]
            raise SystemExit(f"ARM installer SSH did not come up\n{tail}")
        copy_repo(key, ssh_port)
        subprocess.check_call(
            ssh_base(key, ssh_port, "root")
            + ["cat > /root/up-vm.pub"]
            ,
            stdin=pub.open("rb"),
        )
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
            guest.terminate()
            report.add("unattended_install", False, out[-500:])
            report.write(report_path)
            return 1
        note("UNATTENDED_INSTALL_OK")
        report.add("unattended_install", True, "UNATTENDED_INSTALL_OK")
        ssh_run(key, ssh_port, "root", "systemctl poweroff", 30)
        try:
            guest.wait_exit(timeout=120)
        except Exception:
            guest.terminate()
    except Exception as exc:
        guest.terminate()
        report.add("unattended_install", False, str(exc))
        report.write(report_path)
        print(exc)
        return 1

    serial_boot = WORK / "serial-boot.log"
    suites = ("smoke", "appearance", "apps")
    for suite in suites:
        note(f"Booting installed aarch64 disk for suite: {suite}")
        guest = boot_qemu(
            vm,
            qemu_args(
                qemu=qemu_bin,
                ram_mb=args.ram_mb,
                cpus=args.cpus,
                disks=[target],
                code=code,
                variables=vars_install,
                ssh_port=ssh_port,
                work=WORK,
                display=display,
            ),
            serial_boot,
            mon,
        )
        try:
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
                guest.wait_exit(timeout=180)
            except Exception:
                guest.powerdown()
                guest.wait_exit(timeout=60)
        except Exception as exc:
            guest.terminate()
            report.add(f"{suite}_suite", False, str(exc))
            report.write(report_path)
            print(exc)
            return 1

    note("Booting installed disk to seal the aarch64 image...")
    guest = boot_qemu(
        vm,
        qemu_args(
            qemu=qemu_bin,
            ram_mb=args.ram_mb,
            cpus=args.cpus,
            disks=[target],
            code=code,
            variables=vars_install,
            ssh_port=ssh_port,
            work=WORK,
            display=display,
            discard=True,
        ),
        WORK / "serial-seal.log",
        mon,
    )
    try:
        if not wait_ssh_user(key, ssh_port, "tester", 900, guest):
            raise SystemExit("seal SSH did not come up")
        ok, out = vm.ssh_script(
            key, ssh_port, REPO / "tests" / "vm" / "seal-modc.sh", "tester", timeout=3600
        )
        note(out)
        if not ok or "SEAL_MODC_OK" not in out:
            raise SystemExit("seal failed")
        note("SEAL_MODC_OK")
        guest.powerdown()
        try:
            guest.wait_exit(timeout=120)
        except Exception:
            guest.terminate()
    except Exception as exc:
        guest.terminate()
        report.add("modc.seal", False, str(exc))
        report.write(report_path)
        print(exc)
        return 1

    output = (args.output or default_output()).resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    partial = output.with_name(output.name + ".partial")
    if partial.exists():
        partial.unlink()
    subprocess.check_call([sys.executable, str(REPO / "tests" / "vm" / "punch-free.py"), str(target)])
    subprocess.check_call(
        [
            "qemu-img",
            "convert",
            "-c",
            "-O",
            "qcow2",
            "-o",
            "compression_type=zstd",
            str(target),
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

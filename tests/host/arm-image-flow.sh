#!/bin/bash
# Drive the aarch64 image builder with a fake guest. The desktop suites must
# not write to the disk that gets sealed, and a failure must stop the guest.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if python3 -B - "$ROOT" "$tmp" <<'PY'
import argparse
import contextlib
import importlib.util
import io
import shutil
import subprocess
import sys
import types
from pathlib import Path

root, tmp = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests/vm/run-arm.py")
arm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(arm)
real = arm.load_vm()
failed = []


def check(name, cond, detail=""):
    print(("OK  " if cond else "FAIL ") + name + ("" if cond else f" {detail}"))
    if not cond:
        failed.append(name)


# Fake qcow2 files hold text. An overlay starts with "BACKING <path>\n".
def content(path):
    text = Path(path).read_text()
    if text.startswith("BACKING "):
        head, _, rest = text.partition("\n")
        return content(head[8:]) + rest
    return text


def backing(path):
    text = Path(path).read_text()
    return Path(text.split("\n", 1)[0][8:]) if text.startswith("BACKING ") else None


def fake_call(cmd, *a, **k):
    cmd = [str(c) for c in cmd]
    if cmd[:2] == ["qemu-img", "create"]:
        if "-b" in cmd:
            Path(cmd[-1]).write_text(f"BACKING {cmd[cmd.index('-b') + 1]}\n")
        else:
            Path(cmd[-2]).write_text("")
    elif cmd[:2] == ["qemu-img", "convert"]:
        Path(cmd[-1]).write_text(content(cmd[-2]))
    elif cmd[0] == "cp":
        shutil.copyfile(cmd[-2], cmd[-1])
    elif cmd[1].endswith("punch-free.py") or cmd[0] == "ssh":
        pass
    else:
        raise AssertionError(f"unexpected command {cmd}")
    return 0


class Proc:
    def __init__(self, g):
        self.g = g

    def poll(self):
        return None if self.g.alive else 0

    def wait(self, timeout=None):
        if self.g.alive and self.g.stopping and not self.g.hang:
            self.g.alive = False
        if self.g.alive:
            raise subprocess.TimeoutExpired("qemu", timeout)
        return 0


class Guest:
    def __init__(self, disks, variables, discard):
        self.disks, self.vars, self.discard = disks, variables, discard
        self.vars_at_boot = Path(variables).read_text()
        self.alive, self.stopping, self.hang = True, False, False
        self.killed = False
        self.flushed = False
        self.stuck = False
        self.powerdowns = []
        self.proc = Proc(self)

    def wait_exit(self, timeout):
        try:
            return self.proc.wait(timeout)
        except subprocess.TimeoutExpired:
            self.terminate()
            raise

    def terminate(self):
        if self.alive:
            self.killed = True
        self.alive = False

    def powerdown(self):
        self.powerdowns.append(self.alive)
        if not getattr(self, "stuck", False):
            self.stopping, self.hang = True, False


def write(path, text):
    with open(path, "a") as fh:
        fh.write(text + "\n")


def build(case, mode="", resume=False):
    work = tmp / case / "work"
    out = tmp / case / "out.qcow2"
    guests, installs = [], []
    vars_src = tmp / "vars.fd"
    vars_src.write_text("VARS\n")
    tarball = tmp / "tarball"
    tarball.write_text("tar")

    def gen_key(w):
        (w / "id_ed25519").write_text("k")
        (w / "id_ed25519.pub").write_text("p")
        return w / "id_ed25519", w / "id_ed25519.pub"

    def ssh_run(key, port, user, remote, timeout):
        g = guests[-1]
        if "install-unattended.sh" in remote:
            installs.append(1)
            write(g.disks[1], "INSTALLED")
            write(g.vars, "GRUB")
            return True, "UNATTENDED_INSTALL_OK"
        if "default_device_timeout_sec" in remote:
            write(g.disks[1], "PATIENT")
            return (False, "no grub.cfg") if mode == "grub" else (True, "PATIENT_BOOT_OK")
        if "umount" in remote:
            if mode == "flush":
                return False, "TIMEOUT"
            g.flushed = True
            return True, "FLUSHED"
        if "poweroff" in remote:
            g.stopping = True
            g.hang = g.stuck = mode == "stuck"
            return True, ""
        raise AssertionError(remote)

    def ssh_script(key, port, script, arg, timeout=0, env=None):
        g = guests[-1]
        if Path(script).name == "check-residue.sh":
            if mode == "residue":
                return False, "RESIDUE firefox"
            return True, "NO_TEST_RESIDUE"
        if Path(script).name == "seal-modc.sh":
            if mode == "seal":
                write(g.disks[0], "HALFSEALED")
                return False, "boom"
            write(g.disks[0], "SEALED")
            return True, "SEAL_MODC_OK"
        return True, "I3_OK"

    def suite(name):
        g = guests[-1]
        write(g.disks[0], f"SUITE-{name}")
        if mode == "suite" and name == "appearance":
            return False
        g.stopping = True
        g.hang = mode in ("hang", "wedged")
        g.stuck = mode == "wedged"
        return True

    vm = types.SimpleNamespace(
        Report=real.Report,
        generate_ssh_key=gen_key,
        free_port=lambda: 2222,
        ssh_script=ssh_script,
        ssh_cmd=real.ssh_cmd,
        push_live_tools=real.push_live_tools,
        ssh_ok=real.ssh_ok,
        run_smoke_suite=lambda *a: suite("smoke"),
        run_named_suite=lambda name, *a: suite(name),
        create_overlay=real.create_overlay,
        sha256_file=real.sha256_file,
    )
    arm.load_vm = lambda: vm
    arm.WORK = work
    arm.REPORT = tmp / case / "report.json"
    arm.find_aarch64_tools = lambda refresh=False: (Path("qemu"), Path("code"), vars_src)
    arm.display_device = lambda q: "virtio-gpu-pci"
    arm.ensure_tarball = lambda: tarball
    arm.build_alarm_disk = lambda t, d, w, p=None: d.write_text("alarm")
    arm.qemu_args = lambda **k: k
    arm.copy_repo = lambda *a: None
    arm.ssh_run = ssh_run
    arm.wait_ssh_user = lambda key, port, user, t, g=None: not (mode == "ssh" and user == "root")

    def boot(vm, k, serial, mon):
        Path(serial).write_text("")
        guests.append(Guest(k["disks"], k["variables"], k.get("discard", False)))
        return guests[-1]

    arm.boot_qemu = boot
    args = argparse.Namespace(cpus=1, ram_mb=512, disk_gb=1, install_timeout=1, output=out, resume=resume)
    saved = subprocess.check_call
    subprocess.check_call = fake_call
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            try:
                rc = arm.run_modc(args)
            except SystemExit as exc:
                rc = exc.code
    finally:
        subprocess.check_call = saved
    return types.SimpleNamespace(rc=rc, guests=guests, installs=len(installs), out=out,
                                 work=work, log=buf.getvalue(), report=arm.REPORT)


# Never write the real report.
saved_write = real.Report.write
real.Report.write = lambda self, path: saved_write(self, arm.REPORT)

r = build("good")
check("a passing build succeeds", r.rc == 0 and r.out.is_file(), r.log[-600:])
if r.out.is_file():
    image = r.out.read_text()
    check("the image holds the installed, sealed system", "INSTALLED" in image and "SEALED" in image, image)
    check("suite changes stay out of the sealed image", "SUITE-" not in image, image)
    suites, seal = r.guests[1:4], r.guests[4]
    base = r.guests[0].disks[1]
    check("the installed disk stays as installed", base.read_text() == "INSTALLED\nPATIENT\n", base.read_text())
    check("suites share one overlay", len({g.disks[0] for g in suites}) == 1 and suites[0].disks[0] != base)
    check("the seal boot can discard", seal.discard)
    check("the install is flushed to disk before shutdown", r.guests[0].flushed)
    check("later boots keep the install firmware settings",
          all("GRUB" in g.vars_at_boot for g in r.guests[1:]))

for mode in ("ssh", "grub", "flush", "stuck", "suite", "seal", "residue"):
    r = build(mode, mode)
    check(f"{mode} failure stops the guest and writes a report",
          r.rc == 1 and not any(g.alive for g in r.guests) and r.report.is_file() and not r.out.exists(),
          f"rc={r.rc}")

for mode in ("suite", "seal"):
    r = build(mode, resume=True)
    image = r.out.read_text() if r.out.is_file() else ""
    check(f"--resume after a {mode} failure skips the install and reruns every suite",
          r.rc == 0 and r.installs == 0 and len(r.guests) == 4
          and all(f"SUITE_OK {s}" in r.log for s in ("smoke", "appearance", "apps")), r.log[-600:])
    check(f"--resume after a {mode} failure seals a clean disk",
          image == "INSTALLED\nPATIENT\nSEALED\n", image)

for mode in ("ssh", "flush", "stuck"):
    r = build(mode, resume=True)
    check(f"--resume refuses an install that ended with a {mode} failure", r.rc == 1 and not r.guests, f"rc={r.rc}")

tree = tmp / "tree"
for name in ("setup.sh", "tests/vm/efi-fallback.sh", "tests/vm/fixtures/uefi-virtio-arm.conf",
             "tests/vm/guest-apps.sh"):
    (tree / name).parent.mkdir(parents=True, exist_ok=True)
    (tree / name).write_text("one")
arm.REPO = tree
base_digest = arm.source_digest()
(tree / "tests/vm/guest-apps.sh").write_text("two")
check("a changed suite script can resume", arm.source_digest() == base_digest)
(tree / "tests/vm/efi-fallback.sh").write_text("two")
check("a changed installed seal helper cannot resume", arm.source_digest() != base_digest)
arm.REPO = root

r = build("hang", "hang")
check("a slow suite shutdown gets a power button press while the guest runs",
      r.rc == 0 and all(g.powerdowns == [True] and not g.killed for g in r.guests[1:4]),
      str([(g.powerdowns, g.killed) for g in r.guests]))

r = build("wedged", "wedged")
check("a suite guest that never shuts down is stopped and the build goes on",
      r.rc == 0 and all(g.killed for g in r.guests[1:4]), f"rc={r.rc}")

good = "\n".join(["UNATTENDED_INSTALL_OK", "SUITE_OK smoke", "SUITE_OK appearance",
                  "SUITE_OK apps", "SEAL_MODC_OK"])
small = tmp / "small"
small.write_text("x")
check("an image without the residue check is not ready", not arm.image_ready(good, small))
check("an image with the residue check is ready", arm.image_ready(good + "\nNO_TEST_RESIDUE", small))


# Emulated sshd on a busy host can take longer than five seconds to answer.
slow = arm.load_slow_vm()
for cmd in (arm.ssh_base(Path("k"), 22, "tester"), slow.ssh_cmd(Path("k"), 22, "true")):
    check("aarch64 SSH waits a minute for the guest to answer", "ConnectTimeout=60" in cmd)
seen = []
slow_mod = arm.load_slow_vm(lambda: types.SimpleNamespace(
    ssh_cmd=lambda *a, **k: ["ConnectTimeout=5"],
    ssh_ok=lambda key, port, remote, timeout=30, user=None: seen.append(timeout),
    ssh_script=lambda key, port, script, arg, timeout=90, env=None: seen.append(timeout),
    push_live_tools=lambda key, port, timeout=60: seen.append(timeout)))
slow_mod.ssh_ok("k", 1, "true")
slow_mod.ssh_script("k", 1, "s", "a", timeout=30)
slow_mod.ssh_script("k", 1, "s", "a", timeout=3600)
check("short aarch64 SSH commands get more time", seen == [120, 120, 3600])
slow_mod.push_live_tools("k", 1)
check("copying live tools into the aarch64 guest gets more time", seen[-1] >= 600)

sys.exit(1 if failed else 0)
PY
then
	ok "aarch64 build flow"
else
	bad "aarch64 build flow"
fi

mnt="$tmp/mnt"
mkdir -p "$mnt/boot/grub" "$mnt/etc/default"
printf 'GRUB_CMDLINE_LINUX_DEFAULT="loglevel=3 quiet"\nGRUB_CMDLINE_LINUX=""\n' >"$mnt/etc/default/grub"
printf 'menuentry Up {\n\tlinux\t/vmlinuz-linux root=UUID=abc rw  loglevel=3 quiet\n\tinitrd\t/initramfs-linux.img\n}\n' >"$mnt/boot/grub/grub.cfg"
cmd=$(python3 -B - "$ROOT" "$mnt" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("a", sys.argv[1] + "/tests/vm/run-arm.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
print(getattr(m, "PATIENT_BOOT_COMMAND", "false").replace("/mnt", sys.argv[2]))
PY
)
opt=systemd.default_device_timeout_sec=600
if bash -c "$cmd" | grep -q PATIENT_BOOT_OK \
	&& grep -q "^GRUB_CMDLINE_LINUX_DEFAULT=\"loglevel=3 quiet $opt\"$" "$mnt/etc/default/grub" \
	&& grep -q "root=UUID=abc rw  loglevel=3 quiet $opt$" "$mnt/boot/grub/grub.cfg" \
	&& ! grep 'initrd' "$mnt/boot/grub/grub.cfg" | grep -q "$opt"; then
	ok "the aarch64 image waits ten minutes for its disks"
else
	bad "the aarch64 image keeps the short device timeout"
fi
: >"$mnt/boot/grub/grub.cfg"
if bash -c "$cmd" >/dev/null 2>&1; then
	bad "a grub.cfg without a kernel line was accepted"
else
	ok "a grub.cfg without a kernel line stops the build"
fi

residue="$ROOT/tests/vm/check-residue.sh"
home="$tmp/home"
mkdir -p "$home/.config/i3"
echo aetherweft >"$home/.config/up-theme"
echo 'font pango:monospace 8' >"$home/.config/i3/config"
if out=$(HOME="$home" bash "$residue" 2>&1) && [[ "$out" == *NO_TEST_RESIDUE* ]]; then
	ok "a fresh home has no test residue"
else
	bad "a fresh home was reported as dirty: $out"
fi
dirty() {
	local name=$1
	rm -rf "$tmp/dirty"
	cp -a "$home" "$tmp/dirty"
	(cd "$tmp/dirty" && eval "$2")
	if out=$(HOME="$tmp/dirty" bash "$residue" 2>&1) || [[ "$out" != *RESIDUE* ]]; then
		bad "residue check missed $name: $out"
	else
		ok "residue check finds $name"
	fi
}
dirty "a test wallpaper" 'echo /tmp/upsrc/configs/backgrounds/x.jpg >.config/up-background'
dirty "a Firefox profile" 'mkdir -p .config/mozilla/firefox'
dirty "an old Firefox profile" 'mkdir -p .mozilla/firefox'
dirty "a toggled layout" 'echo "default_orientation vertical" >>.config/i3/config'
dirty "nvim test state" 'mkdir -p .local/state/nvim && echo /tmp/up-vm-nvim.txt >.local/state/nvim/main.shada'

if grep -q -- "--exclude='tests/vm/work-modc-arm'" "$ROOT/tests/vm/guest-iso.sh" \
	&& grep -qx 'tests/vm/work-modc-arm/' "$ROOT/.gitignore"; then
	ok "the aarch64 work directory stays out of git and the amd64 installer"
else
	bad "the aarch64 work directory can leak into git or the amd64 installer"
fi

if grep -q 'run-arm.py --modc-template --resume' "$ROOT/tests/vm/README.md"; then
	ok "VM README documents resuming an aarch64 build"
else
	bad "VM README does not document --resume"
fi

exit "$fail"

# Automated VM case: `uefi-virtio`

Installs Up into a QEMU guest, reboots from the virtual disk, then runs
one or more **desktop suites**. Each suite boots the installed disk,
exercises the session, and shuts the guest down.

**Never run `install-unattended.sh` or `guest-iso.sh` on your Omarchy host.**
They wipe the selected disk.

## Host packages

```bash
sudo pacman -S --needed qemu-base qemu-hw-display-virtio-vga edk2-ovmf python curl libarchive openssh
```

KVM must be available (`/dev/kvm`). Installed-disk boots use `virtio-vga-gl` and `egl-headless` when those QEMU modules are present. Otherwise the runner uses `virtio-vga` and `-display none`. The guest session already forces software GL.

## Run the case

From the Up repo:

```bash
# Host checks only (no guest)
python3 tests/vm/run.py --dry-run

# Full install + all desktop suites (15–60+ minutes; ISO cached after first run)
python3 tests/vm/run.py

# Install + Super+Return smoke only
python3 tests/vm/run.py --suites smoke

# Reuse a previous disk (skip pacstrap). Current bin/ + configs/ are
# copied into the guest so --invoke / --font / --image match this tree.
python3 tests/vm/run.py --skip-install --suites appearance,apps

# Confirm the installed desktop comes up, then power off
python3 tests/vm/run.py --skip-install --boot-only

# Cloud-init disk for My Own Data Center (UEFI, guest agent, SSH, no tester login).
# Writes dist/up-<version>-amd64.qcow2 and a .sha256 file. Uses tests/vm/work-modc
# so it does not replace the suite disk. 15–60+ minutes.
python3 tests/vm/run.py --modc-template --cpus 4 --ram-mb 8192 --disk-gb 40

# aarch64 cloud image. Boots an Arch Linux ARM UEFI disk under qemu-system-aarch64,
# installs onto a second disk, runs the desktop suites on an overlay, and seals
# a clean copy of the installed disk.
# Writes dist/up-<version>-aarch64.qcow2 and a .sha256 file.
python3 tests/vm/run-arm.py --modc-template --cpus 4 --ram-mb 8192 --disk-gb 40

# After a failed suite or seal, reuse that install and rerun every suite and
# the seal. Refused when the installed sources have changed.
python3 tests/vm/run-arm.py --modc-template --resume --cpus 4 --ram-mb 8192

# Snapshot whatever is on the disk now as the post-OS base
python3 tests/vm/run.py --skip-install --save-base --boot-only

# Reset to that base, then run appearance (or any suite) on a clean OS
python3 tests/vm/run.py --skip-install --restore-base --suites appearance
```

Useful flags:

| Flag | Meaning |
|---|---|
| `--iso PATH` | Use an existing Arch ISO |
| `--work DIR` | Disk, serial logs, SSH key (default `tests/vm/work`) |
| `--ram-mb 4096` | Guest RAM |
| `--ssh-port 0` | 0 = pick a free localhost port |
| `--suites LIST` | `smoke`, `appearance`, `apps` (default: all three) |
| `--skip-install` | Reuse `tests/vm/work/uefi-virtio.qcow2` (or recreate it from the base) |
| `--boot-only` | Wait for i3 and power off; do not run suites |
| `--save-base` | Freeze the current disk as `uefi-virtio.base.qcow2` (automatic after install) |
| `--restore-base` | Reset the overlay from the base before every suite |
| `--no-restore-base` | Keep a dirty overlay |

## What it does

1. Creates `tests/vm/work/uefi-virtio.qcow2` (VirtIO → `/dev/vda`).
   After a successful OS install that file is promoted to
   `uefi-virtio.base.qcow2` and a thin overlay is used for suites.
2. Boots the Arch ISO kernel with a serial console (no GUI window).
   The kernel cmdline must **not** include `ip=dhcp` — that turns on the
   PXE hook and the live image never starts.
3. Mounts this git tree into the guest (9p) and runs `install-unattended.sh`.
4. Enables SSH + LightDM autologin for user `tester` (password `testervm1`).
5. Reboots **without** the ISO (once per suite).
6. SSHes in, waits for **i3**, then runs the requested suites:
   - **smoke** — Super+Enter via QEMU `sendkey super_l-ret` (xdotool often
     cannot hit i3's grab), confirm Alacritty, type `systemctl poweroff`.
   - **appearance** — `up-switch-theme`, `up-font-chooser`, wallpaper
     select/random from the CLI **and** via `up-system-menu --invoke`,
     then **System → Shutdown** through the menu handler.
   - **apps** — open Alacritty, Firefox, Thunar, nvim, btop; move windows
     between workspaces; toggle split / layout orientation; fullscreen
     on and off; then power off.
   Alacritty needs GL; the guest session sets `LIBGL_ALWAYS_SOFTWARE=1`.
   Installed boots use `virtio-vga-gl` + `egl-headless` when QEMU has
   those modules, and `virtio-vga` with `-display none` otherwise.
7. Writes `tests/vm/reports/uefi-virtio.json` and `latest.txt`.

## Up Linux releases

This is the desired method for an Up Linux release. Each release image
takes the current Arch packages, as long as the checks below pass.

Arch publishes a monthly installer ISO and updates packages often. The
ISO is only the live installer. The installed system comes from
`pacstrap` and `pacman -Syu` against the live mirrors at build time.
`--skip-install` reuses an old disk and must not be used for a release.

1. Compare `~/.cache/up-vm/archlinux-x86_64.iso` with
   `https://geo.mirror.pkgbuild.com/iso/latest/archlinux-x86_64.iso`.
   The builder reuses the cache whenever that file exists. If Arch has
   published a newer monthly ISO, replace the cache so the installer
   matches it.
2. Publish the matching `upquick` package to up-pkgs first. cliamp,
   localsend, xautolock, and upquick are not Arch packages.
3. From this repo, run a full install:

   ```bash
   python3 -u tests/vm/run.py --modc-template --cpus 4 --ram-mb 8192 --disk-gb 40
   ```

   That recreates `tests/vm/work-modc` and pacstraps again.
4. Ship only when the run prints `UNATTENDED_INSTALL_OK`, the smoke,
   appearance, and apps suites pass, the seal prints `SEAL_MODC_OK`,
   and `dist/up-<version>-amd64.qcow2` stays under 2 GiB. A failed
   suite or a failed `pacman -Syu` holds the release. Do not ship an
   older Arch base to get past a failure.
5. An existing machine keeps its disk. Later Arch packages arrive
   through `up-update`.
6. The aarch64 image uses the same ship checks. Build it with
   `python3 -u tests/vm/run-arm.py --modc-template --cpus 4 --ram-mb 8192 --disk-gb 40`.
   Ship `dist/up-<version>-aarch64.qcow2` only when that run prints
   `UNATTENDED_INSTALL_OK`, `SUITE_OK smoke`, `SUITE_OK appearance`,
   `SUITE_OK apps`, `NO_TEST_RESIDUE`, and `SEAL_MODC_OK`, and the file
   stays under 2 GiB. The suites run on an overlay, so their changes never
   reach the sealed image. `tests/vm/work-modc-arm/up-target.qcow2` keeps
   the finished install, and `--resume` reruns the suites and the seal from it.
   The Arch Linux ARM tarball comes over HTTPS and must be signed by the
   build key in `tests/vm/archlinuxarm-builder.asc`. Extracted QEMU and
   firmware packages must carry a valid pacman signature.
   The VM kernel cache is replaced when it does not match the ISO.

## Answers

`tests/vm/fixtures/uefi-virtio.conf` is the unattended answer file
(`disk=auto` becomes `/dev/vda`).

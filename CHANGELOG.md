# Changelog

All notable changes to Up Linux are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.6.10] - 2027-01-01

### Added

- An aarch64 install uses the Arch Linux ARM kernel and UEFI GRUB. BIOS boot on ARM stops before the disk is partitioned.
- A release can publish `up-<version>-aarch64.qcow2` beside the amd64 image. There is still no ARM ISO.
- The aarch64 image build checks the Arch Linux ARM signature, runs its tests on a scratch disk, and refuses to seal a disk that holds test changes.

### Fixed

- An encrypted install unlocks with the initramfs hook the machine uses.
- The SSH passphrase prompt is hidden.
- Update snapshots named `before up-update` keep the newest five.
- A failed default-package install is recorded, and the update still finishes.
- `make-iso.sh` reads the Arch ISO search id.
- A later keybinding replaces an earlier one, and an empty command turns a key off.
- Each account keeps its shortcut overrides when an update rebuilds the keys.
- Keybinding help shows workspace, mode, and renamed shortcuts.
- Obsidian and Docker shortcuts notify when the program is missing.
- A root-written home cache is returned to the account, including a symlinked cache, without following a replaced path.
- Package install refreshes the package list first. A cached package still installs when the refresh fails and the databases did not change.
- The VM runner replaces a cached kernel when it does not match the Arch ISO.

### Changed

- The UpQuick package is 0.6.10-1.

## [0.6.9] - 2026-12-31

### Added

- An AUR install uses yay from the signed Up package repository, shows the PKGBUILD, and asks before installing.

### Fixed

- A theme change keeps a bar on every screen.
- The installer deletes the private password files after the passwords are set.
- Encrypted swap is recorded by partition id.
- The firewall opens SSH only when the SSH server is enabled.
- SSH key generation waits until openssh is installed.
- The login screen configuration is owned by root, and a theme change updates it through a root helper.
- A greeter wallpaper copy stays inside the caller's files and a directory only root can write.
- Seal refuses to finish while a VM-test hook remains.
- `/etc/sudoers.d/wheel` is owned by root and is not writable by the group.

### Changed

- Idle lock starts at login unless it was turned off.
- System upgrades stay on `up-update`.

The UpQuick package stays 0.6.8-1.

## [0.6.8] - 2026-12-30

### Added

- `up-version` prints the installed Up Linux version. `--notify` also shows it on the desktop.
- Setup lists Version, including the UpQuick Setup menu.
- Host tests run in GitHub Actions on pull requests and pushes to `main`.
- `CHANGELOG.md`.
- MIT `LICENSE` and a `NOTICE` file for Omarchy-adapted files.

### Fixed

- `up-version --help` prints usage, unknown arguments exit non-zero, and a missing version file reports `version file not found at <path>`.
- Host tests look for UpQuick and up-pkgs beside the Up tree, with `UPQUICK_ROOT` and `UP_PKGS_ROOT` overrides.
- Host tests fail when Python cairo or ffmpeg is missing, instead of skipping.
- The GHCup installer downloads the bootstrap script, checks its SHA256, then lets GHCup install the toolchain and set PATH. The default install stays in `~/.ghcup`.
- Clearing the last desk workspace name empties the names file.
- `configs/polybar/launch.sh` and `bin/up-crash-watch` use `set -euo pipefail`.
- Docs and the crash-diagnosis skill name `up-version`.

### Changed

- Installed VM tests boot with the QEMU display the host has (#7).

## [0.6.7] - 2026-12-30

- Printers, scanners, media codecs, snapshots before updates, and fingerprint unlock are installed.
- Updates use the signed up-pkgs repository.
- Night light, clipboard history, and automatic GPU drivers are included.
- Logout, reboot, and poweroff ask for confirmation.
- The UpQuick package is 0.6.7-1.

## [0.6.6] - 2026-12-25

- Night light tints virtio displays evenly.
- The UpQuick package is 0.6.6-1.

## [0.6.5] - 2026-12-25

- Printers, scanners, media codecs, snapshots, fingerprint unlock, signed up-pkgs updates, night light, clipboard history, and automatic GPU drivers.
- The UpQuick package is 0.6.5-1.

## [0.6.4] - 2026-12-21

- Card choices stay until the command succeeds.
- The lid action is applied to logind without a password.
- The UpQuick package is 0.6.4-1.

## [0.6.3] - 2026-12-19

- The Displays sheet groups arrangement, position, scale, and workspace numbering.
- A mirrored picture keeps one bar and one desk of 10 workspaces.
- Super+E opens workspace edit.
- The UpQuick package is 0.6.3-1.

## [0.6.2] - 2026-12-19

- The login screen keeps an Up still.
- Separate and Single share one workspace pool.
- Display covers layout, scale, and a 12-second Keep or Revert.
- The UpQuick package is 0.6.2-1.

## [0.6.1] - 2026-12-18

- Display covers workspace layout, interface scale, and monitor placement.
- The UpQuick package is 0.6.1-1.

## [0.6.0] - 2026-12-18

- The bar has Display and Bluetooth cards.
- The installed image drops the compiler toolchain and unused packages.
- The UpQuick package is 0.6.0-1.

## [0.5.2] - 2026-12-17

- Select opens the current mode's background pictures.
- The UpQuick package is 0.5.2-1.

## [0.5.1] - 2026-12-17

- The menu follows the desktop theme, takes the keyboard, and starts its actions.
- The UpQuick package is 0.5.1-1.

## [0.5.0] - 2026-12-17

- The menu is an Up Quick plugin.
- The UpQuick package is 0.5.0-1.

## [0.4.0] - 2026-12-16

- Setup opens a plugin store, and a new install takes default plugins from calledtoconstruct/up-plugins.
- The Go menu is a plugin. Super+Space opens it. Super+Alt+Space opens Apps.
- The ISO starts the guided installer.

## [0.3.0] - 2026-12-16

- The session bar is UpQuick.
- The theme switcher writes `~/.config/upquick/theme.json`.

## [0.2.0-dev] - 2026-12-16

- First public cloud image with the UpQuick session bar.

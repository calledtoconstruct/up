# UX Blockers and Critical Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the blocker and major UX findings so daily pickers, Quick Start, and the installer tell the truth, and the critical desktop and install traps stop.

**Architecture:** Shared helpers (`up_dmenu`, launch wrappers) keep leftover pickers working. Installer state files distinguish complete, cancelled, and failed. Host tests grep and source the scripts; they do not run the real installer.

**Tech Stack:** bash, host tests in `tests/host/`, pacman package lists, i3 keybindings.

**Spec:** `docs/superpowers/specs/2026-12-30-ux-blockers-critical.md`

## Global Constraints

- Do not run `bootstrap.sh`, `install.sh`, `install-unattended.sh`, or `setup.sh`.
- Host tests live in `tests/host/` and must be safe on this development machine.
- `--invoke system/Shutdown` stays prompt-free for the VM suites.
- Password minimum is 8 characters.
- Unattended pacstrap retries 3 times, then fails.
- Progress total is 27. Displayed percent is capped at 100.
- `-y` does not reboot. `--reboot` is required for an automatic reboot.
- Migrations are numbered, idempotent, and do not write their own `.done` file.

## Review Focus

- A cancelled install must not print Installation Complete.
- `--invoke system/Shutdown` must still power off in guest tests.
- `up-screen-record --start none` must not print `local: can only be used in a function`.
- First boot must not warn when the report only contains empty `FAILED_*` arrays.
- `up-update -y` with a needed reboot must not call reboot.

---

### Task 1: Host tests for the new behavior

**Files:**
- Create: `tests/host/ux-blockers.sh`
- Create: `tests/host/ux-critical.sh`

- [ ] Write host tests that fail on the current tree for every spec item that can be checked without a live desktop.
- [ ] Run `bash tests/host/ux-blockers.sh` and `bash tests/host/ux-critical.sh` and confirm they fail.
- [ ] Commit the failing tests with the spec and plan.

### Task 2: Shared picker and Quick Start

**Files:**
- Create: `configs/scripts/up-dmenu.sh`
- Create: `bin/up-dmenu`
- Create: `migrations/009-install-rofi.sh`
- Modify: leftover `rofi -dmenu` callers, `package-groups.sh`, `dunstrc`, `quickstart.sh`, `bin/up-quickstart`

- [ ] Implement `up_dmenu` and point the leftover pickers at it.
- [ ] Add `rofi` to `SYSTEM_PACKAGES` and migration 009.
- [ ] Open Quick Start in alacritty when there is no TTY.
- [ ] Re-run the blocker host test.

### Task 3: Installer truth and recovery

**Files:**
- Modify: `configs/scripts/input-watcher.sh`, `bootstrap.sh`, `install.sh`, `install-unattended.sh`, `install-iso.sh`, `iso-live.sh`, `setup.sh`, `package-groups.sh`, `progress-bar-watcher.sh`, `state-utils.sh`

- [ ] Cancelled and failed installs show the matching screen.
- [ ] Unattended pacstrap retries, then fails.
- [ ] Password, timezone, keyboard, locale, network, disk default, Ctrl+C, progress, ISO wait, ISO SSH, ISO timezone, and essential retry match the spec.
- [ ] Re-run the host tests.

### Task 4: Desktop critical fixes

**Files:**
- Modify: `system-menu.sh`, keybindings, launch wrappers, `up-agent`, `up-pkg-remove`, `up-update`, `update-finish.sh`, `up-screen-record`, `first-boot-notification.sh`, help, Quick Start, INSTALL.md, README.md

- [ ] Power confirm, missing-app notices, docs, AUR yay bootstrap, remove confirm, Add User terminal, plugin copy, lock hint, update reboot flag, screen-record `--start`, first-boot warning.
- [ ] Run every `tests/host/*.sh` script.
- [ ] Commit, push, and open the pull request.

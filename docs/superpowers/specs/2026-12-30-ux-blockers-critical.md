# UX blockers and critical fixes

This spec covers the blocker and major findings from the 2026-12-30 Up Linux UX scan. Minor findings stay out of scope. "Critical" here means those major findings.

Host checks live in `tests/host/`. Do not run `install.sh`, `bootstrap.sh`, `install-unattended.sh`, or `setup.sh` on this development machine.

## Blockers

### Daily pickers use the UpQuick shell

`rofi` was removed from the default package lists on purpose when the desktop menu moved to UpQuick. Help, background select, screen record, idle lock, power profile, layout, ready sound, default-agent pick, and dunst actions still called `rofi -dmenu`.

A shared picker, `up_dmenu`, is the only list-picker entry point those tools use.

1. If `DISPLAY` is set and the UpQuick bar is running, `up_dmenu` runs `upquick --pick` with the prompt. That picker uses the same theme as the bar and menus.
2. Otherwise, if `DISPLAY` is set and `alacritty` and `fzf` are on PATH, it opens `alacritty` running `fzf`.
3. Otherwise, if a controlling terminal can be opened, it prints the numbered options there and reads the choice from that terminal. Options arrive on stdin, so the choice cannot be read from that same stream. With no terminal, it returns no selection.

`rofi` stays out of the package lists. No migration installs it. `configs/dunst/dunstrc` points `dmenu` at the helper. INSTALL.md names UpQuick as the bar and the menus.

### Quick Start is visible from the desktop

`up-quickstart` and `quickstart.sh` write to stdout. Super+Shift+H, Learn → Quick Start, and the welcome action launch them with no TTY.

When stdout is not a TTY and `DISPLAY` is set, Quick Start opens `alacritty` with a pager. When stdout is a TTY, the current pager path stays.

### A cancelled install does not look successful

`wait_for_installation` returns when `install_cancelled.txt` exists. The next call is always `show_welcome`, which prints Installation Complete and offers reboot.

If the install was cancelled, the input pane prints that the install was cancelled, names `/var/log/up/install.log`, and does not offer reboot as success.

### A failed chroot setup does not hang the TUI

`bootstrap.sh` runs `arch-chroot … setup.sh` under `set -e` and writes `install_complete.txt` only after success. A setup failure writes neither complete nor cancelled, so the input pane waits forever.

On chroot failure, bootstrap writes `install_failed.txt` with a short reason. The input pane prints that the install failed, names the log, and does not offer reboot as success. Unattended bootstrap exits non-zero.

### Unattended pacstrap failure exits

`bootstrap.sh` waits on `read_input "pacstrap_retry"`. Unattended mode does not run `input-watcher.sh`, so a pacstrap failure waits forever.

When `UP_UNATTENDED=1`, pacstrap retries up to three times with a short pause, then writes `install_failed.txt` and exits 1. Interactive installs still ask retry or exit.

## Critical

### Power actions ask first

System → Logout, Restart, and Shutdown run immediately. Super+Ctrl+Q already asks.

Interactive menu choices ask for `yes` before logout, reboot, or poweroff. Cancel is the default. The live UpQuick menu runs the same helper. `up-system-menu --invoke system/Logout|Restart|Shutdown` still runs the action with no prompt, because the VM suites use `--invoke`.

### Missing shortcut apps say so

Super+Shift+O runs `obsidian`. Super+Shift+D opens `docker.desktop`, which runs `lazydocker`. Neither app is installed by default.

Those launches go through a wrapper that `notify-send`s when the binary is missing, and exits 1.

### Workspace chords are documented

Super+1 through Super+9 arm a digit. Super release or two seconds commits it. Super+0 alone does nothing. Super+1 then Super+0 reaches workspace 10.

Quick Start and INSTALL.md state that chord. Super+0 stays a second digit.

### Passwords shorter than 8 characters are rejected

The installer prints "minimum 8 characters" and then accepts any matching pair, including empty.

User and root passwords must be at least 8 characters. The error says so. `install-iso.sh` uses the same minimum.

### A mistyped timezone is asked again

An invalid region or city number currently becomes UTC.

The picker stays open until the user chooses a real timezone. UTC is used only when `timedatectl list-timezones` itself fails.

### Keyboard and locale are collected

The installer never asks for keyboard layout or locale. Locale is always `en_US.UTF-8`.

Before passwords, the installer asks for a console keymap (default `us`) and a locale (default `en_US.UTF-8`). It applies the keymap on the live ISO with `loadkeys` when that command exists. `setup.sh` writes `/etc/vconsole.conf` with that keymap, writes `/etc/X11/xorg.conf.d/00-keyboard.conf` with the matching X layout (`uk` becomes `gb`, and a name such as `de-latin1` becomes `de`), and writes the chosen locale.

Unattended and `install-iso.sh` default to `us` and `en_US.UTF-8` unless the answers file sets `keymap` and `locale`.

### The installer checks the network first

`install.sh` can collect every answer and wipe the disk before pacstrap discovers there is no network.

Before tmux, `install.sh` requires a default route. If there is none, it prints Ethernet and `iwctl` steps and exits 1.

### Progress stays at or below 100 percent

`calculate_total_steps` totals 19. `setup.sh` later writes 22 through 27.

The shared total is 27. The progress watcher caps the displayed percent at 100.

### Ctrl+C cancel requires the word cancel

Any reply except `continue` or `c` currently cancels.

Only `cancel` cancels. `continue` or `c` resumes. Anything else asks again.

### Disk default is an internal disk

The recommended disk is the largest block device. Enter accepts it.

The recommended disk is the largest non-removable disk. Removable disks are marked in the table. If every disk is removable, the largest disk stays the default.

### The Up ISO wait screen explains WiFi

`iso-live.sh` only says "Plug in a cable."

The wait screen also prints `iwctl` station connect steps.

### ISO fast path does not enable SSH unasked

`install-iso.sh` writes `ssh_setup=yes`. The interactive installer defaults to no.

`install-iso.sh` writes `ssh_setup=no` unless `--ssh` is passed.

### ISO fast path does not silently use UTC

`install-iso.sh` writes `timezone=UTC`.

Without `--yes`, it asks for a timezone and defaults to UTC only when the user presses Enter. With `--yes`, UTC stays the default unless `--timezone` is passed.

### Essential retry failure is not ignored

After the user chooses retry, failed essential packages are installed with `|| true`, then the installer returns 0.

After retry, remaining failures prompt again. Unattended retry that still fails writes `install_failed.txt` and exits 1.

### First boot warns only when something failed

`first-boot-notification.sh` greps `FAILED_|failed`. The install report always contains empty `FAILED_ESSENTIAL=(` and `FAILED_SERVICES=()`.

The warning appears only when a `FAILED_*` array contains at least one quoted name on that line or a following line, or a line starts with `FAILED:`.

### up-agent names the real shortcut

The error text says Super+Alt+Space → Setup → Agent. Super+Alt+Space opens Apps.

The text says Super+Space → Setup → Agent.

### AUR install can bootstrap yay

Install → AUR currently says yay is missing.

When yay is missing, the AUR menu action runs `install-yay.sh` in a terminal, then `up-pkg-aur-install` if yay is then available.

### Help and INSTALL.md match the live shortcuts

Help says Super+Shift+R to restart i3. INSTALL.md lists Super+Shift+T and a rofi launcher.

Restart i3 is Super+Ctrl+R. The monitor is Super+Ctrl+O. Super+Alt+Space opens the Apps menu. INSTALL.md documents the workspace chord and names UpQuick as the bar and the menus.

### Help names the real theme path

Help says theme files live in `~/.config/up/themes/`.

Help says vendor themes live under `/usr/local/share/up/configs/themes/` and the active theme is stored in `~/.config/up/config`.

### User docs describe the Up ISO

README and INSTALL.md only describe Arch ISO plus git clone.

Both documents add the Up ISO path: boot the ISO, wait for the network, and use the guided `install.sh` that `iso-live.sh` starts. `install-iso.sh` is documented as the named-disk fast path.

### Package remove asks once more

After fzf, Enter runs `pacman -Rns --noconfirm`.

The script prints the selected packages and requires `yes` before pacman runs.

### Add User keeps the terminal open

Add User runs `alacritty -e sudo up-add-user`, which closes when the script ends.

It uses the same "Press Enter to close" terminal helper as Install and Update.

### Missing plugin tools do not send people to clone a repo

Plugins and Bar order tell the user to clone `up-plugins`.

When `up-store` or `up-bar-order` is missing, the terminal says the tool is not installed on this system.

### Lock tells the user what to do

Lock falls back to `i3lock -c 000000` with no hint.

Before that fallback, `notify-send` says the screen is locked and to type the password and press Enter.

### `up-update -y` does not reboot by itself

`-y` currently takes the recommended finish action, which reboots after a kernel upgrade.

`-y` still skips update confirmation. When a reboot is needed, `-y` prints that a reboot is needed and does not reboot. `--reboot` is the explicit flag that allows an automatic reboot. Bar restart may still happen under `-y`.

### `up-screen-record --start` works

`--start` uses `local` at script level and exits 1.

`--start` uses a normal variable and can start a recording.

## Remaining after the UpQuick correction

UpQuick is the live shell. `rofi` stays uninstalled. These items were still open after the first pass.

### Install fails when the shell is missing

If the up-pkgs repo is unavailable, setup warns and continues. The desktop then has no bar, and Super+Space cannot open the menu.

When `upquick` is not installed after the Up packages step, setup exits 1. Bootstrap reports the install as failed.

### Docs name UpQuick as the shell

ARCHITECTURE.md still says Super+Alt+Space is Rofi/drun, and the theme list still names a Rofi launcher. Help still lists a Rofi launcher theme. The stock i3 config still sets `$menu` to `rofi -show drun`. INSTALL.md omits Super+Ctrl+Alt+R and lists Super+Space twice.

Those files name UpQuick, the Apps menu, and the live reload chord.

### Graphical help is a readable page

After a topic is chosen, help pipes the topic body through the list picker, so each line becomes a choice.

The topic list still uses the picker. The chosen topic opens as text. When stdout is a terminal, the page stays in `less -R` so a desktop Help window does not close after printing.

### Large lists and a missing bar still pick in the shell

`upquick --pick` accepts at most 256 rows and currently requires a running bar.

When more than 256 rows arrive, `up_dmenu` uses the fzf fallback. When the bar is down, `upquick --pick` starts a temporary shell picker and exits after the choice. `upquick --pick` exits 0 for a choice, 1 for cancel, and 2 when it cannot run. Cancel does not open a second picker. Exit 2 falls back to fzf or the numbered prompt.

### Session confirm stays in the shell

Logout, reboot, and poweroff open Alacritty and ask the user to type `yes`.

When the UpQuick picker can run, the helper asks with `upquick --pick` using Confirm and Cancel. A cancel leaves the action unconfirmed. If the picker cannot run, the helper falls back to the terminal or Alacritty prompt. `--yes` stays prompt-free.

### Screen record uses the primary display and asks before stop

Recording uses the first xrandr geometry. Opening the tool again while recording stops immediately.

Recording uses the primary output geometry and offset. Opening the tool while recording shows the picker, with Stop as a choice. Start refuses while a recording is already running, so the first capture stays stoppable.

## Out of scope

Minor scan findings and a live desktop click-through.

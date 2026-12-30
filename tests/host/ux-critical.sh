#!/bin/bash
# Host-safe checks for the UX critical (major) fixes.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

need() {
	local file="$1"
	local pattern="$2"
	local label="$3"
	if [ -f "$ROOT/$file" ] && grep -Eq -- "$pattern" "$ROOT/$file"; then
		ok "$label"
	else
		bad "$label"
	fi
}

need bin/up-session-action 'Type yes to' \
	"session action helper asks first"
need configs/scripts/system-menu.sh 'up-session-action' \
	"system menu power actions use the session helper"
upquick_requests=""
for candidate in "$ROOT/../upquick/src/data/requests.cc"; do
	if [ -f "$candidate" ]; then
		upquick_requests="$candidate"
		break
	fi
done
if [ -n "$upquick_requests" ]; then
	if grep -q 'up-session-action", "logout"' "$upquick_requests" \
		&& grep -q 'up-session-action", "reboot"' "$upquick_requests" \
		&& grep -q 'up-session-action", "poweroff"' "$upquick_requests"; then
		ok "live UpQuick power actions use the session helper"
	else
		bad "live UpQuick power actions still skip confirmation"
	fi
else
	ok "UpQuick sources are not on this machine"
fi
need bin/up-launch-or-notify 'is not installed' \
	"missing shortcut apps notify"
need configs/keybindings.toml 'up-launch-or-notify' \
	"Obsidian bind uses the missing-app wrapper"
need configs/local/share/applications/docker.desktop 'up-launch-or-notify' \
	"Docker desktop file uses the missing-app wrapper"
need configs/scripts/quickstart.sh 'Super \+ 1 then Super \+ 0' \
	"Quick Start documents workspace chords"
need docs/INSTALL.md 'Super \+ 1 then Super \+ 0' \
	"INSTALL.md documents workspace chords"
need configs/scripts/input-watcher.sh 'password_too_short|at least 8 characters' \
	"installer rejects short passwords"
need configs/scripts/input-watcher.sh 'Invalid selection. Please try again' \
	"timezone picker asks again"
if grep -q 'Invalid selection. Using UTC' "$ROOT/configs/scripts/input-watcher.sh"; then
	bad "invalid timezone still falls back to UTC"
else
	ok "invalid timezone does not silently become UTC"
fi
need configs/scripts/input-watcher.sh 'write_answer "keymap"' \
	"installer asks for a keyboard layout"
need configs/scripts/input-watcher.sh 'write_answer "locale"' \
	"installer asks for a locale"
need setup.sh 'KEYMAP=' \
	"setup writes the chosen keymap"
need setup.sh 'read_input "locale"' \
	"setup reads the chosen locale"
need install.sh 'No network yet' \
	"install.sh checks the network first"
need install.sh 'echo 27' \
	"progress total is 27"
need configs/scripts/progress-bar-watcher.sh 'percentage" -gt 100' \
	"progress watcher caps the percent"
need configs/scripts/input-watcher.sh 'Please enter continue or cancel' \
	"Ctrl+C cancel requires an explicit reply"
need configs/scripts/input-watcher.sh 'removable' \
	"disk table marks removable media"
need iso-live.sh 'iwctl' \
	"ISO wait screen explains WiFi"
need install-iso.sh 'SSH_SETUP="no"' \
	"ISO fast path leaves SSH off by default"
need install-iso.sh '--timezone' \
	"ISO fast path accepts a timezone"
need configs/scripts/package-groups.sh 'still_failed' \
	"essential retry re-checks failures"
need configs/scripts/first-boot-notification.sh 'install_report_has_failures' \
	"first boot uses a real failure check"
need setup.sh 'XKB_LAYOUT' \
	"setup maps the console keymap to an X layout"
report_tmp=$(mktemp)
eval "$(sed -n '/^install_report_has_failures()/,/^}/p' "$ROOT/configs/scripts/first-boot-notification.sh")"
cat >"$report_tmp" <<'EOF'
FAILED_ESSENTIAL=(
)
FAILED_SERVICES=(
)
EOF
if install_report_has_failures "$report_tmp"; then
	bad "first boot warns on empty failure arrays"
else
	ok "first boot stays quiet when the failure arrays are empty"
fi
cat >"$report_tmp" <<'EOF'
FAILED_ESSENTIAL=(
    "linux-firmware"
)
FAILED_SERVICES=(
)
EOF
if install_report_has_failures "$report_tmp"; then
	ok "first boot sees a quoted package on the next report line"
else
	bad "first boot missed a multiline package failure"
fi
rm -f "$report_tmp"
if grep -q "FAILED_|failed" "$ROOT/configs/scripts/first-boot-notification.sh"; then
	bad "first boot still matches the word failed"
else
	ok "first boot does not match the word failed"
fi
need bin/up-agent 'Super\+Space → Setup → Agent' \
	"up-agent names Super+Space"
if grep -q 'Super+Alt+Space → Setup' "$ROOT/bin/up-agent"; then
	bad "up-agent still points Setup at Super+Alt+Space"
else
	ok "up-agent does not point Setup at Super+Alt+Space"
fi
need bin/up-pkg-aur-install 'install-yay.sh' \
	"AUR install can bootstrap yay"
need bin/up-help 'Super\+Ctrl\+R' \
	"help restarts i3 with the live shortcut"
if grep -q 'Super+Shift+R' "$ROOT/bin/up-help"; then
	bad "help still says Super+Shift+R"
else
	ok "help no longer says Super+Shift+R"
fi
need bin/up-help '/usr/local/share/up/configs/themes' \
	"help names the vendor theme path"
need bin/up-help 'less -R' \
	"graphical help stays open in a pager"
need docs/INSTALL.md 'Up ISO' \
	"INSTALL.md documents the Up ISO"
need README.md 'Up ISO' \
	"README documents the Up ISO"
need bin/up-pkg-remove 'Type yes to remove' \
	"package remove asks for yes"
need bin/up-pkg-install 'pacman -Slq \| .*up-dmenu' \
	"package install fallback pipes package names to the picker"
need bin/up-pkg-aur-install 'yay -Slqa \| .*up-dmenu' \
	"AUR install fallback pipes package names to the picker"
need bin/up-pkg-remove 'pacman -Qq \| .*up-dmenu' \
	"package remove fallback pipes installed names to the picker"
need bin/up-add-user 'Press Enter to close' \
	"add user waits before the window closes"
need configs/scripts/system-menu.sh 'not installed on this system' \
	"missing plugin tools do not ask to clone a repo"
need configs/scripts/system-menu.sh 'Type your password and press Enter' \
	"lock fallback tells the user what to do"
need bin/up-update '--reboot' \
	"up-update has an explicit reboot flag"
need configs/scripts/update-finish.sh 'AUTO_REBOOT' \
	"finish step does not reboot on -y alone"
need bin/up-screen-record 'audio="\$\{2:-none\}"' \
	"screen-record --start uses a normal variable"

if grep -q 'local audio=' "$ROOT/bin/up-screen-record"; then
	bad "screen-record --start still uses local at script level"
else
	ok "screen-record --start does not use local at script level"
fi

if grep -q 'Rofi/drun' "$ROOT/docs/ARCHITECTURE.md" || grep -q 'Rofi launcher theme' "$ROOT/bin/up-help"; then
	bad "docs still name rofi as the live launcher"
else
	ok "docs name UpQuick as the live shell"
fi
need docs/ARCHITECTURE.md 'Apps menu' \
	"ARCHITECTURE.md names Super+Alt+Space as the Apps menu"
need docs/INSTALL.md 'Super \+ Ctrl \+ Alt \+ R' \
	"INSTALL.md documents the i3 reload chord"
if awk '/^### Keybindings/,/^## Configuration/' "$ROOT/docs/INSTALL.md" | grep -c 'Super + Space' | grep -qx 1; then
	ok "INSTALL.md lists Super+Space once"
else
	bad "INSTALL.md still repeats Super+Space"
fi
if grep -q 'set \$menu    rofi' "$ROOT/configs/i3/config"; then
	bad "stock i3 config still points \$menu at rofi"
else
	ok "stock i3 config does not point \$menu at rofi"
fi
if grep -q 'HELP_TOPICS\[\$topic\].*up_dmenu' "$ROOT/bin/up-help"; then
	bad "graphical help still turns topic text into picker rows"
else
	ok "graphical help shows the topic as text"
fi
need configs/scripts/up-dmenu.sh '256' \
	"picker falls back when a list is longer than UpQuick accepts"
need bin/up-session-action 'upquick --pick' \
	"session confirm uses the UpQuick picker"
need bin/up-session-action 'pick_status' \
	"session confirm falls back when the picker cannot run"
need bin/up-screen-record 'primary = 1' \
	"screen record uses the primary display"
if grep -q 'if is_recording; then' "$ROOT/bin/up-screen-record" \
	&& grep -A2 'if is_recording; then' "$ROOT/bin/up-screen-record" | grep -q 'stop_recording'; then
	bad "opening screen record while recording still stops immediately"
else
	ok "opening screen record while recording asks first"
fi
if awk '/^start_recording\(\)/,/^}/' "$ROOT/bin/up-screen-record" | grep -q 'is_recording'; then
	ok "starting a second recording is refused"
else
	bad "start_recording can overwrite an active recording"
fi
upquick_main=""
for candidate in "$ROOT/../upquick/src/main.cc"; do
	if [ -f "$candidate" ]; then
		upquick_main="$candidate"
		break
	fi
done
if [ -n "$upquick_main" ]; then
	if grep -q 'run_temporary_pick' "$upquick_main" && grep -q 'QApplication' "$upquick_main"; then
		ok "upquick --pick can start a temporary shell"
	else
		bad "upquick --pick still requires a running bar"
	fi
	if grep -q 'return 2' "$upquick_main"; then
		ok "upquick --pick reports when it cannot run"
	else
		bad "upquick --pick uses one exit status for cancel and failure"
	fi
else
	ok "UpQuick sources are not on this machine"
fi

if [ "$fail" -ne 0 ]; then
	echo "ux-critical: FAIL"
	exit 1
fi
echo "ux-critical: OK"

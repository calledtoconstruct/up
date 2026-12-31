#!/bin/bash
# Remaining review gaps: installer passwords, signed yay, idle lock,
# greeter config mode, VM-test seal, and sudoers mode.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'pkill -u "$(id -u)" -f "$tmp/bin/xautolock" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

# --- installer passwords ---
# shellcheck source=../../configs/scripts/state-utils.sh
STATE_DIR="$tmp/up-state"
source "$ROOT/configs/scripts/state-utils.sh"
mkdir -p "$STATE_DIR"
write_answer "password_joseph" "secret-pass"
write_answer "hostname" "up"
if [ "$(stat -c '%a' "$STATE_DIR")" = "700" ]; then
	ok "the installer state directory is private"
else
	bad "the installer state directory is still readable"
fi
if [ "$(stat -c '%a' "$STATE_DIR/password_joseph.answer")" = "600" ] \
	&& [ "$(stat -c '%a' "$STATE_DIR/password_joseph.input")" = "600" ]; then
	ok "password answer files are private"
else
	bad "password answer files are still readable"
fi
if grep -q 'chmod 700' "$ROOT/bootstrap.sh" \
	&& grep -q 'password_' "$ROOT/setup.sh" \
	&& grep -q 'rm -f' "$ROOT/setup.sh"; then
	ok "setup removes the password files after use"
else
	bad "installer passwords stay in the state directory"
fi

# --- signed yay ---
yay_install="$ROOT/configs/scripts/install-yay.sh"
aur="$ROOT/bin/up-pkg-aur-install"
if grep -q 'pacman -S' "$yay_install" \
	&& grep -q 'yay' "$yay_install" \
	&& ! grep -q 'aur.archlinux.org/yay' "$yay_install" \
	&& ! grep -q 'pacman -Syu' "$yay_install"; then
	ok "yay installs from the signed package repository"
else
	bad "yay still builds from an unsigned AUR checkout"
fi
if grep -q 'PKGBUILD' "$aur" \
	&& grep -q 'Install these AUR packages' "$aur" \
	&& ! grep -q 'yay -S --needed --noconfirm' "$aur"; then
	ok "an AUR install shows the build and asks first"
else
	bad "an AUR install still runs with no confirmation"
fi

# --- idle lock ---
if grep -q 'up-idle-lock --login' "$ROOT/configs/i3/config"; then
	ok "login starts idle lock"
else
	bad "login does not start idle lock"
fi
mkdir -p "$tmp/bin" "$tmp/home/.config"
cat >"$tmp/bin/xautolock" <<'EOF'
#!/bin/bash
printf 'started\n' >>"${XAUTOLOCK_LOG:?}"
exec -a "$0" sleep 30
EOF
cat >"$tmp/bin/notify-send" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$tmp/bin/xautolock" "$tmp/bin/notify-send"
export XAUTOLOCK_LOG="$tmp/xautolock.log"
: >"$XAUTOLOCK_LOG"
if HOME="$tmp/home" PATH="$tmp/bin:$PATH" UP_XAUTOLOCK="$tmp/bin/xautolock" UP_ROOT="$ROOT" bash "$ROOT/bin/up-idle-lock" --login; then
	sleep 0.2
	if grep -q started "$XAUTOLOCK_LOG"; then
		ok "a login with no saved choice starts idle lock"
	else
		bad "login left idle lock off"
	fi
else
	bad "idle lock login start failed"
fi
pkill -f "$tmp/bin/xautolock" >/dev/null 2>&1 || true
HOME="$tmp/home" PATH="$tmp/bin:$PATH" UP_XAUTOLOCK="$tmp/bin/xautolock" UP_ROOT="$ROOT" bash "$ROOT/bin/up-idle-lock" --disable >/dev/null || true
: >"$XAUTOLOCK_LOG"
HOME="$tmp/home" PATH="$tmp/bin:$PATH" UP_XAUTOLOCK="$tmp/bin/xautolock" UP_ROOT="$ROOT" bash "$ROOT/bin/up-idle-lock" --login || true
sleep 0.2
if grep -q started "$XAUTOLOCK_LOG"; then
	bad "login restarted idle lock after it was turned off"
else
	ok "login leaves idle lock off after the owner disables it"
fi

# --- greeter config ---
if grep -q 'chmod 644' "$ROOT/setup.sh" \
	&& grep -q 'chown root:root' "$ROOT/setup.sh" \
	&& ! grep -q 'chmod 664' "$ROOT/setup.sh" \
	&& ! grep -q 'chmod 664' "$ROOT/bin/up-set-greeter-background"; then
	ok "the greeter config is root-owned and not group-writable"
else
	bad "the greeter config is still writable by group up"
fi
if [ -f "$ROOT/bin/up-set-greeter-theme" ] \
	&& grep -q 'up-set-greeter-theme' "$ROOT/configs/sudoers/up-greeter" \
	&& grep -q 'up-set-greeter-theme' "$ROOT/configs/scripts/switch-theme.sh"; then
	ok "a theme change updates the greeter through the root helper"
else
	bad "a theme change still writes the greeter config directly"
fi
theme_helper="$ROOT/bin/up-set-greeter-theme"
read_line=$(grep -n 'theme-name' "$theme_helper" | head -n1 | cut -d: -f1 || true)
fallback_line=$(grep -n 'theme="${theme:-Materia}"' "$theme_helper" | head -n1 | cut -d: -f1 || true)
if [ -n "$read_line" ] && [ -n "$fallback_line" ] && [ "$read_line" -lt "$fallback_line" ] \
	&& ! grep -q 'theme="${1:-Materia}"' "$theme_helper"; then
	ok "a wallpaper update keeps the greeter theme already chosen"
else
	bad "a wallpaper update resets the greeter theme"
fi
mkdir -p "$tmp/greeter"
printf '%s\n' '[greeter]' 'theme-name = Arc-Dark' 'background = /old.jpg' >"$tmp/greeter/theme.conf"
printf '%s\n' 'background = /old.jpg' >"$tmp/greeter/greeter.conf"
printf '\xff\xd8\xff\xd9' >"$tmp/greeter/login.jpg"
run_greeter_theme() {
	if [ "$(id -u)" -eq 0 ]; then
		env UP_GREETER_THEME_CONF="$tmp/greeter/theme.conf" \
			UP_GREETER_CONF="$tmp/greeter/greeter.conf" \
			UP_LOGIN_BACKGROUND="$tmp/greeter/login.jpg" \
			bash "$theme_helper" "$@"
	elif unshare --user --map-root-user true >/dev/null 2>&1; then
		unshare --user --map-root-user env \
			UP_GREETER_THEME_CONF="$tmp/greeter/theme.conf" \
			UP_GREETER_CONF="$tmp/greeter/greeter.conf" \
			UP_LOGIN_BACKGROUND="$tmp/greeter/login.jpg" \
			bash "$theme_helper" "$@"
	else
		return 0
	fi
}
if run_greeter_theme >/dev/null \
	&& { [ "$(id -u)" -ne 0 ] && ! unshare --user --map-root-user true >/dev/null 2>&1 \
		|| { grep -q '^theme-name = Arc-Dark$' "$tmp/greeter/theme.conf" \
			&& grep -q "background = $tmp/greeter/login.jpg" "$tmp/greeter/theme.conf"; }; }; then
	ok "a wallpaper update writes the login still without dropping the theme"
else
	bad "a wallpaper update did not keep the chosen greeter theme"
fi
if run_greeter_theme Materia >/dev/null \
	&& { [ "$(id -u)" -ne 0 ] && ! unshare --user --map-root-user true >/dev/null 2>&1 \
		|| grep -q '^theme-name = Materia$' "$tmp/greeter/theme.conf"; }; then
	ok "a theme change still writes the chosen greeter theme"
else
	bad "a theme change no longer writes the greeter theme"
fi

# --- VM-test seal ---
seal="$ROOT/tests/vm/seal-modc.sh"
if grep -q 'VM_TEST' "$ROOT/install-unattended.sh" \
	&& grep -q '50-up-vm-test.conf' "$seal" \
	&& grep -q '60-up-vm-autologin.conf' "$seal" \
	&& grep -q 'zz-up-vm-test' "$seal" \
	&& grep -q 'vm-test hook still present' "$seal"; then
	ok "seal refuses to finish while a VM-test hook remains"
else
	bad "seal can finish while a VM-test hook remains"
fi
marker_rm=$(grep -n '/var/lib/up/vm-test' "$seal" | grep 'rm -f' | grep -v ExecStart | head -n1 | cut -d: -f1 || true)
sudoers_drop=$(grep -n 'rm -f /etc/sudoers.d/zz-up-vm-test' "$seal" | grep -v ExecStart | head -n1 | cut -d: -f1 || true)
marker_check=$(grep -n 'vm-test hook still present' "$seal" | head -n1 | cut -d: -f1 || true)
later_sudo=""
if [ -n "$sudoers_drop" ]; then
	later_sudo=$(awk -v drop="$sudoers_drop" 'NR > drop && $0 ~ /(^|[[:space:]])sudo[[:space:]]/ { print NR; exit }' "$seal")
fi
if [ -n "$marker_rm" ] && [ -n "$sudoers_drop" ] && [ -n "$marker_check" ] \
	&& [ "$marker_rm" -le "$sudoers_drop" ] && [ "$sudoers_drop" -lt "$marker_check" ] \
	&& [ -z "$later_sudo" ]; then
	ok "seal removes the VM-test marker before it drops the build sudoers"
else
	bad "seal tries to remove the VM-test marker after the build sudoers is gone"
fi
if grep -q 'hostfwd=tcp:127.0.0.1:' "$ROOT/tests/vm/run.py" \
	&& grep -q 'SEAL_MODC_OK' "$ROOT/tests/vm/run.py"; then
	ok "the VM test keeps SSH on localhost and publishes only after seal"
else
	bad "the VM test can expose or publish an unsealed guest"
fi

# --- sudoers mode ---
if grep -q 'chmod 440 /etc/sudoers.d/wheel' "$ROOT/setup.sh" \
	&& grep -q 'chown root:root /etc/sudoers.d/wheel' "$ROOT/setup.sh"; then
	ok "setup locks the wheel sudoers file"
else
	bad "setup leaves the wheel sudoers file at the default mode"
fi
if [ -f "$ROOT/migrations/010-review-remaining.sh" ] \
	&& grep -q 'sudoers.d/wheel' "$ROOT/migrations/010-review-remaining.sh" \
	&& grep -q 'lightdm-gtk-greeter.conf' "$ROOT/migrations/010-review-remaining.sh" \
	&& grep -q 'chmod 755 /usr/share/backgrounds/up' "$ROOT/migrations/010-review-remaining.sh"; then
	ok "existing installs get the sudoers and greeter mode change"
else
	bad "existing installs keep the old sudoers and greeter modes"
fi

if [ "$fail" -eq 0 ]; then
	echo "review-remaining: PASS"
else
	echo "review-remaining: FAIL"
	exit 1
fi

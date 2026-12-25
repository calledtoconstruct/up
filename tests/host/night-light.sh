#!/bin/bash
# Night light is a saved display setting. redshift is installed, and the
# command turns the filter on or off without opening a picker.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

# shellcheck source=../../configs/scripts/package-groups.sh
source "$ROOT/configs/scripts/package-groups.sh"

in_list() {
	local needle="$1"
	local list="$2"
	# shellcheck disable=SC2086
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

if in_list redshift "$SYSTEM_PACKAGES"; then
	ok "redshift is a system package"
else
	bad "redshift missing from SYSTEM_PACKAGES"
fi
if in_list redshift "$AUR_PACKAGES"; then
	bad "redshift is listed from the AUR"
else
	ok "redshift is not an AUR package"
fi

helper="$ROOT/bin/up-night-light"
if [ -x "$helper" ]; then
	ok "up-night-light is executable"
else
	bad "up-night-light is missing"
fi

if grep -q 'rofi' "$helper"; then
	bad "up-night-light still opens rofi"
else
	ok "up-night-light does not open rofi"
fi

mkdir -p "$tmp/bin" "$tmp/home/.config/up"
cat >"$tmp/bin/redshift" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${REDSHIFT_LOG:?}"
exit 0
EOF
cat >"$tmp/bin/notify-send" <<'EOF'
#!/bin/bash
exit 0
EOF
cat >"$tmp/bin/rofi" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${ROFI_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/redshift" "$tmp/bin/notify-send" "$tmp/bin/rofi"

export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"
unset XDG_CONFIG_HOME
export REDSHIFT_LOG="$tmp/redshift.log"
export ROFI_LOG="$tmp/rofi.log"
: >"$REDSHIFT_LOG"
: >"$ROFI_LOG"

bash "$helper" --on
if grep -F -- '-O 3500' "$REDSHIFT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "on" ]; then
	ok "night light on applies a warm temperature and saves the setting"
else
	bad "night light on did not apply and save: $(tr '\n' ' ' <"$REDSHIFT_LOG") state=$(cat "$HOME/.config/up/night-light" 2>/dev/null || true)"
fi
if [ -s "$ROFI_LOG" ]; then
	bad "night light on opened rofi"
fi

: >"$REDSHIFT_LOG"
bash "$helper" --on
if grep -F -- '-O 3500' "$REDSHIFT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "on" ]; then
	ok "night light on stays on"
else
	bad "a second on turned night light off"
fi

status=$(bash "$helper" --status)
if [ "$status" = "on" ]; then
	ok "status reports on"
else
	bad "status was $status"
fi

: >"$REDSHIFT_LOG"
bash "$helper" --off
if grep -E -- '(^| )-x( |$)' "$REDSHIFT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "off" ]; then
	ok "night light off resets the display and saves the setting"
else
	bad "night light off did not reset: $(tr '\n' ' ' <"$REDSHIFT_LOG")"
fi

: >"$REDSHIFT_LOG"
printf 'on\n' >"$HOME/.config/up/night-light"
bash "$helper" --restore
if grep -F -- '-O 3500' "$REDSHIFT_LOG" >/dev/null; then
	ok "restore reapplies a saved on setting"
else
	bad "restore did not reapply night light"
fi

if grep -F 'up-night-light --restore' "$ROOT/configs/i3/config" >/dev/null; then
	ok "the session restores night light at login"
else
	bad "i3 does not restore night light"
fi

if grep -F 'redshift' "$ROOT/migrations/007-night-light-clipboard.sh" >/dev/null \
	&& grep -F 'clipnotify' "$ROOT/migrations/007-night-light-clipboard.sh" >/dev/null; then
	ok "migration 007 installs redshift and clipnotify"
else
	bad "migration 007 does not install redshift and clipnotify"
fi

panel="$ROOT/../upquick/plugins/monitors/main.js"
if [ -f "$panel" ] && grep -F 'Night Light' "$panel" >/dev/null && grep -F 'night-light' "$panel" >/dev/null; then
	ok "the display panel has a night light setting"
else
	bad "the display panel has no night light setting"
fi

# Virtio ignores RandR gamma, so night light also paints a warm tint there.
# A display whose gamma is applied keeps the redshift path alone.
mkdir -p "$tmp/bin" "$tmp/sys/bus/pci/devices/0000:00:01.0"
cat >"$tmp/bin/up-night-light-tint" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${TINT_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/up-night-light-tint"
export TINT_LOG="$tmp/tint.log"
: >"$TINT_LOG"
printf '0x1af4\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/vendor"
: >"$REDSHIFT_LOG"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --on
if grep -F -- '--on' "$TINT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "on" ]; then
	ok "night light on a virtio display also starts the visible tint"
else
	bad "virtio night light did not start the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
: >"$TINT_LOG"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --off
if grep -F -- '--off' "$TINT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "off" ]; then
	ok "night light off stops the visible tint"
else
	bad "virtio night light off did not stop the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
: >"$TINT_LOG"
printf '0x8086\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/vendor"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --on
if [ ! -s "$TINT_LOG" ]; then
	ok "night light on a gamma display does not start the virtio tint"
else
	bad "a non-virtio display started the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
bash "$helper" --off >/dev/null

tint="$ROOT/bin/up-night-light-tint"
if [ -x "$tint" ]; then
	ok "up-night-light-tint is executable"
else
	bad "up-night-light-tint is missing"
fi

# blur method none plus a rule that turns blur back on crashes picom.
rules="$ROOT/configs/picom/rules.conf"
if grep -F 'blur-background = true' "$rules" >/dev/null; then
	bad "picom rules turn blur back on"
else
	ok "picom rules leave blur to the compositor profile"
fi

hostcc="$ROOT/../upquick/src/menu/host.cc"
stamp="$ROOT/../upquick/src/bar/controller.cc"
if grep -F 'action == "night-light"' "$hostcc" >/dev/null; then
	ok "the display panel reloads after night light"
else
	bad "the display panel does not reload after night light"
fi
if grep -F 'desk_file("night-light")' "$stamp" >/dev/null; then
	ok "a night light change refreshes the screens snapshot"
else
	bad "the screens snapshot ignores the night light file"
fi

if [ "$fail" -ne 0 ]; then
	echo "night-light: FAIL"
	exit 1
fi
echo "night-light: OK"

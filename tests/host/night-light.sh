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

if [ "$fail" -ne 0 ]; then
	echo "night-light: FAIL"
	exit 1
fi
echo "night-light: OK"

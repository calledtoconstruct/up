#!/bin/bash
# Host-safe checks for the UX blocker fixes.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

# shellcheck source=../../configs/scripts/package-groups.sh
source "$ROOT/configs/scripts/package-groups.sh"

in_list() {
	local needle="$1"
	local list="$2"
	local p
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

if in_list rofi "$SYSTEM_PACKAGES"; then
	ok "rofi is a default system package"
else
	bad "rofi is missing from SYSTEM_PACKAGES"
fi

if [ -x "$ROOT/migrations/009-install-rofi.sh" ]; then
	ok "migration 009 installs rofi"
else
	bad "migrations/009-install-rofi.sh is missing"
fi

if [ -f "$ROOT/configs/scripts/up-dmenu.sh" ]; then
	ok "shared picker helper exists"
else
	bad "configs/scripts/up-dmenu.sh is missing"
fi

for script in \
	bin/up-help \
	bin/up-select-desktop-image \
	bin/up-screen-record \
	bin/up-idle-lock \
	bin/up-power-profile \
	bin/up-layout-toggle \
	bin/up-ready-sound \
	bin/up-default-agent-pick
do
	if grep -q 'rofi -dmenu' "$ROOT/$script"; then
		bad "$script still calls rofi -dmenu directly"
	else
		ok "$script does not call rofi -dmenu directly"
	fi
	if grep -q 'up.dmenu\|up_dmenu' "$ROOT/$script"; then
		ok "$script uses the shared picker"
	else
		bad "$script does not use the shared picker"
	fi
done

if grep -q 'up-dmenu' "$ROOT/configs/dunst/dunstrc"; then
	ok "dunst actions use the shared picker"
else
	bad "dunstrc still points dmenu at rofi"
fi

picker_out=$(printf '%s\n' keybindings themes | setsid bash -c 'source "$1"; up_dmenu "Help topic:"' _ "$ROOT/configs/scripts/up-dmenu.sh" 2>/dev/null || true)
if [ -z "$picker_out" ]; then
	ok "picker without a terminal does not take the first option"
else
	bad "picker without a terminal returned: $picker_out"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat >"$tmp/bin/alacritty" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"${QUICKSTART_LOG:?}"
EOF
chmod +x "$tmp/bin/alacritty"
export QUICKSTART_LOG="$tmp/quickstart.log"
export PATH="$tmp/bin:$PATH"
export DISPLAY=":0"
bash "$ROOT/configs/scripts/quickstart.sh" >"$tmp/qs.out" 2>"$tmp/qs.err" || true
if [ -f "$QUICKSTART_LOG" ] && grep -q quickstart "$QUICKSTART_LOG"; then
	ok "Quick Start opens a terminal when there is no TTY"
else
	bad "Quick Start did not open a terminal without a TTY"
fi

if grep -q 'show_cancelled' "$ROOT/configs/scripts/input-watcher.sh"; then
	ok "cancelled install has its own input-pane ending"
else
	bad "input-watcher still treats cancel as success"
fi

if grep -q 'install_failed.txt' "$ROOT/bootstrap.sh" \
	&& grep -q 'show_failed' "$ROOT/configs/scripts/input-watcher.sh"; then
	ok "setup failure is reported to the input pane"
else
	bad "setup failure still leaves the installer waiting"
fi

if grep -q 'UP_UNATTENDED' "$ROOT/bootstrap.sh" \
	&& grep -q 'PACSTRAP_TRIES' "$ROOT/bootstrap.sh"; then
	ok "unattended pacstrap retries, then fails"
else
	bad "unattended pacstrap can still wait forever"
fi

if [ "$fail" -ne 0 ]; then
	echo "ux-blockers: FAIL"
	exit 1
fi
echo "ux-blockers: OK"

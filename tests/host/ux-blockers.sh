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

if in_list rofi "$SYSTEM_PACKAGES" || in_list rofi "$ESSENTIAL_PACKAGES"; then
	bad "rofi is back in the default package lists"
else
	ok "rofi stays out of the default package lists"
fi

if [ -e "$ROOT/migrations/009-install-rofi.sh" ]; then
	bad "a migration still installs rofi"
else
	ok "no migration installs rofi"
fi

if grep -q 'upquick --pick\|--pick' "$ROOT/configs/scripts/up-dmenu.sh"; then
	ok "shared picker uses UpQuick"
else
	bad "shared picker does not use UpQuick"
fi

if grep -q 'rofi' "$ROOT/configs/scripts/up-dmenu.sh"; then
	bad "shared picker still calls rofi"
else
	ok "shared picker does not call rofi"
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

pick_tmp=$(mktemp -d)
mkdir -p "$pick_tmp/bin"
cat >"$pick_tmp/bin/upquick" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >"${PICK_LOG:?}"
cat >"${PICK_IN:?}"
printf 'themes\n'
EOF
cat >"$pick_tmp/bin/rofi" <<'EOF'
#!/bin/bash
printf 'rofi\n' >>"${ROFI_LOG:?}"
exit 1
EOF
chmod +x "$pick_tmp/bin/upquick" "$pick_tmp/bin/rofi"
# A renamed copy of sleep exits on Ubuntu: that coreutils picks the tool from the file name.
cp /bin/bash "$pick_tmp/upquick"
chmod +x "$pick_tmp/upquick"
"$pick_tmp/upquick" -c 'while :; do sleep 30; done' &
pick_bar=$!
export PICK_LOG="$pick_tmp/pick.log"
export PICK_IN="$pick_tmp/pick.in"
export ROFI_LOG="$pick_tmp/rofi.log"
: >"$ROFI_LOG"
pick_choice=$(printf '%s\n' keybindings themes | PATH="$pick_tmp/bin:$PATH" DISPLAY=":0" bash -c 'source "$1"; up_dmenu "Help topic:"' _ "$ROOT/configs/scripts/up-dmenu.sh" || true)
kill "$pick_bar" >/dev/null 2>&1 || true
wait "$pick_bar" 2>/dev/null || true
if [ "$pick_choice" = "themes" ] && grep -q -- '--pick' "$PICK_LOG" && [ ! -s "$ROFI_LOG" ]; then
	ok "live picker asks UpQuick and leaves rofi unused"
else
	bad "live picker did not use UpQuick: choice=${pick_choice:-empty} log=$(cat "$PICK_LOG" 2>/dev/null || true)"
fi
rm -rf "$pick_tmp"

cancel_tmp=$(mktemp -d)
mkdir -p "$cancel_tmp/bin"
cat >"$cancel_tmp/bin/upquick" <<'EOF'
#!/bin/bash
exit 1
EOF
cat >"$cancel_tmp/bin/alacritty" <<'EOF'
#!/bin/bash
printf 'alacritty\n' >>"${CANCEL_LOG:?}"
EOF
cat >"$cancel_tmp/bin/fzf" <<'EOF'
#!/bin/bash
printf 'fzf\n' >>"${CANCEL_LOG:?}"
EOF
chmod +x "$cancel_tmp/bin/upquick" "$cancel_tmp/bin/alacritty" "$cancel_tmp/bin/fzf"
export CANCEL_LOG="$cancel_tmp/cancel.log"
: >"$CANCEL_LOG"
printf '%s\n' keybindings themes | PATH="$cancel_tmp/bin:$PATH" DISPLAY=":0" bash -c 'source "$1"; up_dmenu "Help topic:"' _ "$ROOT/configs/scripts/up-dmenu.sh" >/dev/null 2>&1 || true
if [ ! -s "$CANCEL_LOG" ]; then
	ok "cancelling the UpQuick picker does not open a second picker"
else
	bad "cancelling the UpQuick picker opened a fallback: $(cat "$CANCEL_LOG")"
fi
rm -rf "$cancel_tmp"

miss_tmp=$(mktemp -d)
mkdir -p "$miss_tmp/bin"
cat >"$miss_tmp/bin/upquick" <<'EOF'
#!/bin/bash
exit 2
EOF
cat >"$miss_tmp/bin/alacritty" <<'EOF'
#!/bin/bash
printf 'alacritty\n' >>"${MISS_LOG:?}"
EOF
cat >"$miss_tmp/bin/fzf" <<'EOF'
#!/bin/bash
printf 'fzf\n' >>"${MISS_LOG:?}"
EOF
chmod +x "$miss_tmp/bin/upquick" "$miss_tmp/bin/alacritty" "$miss_tmp/bin/fzf"
export MISS_LOG="$miss_tmp/miss.log"
: >"$MISS_LOG"
printf '%s\n' keybindings themes | PATH="$miss_tmp/bin:$PATH" DISPLAY=":0" bash -c 'source "$1"; up_dmenu "Help topic:"' _ "$ROOT/configs/scripts/up-dmenu.sh" >/dev/null 2>&1 || true
if grep -q alacritty "$MISS_LOG"; then
	ok "a picker that cannot run still falls back"
else
	bad "a picker that cannot run skipped the fallback"
fi
rm -rf "$miss_tmp"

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

if grep -q 'pacman -Q upquick' "$ROOT/setup.sh" && grep -q 'upquick is required' "$ROOT/setup.sh"; then
	ok "setup fails when the UpQuick shell is missing"
else
	bad "setup can finish without the UpQuick shell"
fi

if [ "$fail" -ne 0 ]; then
	echo "ux-blockers: FAIL"
	exit 1
fi
echo "ux-blockers: OK"

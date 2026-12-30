#!/bin/bash
# The greeter helper may copy only a real image that stays inside an allowed tree.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

helper="$ROOT/configs/scripts/greeter-path.sh"
if [ ! -f "$helper" ]; then
	bad "greeter path helper is missing"
	echo "greeter-background: FAIL"
	exit 1
fi

# shellcheck source=../../configs/scripts/greeter-path.sh
source "$helper"

home="$tmp/home/joseph"
mkdir -p "$home" "$tmp/backgrounds"
printf 'secret\n' >"$tmp/secret"
# Minimal JPEG header so an image check can accept a real wallpaper.
printf '\xff\xd8\xff\xd9' >"$home/wall.jpg"
ln -s "$tmp/secret" "$home/escape.jpg"
printf '\xff\xd8\xff\xd9' >"$tmp/backgrounds/login.jpg"

export UP_GREETER_HOME_ROOT="$tmp/home"
export UP_GREETER_BACKGROUND_ROOTS="$tmp/backgrounds"

if greeter_source_ok "$home/wall.jpg"; then
	ok "a home image is accepted"
else
	bad "a home image was refused"
fi

if greeter_source_ok "$home/escape.jpg"; then
	bad "a symlink out of home was accepted"
else
	ok "a symlink out of home is refused"
fi

if greeter_source_ok "$tmp/home/../secret"; then
	bad "a parent path was accepted"
else
	ok "a parent path is refused"
fi

if greeter_source_ok "$tmp/secret"; then
	bad "a file outside the allowed trees was accepted"
else
	ok "a file outside the allowed trees is refused"
fi

printf 'not-an-image\n' >"$home/notes.txt"
if greeter_source_ok "$home/notes.txt"; then
	bad "a non-image file was accepted"
else
	ok "a non-image file is refused"
fi

resolve_line=$(grep -n 'realpath -e' "$ROOT/bin/up-set-greeter-background" | head -n1 | cut -d: -f1)
check_line=$(grep -n 'greeter_source_ok "$src"' "$ROOT/bin/up-set-greeter-background" | head -n1 | cut -d: -f1)
copy_line=$(grep -n 'cp -f "$src"' "$ROOT/bin/up-set-greeter-background" | head -n1 | cut -d: -f1)
if [ -n "$resolve_line" ] && [ -n "$check_line" ] && [ -n "$copy_line" ] \
	&& [ "$resolve_line" -lt "$check_line" ] && [ "$check_line" -lt "$copy_line" ] \
	&& [ "$(grep -c 'realpath -e' "$ROOT/bin/up-set-greeter-background")" -eq 1 ]; then
	ok "the greeter helper copies the path it checked"
else
	bad "the greeter helper still trusts a path prefix"
fi

if grep -q 'chown -R root:root /usr/local/share/up' "$ROOT/setup.sh" \
	&& grep -q 'chown -R root:root' "$ROOT/bin/up-update"; then
	ok "install and update keep the vendor tree owned by root"
else
	bad "the vendor tree can stay owned by the desktop user"
fi

if [ "$fail" -eq 0 ]; then
	echo "greeter-background: PASS"
else
	echo "greeter-background: FAIL"
	exit 1
fi

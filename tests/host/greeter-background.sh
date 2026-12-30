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
mkdir -p "$tmp/home/other"
printf '\xff\xd8\xff\xd9' >"$tmp/home/other/private.jpg"
if UP_GREETER_HOME_ROOT="$home" greeter_source_ok "$tmp/home/other/private.jpg"; then
	bad "another account's image was accepted"
else
	ok "another account's image is refused"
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

resolve_line=$(grep -n 'realpath -e' "$ROOT/bin/up-set-greeter-background" | head -n1 | cut -d: -f1 || true)
check_line=$(grep -n 'greeter_source_ok "$src"' "$ROOT/bin/up-set-greeter-background" | head -n1 | cut -d: -f1 || true)
copy_line=$(grep -n 'greeter_copy_image "$src"' "$ROOT/bin/up-set-greeter-background" | head -n1 | cut -d: -f1 || true)
if [ -n "$resolve_line" ] && [ -n "$check_line" ] && [ -n "$copy_line" ] \
	&& [ "$resolve_line" -lt "$check_line" ] && [ "$check_line" -lt "$copy_line" ] \
	&& [ "$(grep -c 'realpath -e' "$ROOT/bin/up-set-greeter-background")" -eq 1 ] \
	&& ! grep -q 'cp -f "$src"' "$ROOT/bin/up-set-greeter-background"; then
	ok "the greeter helper copies the path it checked"
else
	bad "the greeter helper still trusts a path prefix"
fi

copy_dir="$tmp/backgrounds/copy"
mkdir -p "$copy_dir"
printf '\xff\xd8\xff\xd9' >"$copy_dir/wall.jpg"
printf 'secret\n' >"$copy_dir/secret"
if declare -F greeter_copy_image >/dev/null \
	&& greeter_copy_image "$copy_dir/wall.jpg" "$copy_dir/current.jpg" \
	&& cmp -s "$copy_dir/wall.jpg" "$copy_dir/current.jpg"; then
	ok "the greeter copy writes the checked image"
else
	bad "the greeter copy did not write the checked image"
fi
rm -f "$copy_dir/wall.jpg"
ln -s "$copy_dir/secret" "$copy_dir/wall.jpg"
if declare -F greeter_copy_image >/dev/null \
	&& ! greeter_copy_image "$copy_dir/wall.jpg" "$copy_dir/current.jpg" \
	&& cmp -s "$copy_dir/current.jpg" <(printf '\xff\xd8\xff\xd9'); then
	ok "the greeter copy refuses a source swapped to a symlink"
else
	bad "the greeter copy followed a source symlink"
fi
rm -f "$copy_dir/wall.jpg" "$copy_dir/current.jpg"
ln -s "$copy_dir/secret" "$copy_dir/current.jpg"
printf '\xff\xd8\xff\xd9' >"$copy_dir/wall.jpg"
if declare -F greeter_copy_image >/dev/null \
	&& greeter_copy_image "$copy_dir/wall.jpg" "$copy_dir/current.jpg" \
	&& [ ! -L "$copy_dir/current.jpg" ] \
	&& grep -qx secret "$copy_dir/secret"; then
	ok "the greeter copy replaces a destination symlink"
else
	bad "the greeter copy wrote through a destination symlink"
fi
outside="$tmp/outside"
mkdir -p "$tmp/home/joseph/pics" "$outside"
printf '\xff\xd8\xff\xd9' >"$outside/wall.jpg"
rm -rf "$tmp/home/joseph/pics"
ln -s "$outside" "$tmp/home/joseph/pics"
rm -f "$copy_dir/current.jpg"
if declare -F greeter_copy_image >/dev/null \
	&& ! UP_GREETER_BACKGROUND_ROOTS="$tmp/backgrounds" UP_GREETER_HOME_ROOT="$tmp/home" \
		greeter_copy_image "$tmp/home/joseph/pics/wall.jpg" "$copy_dir/current.jpg" \
	&& [ ! -e "$copy_dir/current.jpg" ]; then
	ok "the greeter copy refuses a parent directory swapped to a symlink"
else
	bad "the greeter copy followed a redirected parent directory"
fi
chmod 775 "$copy_dir"
printf '\xff\xd8\xff\xd9' >"$copy_dir/wall.jpg"
if declare -F greeter_copy_image >/dev/null \
	&& ! greeter_copy_image "$copy_dir/wall.jpg" "$copy_dir/current.jpg"; then
	ok "the greeter copy refuses a group-writable destination directory"
else
	bad "the greeter copy wrote into a group-writable directory"
fi
chmod 755 "$copy_dir"
if grep -q 'install -d -m 755 -o root -g root /usr/share/backgrounds/up' "$ROOT/setup.sh" \
	&& grep -q 'chmod 755 "$dest_dir"' "$ROOT/bin/up-set-greeter-background" \
	&& grep -q 'chmod 755 /usr/share/backgrounds/up' "$ROOT/migrations/010-greeter-background-dir.sh"; then
	ok "the greeter wallpaper directory is not group-writable"
else
	bad "the greeter wallpaper directory can still be rewritten by group up"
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

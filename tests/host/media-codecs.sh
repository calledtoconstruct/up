#!/bin/bash
# Desktop playback needs the common GStreamer plugin set. ffmpeg stays.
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
	# shellcheck disable=SC2086
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

if in_list ffmpeg "$SYSTEM_PACKAGES"; then
	ok "ffmpeg stays installed"
else
	bad "ffmpeg missing from SYSTEM_PACKAGES"
fi

for pkg in gst-libav gst-plugin-pipewire gst-plugin-va \
	gst-plugins-bad gst-plugins-base gst-plugins-good gst-plugins-ugly; do
	if in_list "$pkg" "$SYSTEM_PACKAGES"; then
		ok "$pkg is a system package"
	else
		bad "$pkg missing from SYSTEM_PACKAGES"
	fi
	if in_list "$pkg" "$AUR_PACKAGES"; then
		bad "$pkg is listed from the AUR"
	fi
done

mig="$ROOT/migrations/005-desktop-extras.sh"
if [ -x "$mig" ] && grep -q 'gst-plugins-ugly' "$mig" && grep -q 'gst-libav' "$mig"; then
	ok "migration 005 installs media codecs"
else
	bad "migration 005 does not install media codecs"
fi

if [ "$fail" -ne 0 ]; then
	echo "media-codecs: FAIL"
	exit 1
fi
echo "media-codecs: OK"

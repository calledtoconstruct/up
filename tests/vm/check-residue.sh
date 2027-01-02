#!/bin/bash
# Run inside the installed guest before sealing. Seal copies this home into
# /etc/skel, so nothing the desktop suites write may be here.
set -uo pipefail

found=0
residue() {
	echo "RESIDUE $1"
	found=1
}

if [ ! -s "$HOME/.config/i3/config" ]; then
	echo "check-residue: $HOME has no i3 config"
	exit 2
fi

# The suites run from /tmp/upsrc and write /tmp/up-vm-* files.
for path in "$HOME/.config" "$HOME/.local/state"; do
	[ -d "$path" ] || continue
	hits=$(grep -rlIE '/tmp/(upsrc|up-vm-)' "$path" 2>/dev/null | head -5)
	[ -z "$hits" ] || residue "$hits"
done

# The apps suite starts Firefox and toggles the layout.
for path in .mozilla .config/mozilla; do
	[ ! -e "$HOME/$path" ] || residue "$HOME/$path"
done
if grep -qE '^[[:space:]]*default_orientation[[:space:]]' "$HOME/.config/i3/config"; then
	residue "default_orientation in $HOME/.config/i3/config"
fi

[ "$found" -eq 0 ] || exit 1
echo "NO_TEST_RESIDUE"

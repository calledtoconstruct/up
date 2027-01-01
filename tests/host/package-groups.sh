#!/bin/bash
# Shipped apps come from up-pkgs, not the AUR.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../../configs/scripts/package-groups.sh
source "$ROOT/configs/scripts/package-groups.sh"

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

in_list() {
	local needle="$1"
	local list="$2"
	# shellcheck disable=SC2086
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

for pkg in xautolock localsend cliamp upquick; do
	if in_list "$pkg" "$UP_PACKAGES"; then
		ok "$pkg is an up-pkgs package"
	else
		bad "$pkg missing from UP_PACKAGES"
	fi
	if in_list "$pkg" "$AUR_PACKAGES" || in_list "$pkg" "$APPLICATION_PACKAGES" || in_list "${pkg}-bin" "$APPLICATION_PACKAGES"; then
		bad "$pkg is still installed from the AUR"
	else
		ok "$pkg is not an AUR package"
	fi
done

if in_list polybar "$ESSENTIAL_PACKAGES"; then
	ok "polybar stays installed for rollback"
else
	bad "polybar missing from ESSENTIAL_PACKAGES"
fi

if [ -n "${AUR_PACKAGES//[[:space:]]/}" ] || [ -n "${APPLICATION_PACKAGES//[[:space:]]/}" ]; then
	bad "AUR package lists are not empty"
else
	ok "install does not list AUR packages"
fi

# Migrations run in a bash of their own, which gets only the exported functions.
if INSTALL_LOG_FILE=/dev/null bash -c 'run_and_log true' 2>/dev/null; then
	ok "run_and_log works in a migration"
else
	bad "run_and_log needs a function that is not exported"
fi

if [ "$fail" -ne 0 ]; then
	echo "package-groups: FAIL"
	exit 1
fi
echo "package-groups: OK"

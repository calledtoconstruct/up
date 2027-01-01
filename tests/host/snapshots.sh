#!/bin/bash
# up-update takes a Timeshift snapshot first, and stops if that snapshot fails.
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

if in_list timeshift "$SYSTEM_PACKAGES"; then
	ok "timeshift is a system package"
else
	bad "timeshift missing from SYSTEM_PACKAGES"
fi

installed="$BOOTSTRAP_PACKAGES $ESSENTIAL_PACKAGES $SYSTEM_PACKAGES $SHELL_TOOLS $COSMETIC_PACKAGES $UP_PACKAGES"
if in_list rsync "$installed"; then
	bad "rsync is an explicit install package"
else
	ok "rsync stays a Timeshift dependency, not an install package"
fi

snap_line=$(grep -n 'up-snapshot' "$ROOT/bin/up-update" | head -n1 | cut -d: -f1 || true)
pac_line=$(grep -n 'pacman -Syu --noconfirm' "$ROOT/bin/up-update" | head -n1 | cut -d: -f1 || true)
if [ -n "$snap_line" ] && [ -n "$pac_line" ] && [ "$snap_line" -lt "$pac_line" ]; then
	ok "up-update snapshots before pacman -Syu"
else
	bad "up-update does not snapshot before pacman -Syu"
fi

if grep -A6 'up-snapshot' "$ROOT/bin/up-update" | grep -q 'exit 1'; then
	ok "a failed snapshot aborts the update"
else
	bad "up-update continues after a failed snapshot"
fi

if grep -F 'Snapshots' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'timeshift-gtk' "$ROOT/configs/scripts/system-menu.sh" >/dev/null; then
	ok "Setup lists Snapshots"
else
	bad "system-menu.sh does not open Snapshots"
fi

upquick_root="${UPQUICK_ROOT:-$ROOT/../upquick}"
menu_js="$upquick_root/plugins/menu/main.js"
req_cc="$upquick_root/src/data/requests.cc"
if grep -F 'Snapshots' "$menu_js" >/dev/null && grep -F 'timeshift-gtk' "$req_cc" >/dev/null; then
	ok "UpQuick Setup opens Snapshots"
else
	bad "UpQuick menu does not open Snapshots"
fi

mig="$ROOT/migrations/005-desktop-extras.sh"
if [ -x "$mig" ] && grep -q 'timeshift' "$mig"; then
	ok "migration 005 installs Timeshift"
else
	bad "migration 005 does not install Timeshift"
fi

mkdir -p "$tmp/bin"
cat >"$tmp/bin/timeshift" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${TIMESHIFT_LOG:?}"
if [ "${1:-}" = "--create" ]; then
	exit "${TIMESHIFT_CREATE_EXIT:-0}"
fi
if [ "${1:-}" = "--list" ] && [ -n "${TIMESHIFT_LIST:-}" ]; then
	cat "$TIMESHIFT_LIST"
fi
exit 0
EOF
cat >"$tmp/bin/findmnt" <<'EOF'
#!/bin/bash
printf '%s\n' '11111111-2222-3333-4444-555555555555'
EOF
chmod +x "$tmp/bin/timeshift" "$tmp/bin/findmnt"

export PATH="$tmp/bin:$PATH"
export TIMESHIFT_LOG="$tmp/timeshift.log"
export UP_TIMESHIFT_CONF="$tmp/timeshift.json"
export UP_SNAPSHOT_COMMENT="before up-update"

if [ ! -x "$ROOT/bin/up-snapshot" ]; then
	bad "bin/up-snapshot is missing"
else
	: >"$TIMESHIFT_LOG"
	rm -f "$UP_TIMESHIFT_CONF"
	if bash "$ROOT/bin/up-snapshot"; then
		ok "up-snapshot succeeds when Timeshift creates a snapshot"
	else
		bad "up-snapshot failed with a working Timeshift"
	fi
	if grep -q -- '--create' "$TIMESHIFT_LOG" && grep -q -- '--scripted' "$TIMESHIFT_LOG"; then
		ok "up-snapshot asks Timeshift to create a scripted snapshot"
	else
		bad "up-snapshot did not create a scripted snapshot: $(tr '\n' ' ' <"$TIMESHIFT_LOG")"
	fi
	if [ -f "$UP_TIMESHIFT_CONF" ] && grep -q '"btrfs_mode" : "false"' "$UP_TIMESHIFT_CONF" \
		&& grep -q '11111111-2222-3333-4444-555555555555' "$UP_TIMESHIFT_CONF"; then
		ok "up-snapshot writes an rsync Timeshift config for ext4"
	else
		bad "up-snapshot did not write an rsync Timeshift config"
	fi

	# Seven of ours, one made by hand and one with a longer comment.
	cat >"$tmp/list" <<'EOF'
Device : /dev/vda2
9 snapshots, 20 GB free

Num     Name                 Tags  Description
------------------------------------------------------------------------------
0    >  2026-01-01_10-00-00  D     before up-update
1    >  2026-01-02_10-00-00  O     before I broke it
2    >  2026-01-03_10-00-00  D     before up-update
3    >  2026-01-04_10-00-00  O     before up-update of mine
4    >  2026-01-05_10-00-00  D     before up-update
5    >  2026-01-06_10-00-00  D     before up-update
6    >  2026-01-07_10-00-00        before up-update
7    >  2026-01-08_10-00-00  D W   before up-update
8    >  2026-01-09_10-00-00  D     before up-update
EOF
	: >"$TIMESHIFT_LOG"
	TIMESHIFT_LIST="$tmp/list" bash "$ROOT/bin/up-snapshot" >/dev/null
	gone=$(sed -n 's/.*--delete --snapshot \([^ ]*\).*/\1/p' "$TIMESHIFT_LOG" | tr '\n' ' ')
	if [ "$gone" = "2026-01-01_10-00-00 2026-01-03_10-00-00 " ]; then
		ok "up-snapshot keeps its newest five and no one else's are touched"
	else
		bad "up-snapshot removed: ${gone:-nothing}"
	fi

	: >"$TIMESHIFT_LOG"
	if TIMESHIFT_CREATE_EXIT=1 bash "$ROOT/bin/up-snapshot" >/dev/null 2>&1; then
		bad "up-snapshot succeeded after Timeshift failed"
	else
		ok "up-snapshot fails when Timeshift cannot create a snapshot"
	fi
fi

mkdir -p "$tmp/empty"
PATH="$tmp/empty:/usr/bin:/bin"
if [ -x "$ROOT/bin/up-snapshot" ]; then
	if bash "$ROOT/bin/up-snapshot" >/dev/null 2>&1; then
		bad "up-snapshot succeeded without Timeshift"
	else
		ok "up-snapshot fails when Timeshift is missing"
	fi
fi

if [ "$fail" -ne 0 ]; then
	echo "snapshots: FAIL"
	exit 1
fi
echo "snapshots: OK"

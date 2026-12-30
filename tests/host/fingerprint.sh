#!/bin/bash
# Fingerprint unlock is optional. Password login stays available.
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

if in_list fprintd "$SYSTEM_PACKAGES"; then
	ok "fprintd is a system package"
else
	bad "fprintd missing from SYSTEM_PACKAGES"
fi
if in_list fprintd "$AUR_PACKAGES"; then
	bad "fprintd is listed from the AUR"
fi

helper="$ROOT/configs/scripts/desktop-extras.sh"
mkdir -p "$tmp/pam"
cat >"$tmp/pam/system-local-login" <<'EOF'
#%PAM-1.0
auth      include   system-login
account   include   system-login
password  include   system-login
session   include   system-login
EOF
cat >"$tmp/pam/lightdm" <<'EOF'
#%PAM-1.0
auth      include   system-login
account   include   system-login
password  include   system-login
session   include   system-login
EOF
cat >"$tmp/pam/sudo" <<'EOF'
#%PAM-1.0
auth      include   system-auth
account   include   system-auth
session   include   system-auth
EOF
cat >"$tmp/pam/i3lock" <<'EOF'
#%PAM-1.0
auth      include   system-auth
EOF

if [ -f "$helper" ]; then
	UP_PAM_DIR="$tmp/pam" bash -c 'source "$1"; setup_fingerprint_pam' _ "$helper"
	for pam in system-local-login lightdm sudo i3lock; do
		if grep -q 'auth[[:space:]]\+sufficient[[:space:]]\+pam_fprintd.so' "$tmp/pam/$pam" \
			&& grep -q 'include' "$tmp/pam/$pam"; then
			ok "$pam tries fingerprint and keeps the password path"
		else
			bad "$pam does not keep fingerprint plus password"
		fi
		# Fingerprint must not be required.
		if grep -q 'pam_fprintd.so' "$tmp/pam/$pam" && grep -q 'required.*pam_fprintd' "$tmp/pam/$pam"; then
			bad "$pam makes fingerprint required"
		fi
	done
	UP_PAM_DIR="$tmp/pam" bash -c 'source "$1"; setup_fingerprint_pam' _ "$helper"
	count=$(grep -c 'pam_fprintd.so' "$tmp/pam/system-local-login" || true)
	if [ "$count" = 1 ]; then
		ok "fingerprint PAM setup is idempotent"
	else
		bad "fingerprint PAM line was duplicated"
	fi
	# The password include must still come after the fingerprint line.
	if awk '/pam_fprintd.so/{f=1} /include[[:space:]]+system-login/{if(f) found=1} END{exit found?0:1}' \
		"$tmp/pam/system-local-login"; then
		ok "password login remains the fallback"
	else
		bad "password login is no longer after fingerprint"
	fi
else
	bad "fingerprint PAM helper is missing"
fi

if grep -F 'Fingerprint' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'up-fingerprint' "$ROOT/configs/scripts/system-menu.sh" >/dev/null; then
	ok "Setup lists Fingerprint"
else
	bad "system-menu.sh does not open Fingerprint"
fi

upquick_root="${UPQUICK_ROOT:-$ROOT/../upquick}"
menu_js="$upquick_root/plugins/menu/main.js"
req_cc="$upquick_root/src/data/requests.cc"
if grep -F 'Fingerprint' "$menu_js" >/dev/null && grep -F 'up-fingerprint' "$req_cc" >/dev/null; then
	ok "UpQuick Setup opens Fingerprint"
else
	bad "UpQuick menu does not open Fingerprint"
fi

mig="$ROOT/migrations/005-desktop-extras.sh"
if [ -x "$mig" ] && grep -q 'fprintd' "$mig" && grep -q 'setup_fingerprint_pam' "$mig"; then
	ok "migration 005 installs fingerprint unlock"
else
	bad "migration 005 does not install fingerprint unlock"
fi

mkdir -p "$tmp/bin"
cat >"$tmp/bin/fprintd-list" <<'EOF'
#!/bin/bash
if [ "${FPRINT_DEVICES:-none}" = "none" ]; then
	echo "No devices available" >&2
	exit 1
fi
echo "found 1 devices"
echo "Device at /net/reactivated/Fprint/Device/0"
EOF
cat >"$tmp/bin/fprintd-enroll" <<'EOF'
#!/bin/bash
printf '%s\n' enroll >"${ENROLL_LOG:?}"
EOF
chmod +x "$tmp/bin/fprintd-list" "$tmp/bin/fprintd-enroll"
export PATH="$tmp/bin:$PATH"
export ENROLL_LOG="$tmp/enroll.log"

if [ ! -x "$ROOT/bin/up-fingerprint" ]; then
	bad "bin/up-fingerprint is missing"
else
	rm -f "$ENROLL_LOG"
	out=$(FPRINT_DEVICES=none bash "$ROOT/bin/up-fingerprint" 2>&1 || true)
	if printf '%s\n' "$out" | grep -qi 'no fingerprint reader' && [ ! -f "$ENROLL_LOG" ]; then
		ok "a machine without a reader keeps password login"
	else
		bad "missing reader was not reported: $out"
	fi

	rm -f "$ENROLL_LOG"
	if FPRINT_DEVICES=one bash "$ROOT/bin/up-fingerprint" && grep -qx enroll "$ENROLL_LOG"; then
		ok "Fingerprint enrolls when a reader is present"
	else
		bad "Fingerprint did not enroll a present reader"
	fi
fi

if [ "$fail" -ne 0 ]; then
	echo "fingerprint: FAIL"
	exit 1
fi
echo "fingerprint: OK"

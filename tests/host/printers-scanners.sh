#!/bin/bash
# Printers and scanners are installed, discoverable, and reachable from Setup.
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

for pkg in cups cups-pdf cups-pk-helper avahi nss-mdns system-config-printer \
	sane sane-airscan ipp-usb simple-scan; do
	if in_list "$pkg" "$SYSTEM_PACKAGES"; then
		ok "$pkg is a system package"
	else
		bad "$pkg missing from SYSTEM_PACKAGES"
	fi
	if in_list "$pkg" "$AUR_PACKAGES"; then
		bad "$pkg is listed from the AUR"
	fi
done

if grep -q 'enable_service_safe cups' "$ROOT/setup.sh" \
	&& grep -q 'enable_service_safe avahi-daemon' "$ROOT/setup.sh"; then
	ok "setup enables cups and avahi-daemon"
else
	bad "setup.sh does not enable cups and avahi-daemon"
fi

helper="$ROOT/configs/scripts/desktop-extras.sh"
if [ -f "$helper" ]; then
	ok "desktop extras helper is present"
else
	bad "configs/scripts/desktop-extras.sh is missing"
fi

nss="$tmp/nsswitch.conf"
cat >"$nss" <<'EOF'
hosts: files dns
EOF
if [ -f "$helper" ]; then
	UP_NSSWITCH="$nss" bash -c 'source "$1"; setup_nss_mdns' _ "$helper"
	if grep -q 'mdns_minimal' "$nss" && grep -q 'files dns' "$nss"; then
		ok "nsswitch resolves .local names and keeps DNS"
	else
		bad "nsswitch was not updated for mDNS: $(tr '\n' ' ' <"$nss")"
	fi
	UP_NSSWITCH="$nss" bash -c 'source "$1"; setup_nss_mdns' _ "$helper"
	count=$(grep -c 'mdns_minimal' "$nss" || true)
	if [ "$count" = 1 ]; then
		ok "nsswitch mDNS setup is idempotent"
	else
		bad "nsswitch mDNS line was duplicated"
	fi
else
	bad "nsswitch helper could not run"
fi

if grep -F 'Printers' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'Scanner' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'system-config-printer' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
	&& grep -F 'simple-scan' "$ROOT/configs/scripts/system-menu.sh" >/dev/null; then
	ok "Setup lists Printers and Scanner"
else
	bad "system-menu.sh does not open printers and scanners"
fi

upquick_root="${UPQUICK_ROOT:-$ROOT/../upquick}"
menu_js="$upquick_root/plugins/menu/main.js"
req_cc="$upquick_root/src/data/requests.cc"
if grep -F 'Printers' "$menu_js" >/dev/null \
	&& grep -F 'Scanner' "$menu_js" >/dev/null \
	&& grep -F 'system-config-printer' "$req_cc" >/dev/null \
	&& grep -F 'simple-scan' "$req_cc" >/dev/null; then
	ok "UpQuick Setup opens printers and scanners"
else
	bad "UpQuick menu does not open printers and scanners"
fi

mig="$ROOT/migrations/005-desktop-extras.sh"
if [ -x "$mig" ] && grep -q 'cups' "$mig" && grep -q 'simple-scan' "$mig" \
	&& grep -q 'avahi-daemon' "$mig"; then
	ok "migration 005 installs printing and scanning"
else
	bad "migration 005 does not install printing and scanning"
fi

mkdir -p "$tmp/bin"
cat >"$tmp/bin/system-config-printer" <<'EOF'
#!/bin/bash
printf '%s\n' printers >"${INVOKE_LOG:?}"
EOF
cat >"$tmp/bin/simple-scan" <<'EOF'
#!/bin/bash
printf '%s\n' scanner >"${INVOKE_LOG:?}"
EOF
chmod +x "$tmp/bin/system-config-printer" "$tmp/bin/simple-scan"
export PATH="$tmp/bin:$PATH"
export INVOKE_LOG="$tmp/invoke.log"
export UP_ROOT="$ROOT"
export DISPLAY="${DISPLAY:-:0}"
export UP_ADDONS_DIR="$tmp/no-addons"

rm -f "$INVOKE_LOG"
if bash "$ROOT/configs/scripts/system-menu.sh" --invoke setup/Printers >/dev/null 2>&1 \
	&& grep -qx printers "$INVOKE_LOG"; then
	ok "Setup Printers opens the printer window"
else
	bad "Setup Printers did not open system-config-printer"
fi

rm -f "$INVOKE_LOG"
if bash "$ROOT/configs/scripts/system-menu.sh" --invoke setup/Scanner >/dev/null 2>&1 \
	&& grep -qx scanner "$INVOKE_LOG"; then
	ok "Setup Scanner opens the scanner window"
else
	bad "Setup Scanner did not open simple-scan"
fi

if [ "$fail" -ne 0 ]; then
	echo "printers-scanners: FAIL"
	exit 1
fi
echo "printers-scanners: OK"

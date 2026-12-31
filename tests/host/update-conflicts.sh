#!/bin/bash
# An existing install must upgrade even when overlay files sit on package
# paths, and a cloud image without .git must restore the vendor checkout.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

update="$ROOT/bin/up-update"
mig="$ROOT/migrations/006-upgrade-defaults.sh"
prep="$ROOT/configs/scripts/up-upgrade-prep.sh"

if [ -f "$prep" ]; then
	ok "upgrade prep helper exists"
else
	bad "configs/scripts/up-upgrade-prep.sh is missing"
	echo "update-conflicts: FAIL"
	exit 1
fi

if grep -q 'up-upgrade-prep.sh' "$update" && grep -q 'up_restore_vendor_git' "$update"; then
	ok "up-update restores a missing vendor git checkout"
else
	bad "up-update still skips the source update when .git is missing"
fi
if grep -q 'up_clear_unowned_package_files' "$update"; then
	ok "up-update clears unowned files that a package will install"
else
	bad "up-update installs packages over unowned conflicting files"
fi
if grep -q 'up-upgrade-prep.sh' "$mig" && grep -q 'up_clear_unowned_package_files' "$mig"; then
	ok "migration 006 clears unowned files that a package will install"
else
	bad "migration 006 installs packages over unowned conflicting files"
fi

# shellcheck source=../../configs/scripts/up-upgrade-prep.sh
source "$prep"

# --- missing vendor git ---
mkdir -p "$tmp/vendor" "$tmp/remote.git" "$tmp/tree"
printf '0.6.6\n' >"$tmp/vendor/version"
git -C "$tmp/vendor" init -q -b main
git -C "$tmp/vendor" config user.email 'test@example.com'
git -C "$tmp/vendor" config user.name 'Test'
git -C "$tmp/vendor" add version
git -C "$tmp/vendor" commit -q -m 'vendor'
git clone -q --bare "$tmp/vendor" "$tmp/remote.git"

mkdir -p "$tmp/tree"
printf '0.6.2\n' >"$tmp/tree/version"
export UP_ROOT="$tmp/tree"
export UP_VENDOR_GIT_URL="$tmp/remote.git"
if [ -d "$UP_ROOT/.git" ]; then
	bad "test tree already had .git"
fi
if up_restore_vendor_git; then
	ok "up_restore_vendor_git succeeds for a tree without .git"
else
	bad "up_restore_vendor_git failed for a tree without .git"
fi
if [ -d "$UP_ROOT/.git" ]; then
	ok "a missing vendor checkout is restored"
else
	bad "vendor .git was not restored"
fi
if git -C "$UP_ROOT" rev-parse --verify -q origin/main >/dev/null \
	|| git -C "$UP_ROOT" rev-parse --verify -q origin/master >/dev/null; then
	ok "restored checkout has an origin branch to reset to"
else
	bad "restored checkout has no origin branch"
fi
if [ "$(tr -d '[:space:]' <"$UP_ROOT/version")" = "0.6.2" ]; then
	ok "restoring git leaves the current vendor files in place until reset"
else
	bad "restoring git replaced the current vendor files too early"
fi

mkdir -p "$tmp/broken"
printf '0.6.2\n' >"$tmp/broken/version"
export UP_ROOT="$tmp/broken"
export UP_VENDOR_GIT_URL="$tmp/missing.git"
if up_restore_vendor_git; then
	bad "a failed vendor restore returned success"
else
	ok "a failed vendor restore returns failure"
fi
if [ -d "$UP_ROOT/.git" ]; then
	bad "a failed vendor restore left a git checkout"
else
	ok "a failed vendor restore leaves the tree without .git"
fi
if grep -q 'skipping pull' "$update"; then
	bad "up-update still skips the pull when the vendor checkout is missing"
else
	ok "up-update aborts when the vendor checkout cannot be restored"
fi

# --- unowned package files ---
sys="$tmp/sys"
mkdir -p "$sys/usr/local/share/upquick/plugins/clipboard" "$tmp/bin" "$tmp/pkg"
printf 'overlay clipboard\n' >"$sys/usr/local/share/upquick/plugins/clipboard/main.js"
printf '{"id":"clipboard"}\n' >"$sys/usr/local/share/upquick/plugins/clipboard/upquick.json"
printf 'user bar order\n' >"$sys/usr/local/share/upquick/bar-order"
printf 'owned monitors\n' >"$sys/usr/local/share/upquick/plugins/monitors-main.js"
mkdir -p "$sys/usr/local/share/upquick/plugins"
mv "$sys/usr/local/share/upquick/plugins/monitors-main.js" \
	"$sys/usr/local/share/upquick/plugins/monitors.js"

pkgfile="$tmp/pkg/upquick-0.6.6-1-x86_64.pkg.tar.zst"
: >"$pkgfile"
cat >"$tmp/owned" <<EOF
$sys/usr/local/share/upquick/plugins/monitors.js
EOF
cat >"$tmp/pkg-files" <<EOF
upquick $sys/usr/local/share/upquick/plugins/clipboard/main.js
upquick $sys/usr/local/share/upquick/plugins/clipboard/upquick.json
upquick $sys/usr/local/share/upquick/plugins/monitors.js
EOF

cat >"$tmp/bin/pacman" <<'EOF'
#!/bin/bash
set -euo pipefail
log="${PACMAN_LOG:?}"
printf '%s\n' "$*" >>"$log"
case "$1" in
	-Sp)
		printf '%s\n' "${FAKE_PKGFILE:?}"
		;;
	-Qlp)
		cat "${FAKE_PKG_FILES:?}"
		;;
	-Qo)
		shift
		status=0
		for path in "$@"; do
			if grep -Fxq "$path" "${FAKE_OWNED:?}"; then
				printf '%s is owned by upquick 0.6.4-1\n' "$path"
			else
				printf 'error: No package owns %s\n' "$path" >&2
				status=1
			fi
		done
		exit "$status"
		;;
	-Q)
		exit 0
		;;
	-Sy|-Syu|-S)
		exit 0
		;;
	-Quq)
		printf 'upquick\n'
		;;
	*)
		exit 0
		;;
esac
EOF
chmod +x "$tmp/bin/pacman"

export PATH="$tmp/bin:$PATH"
export PACMAN_LOG="$tmp/pacman.log"
export FAKE_PKGFILE="$pkgfile"
export FAKE_PKG_FILES="$tmp/pkg-files"
export FAKE_OWNED="$tmp/owned"
: >"$PACMAN_LOG"

if up_clear_unowned_package_files upquick; then
	ok "up_clear_unowned_package_files succeeds"
else
	bad "up_clear_unowned_package_files failed"
fi

if [ ! -e "$sys/usr/local/share/upquick/plugins/clipboard/main.js" ] \
	&& [ ! -e "$sys/usr/local/share/upquick/plugins/clipboard/upquick.json" ]; then
	ok "unowned clipboard package files are removed before install"
else
	bad "unowned clipboard package files were left in place"
fi
if [ -f "$sys/usr/local/share/upquick/bar-order" ] \
	&& grep -q 'user bar order' "$sys/usr/local/share/upquick/bar-order"; then
	ok "unowned files the package does not ship are left alone"
else
	bad "bar-order was removed even though the package does not ship it"
fi
if [ -f "$sys/usr/local/share/upquick/plugins/monitors.js" ] \
	&& grep -q 'owned monitors' "$sys/usr/local/share/upquick/plugins/monitors.js"; then
	ok "files already owned by a package are left alone"
else
	bad "an owned package file was removed"
fi

if [ "$fail" -ne 0 ]; then
	echo "update-conflicts: FAIL"
	exit 1
fi
echo "update-conflicts: OK"

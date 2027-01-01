#!/bin/bash
# Existing installs upgrade with up-update to the current default packages,
# using the hosted up-pkgs repo instead of the AUR, with signed packages.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PKGS_ROOT="${UP_PKGS_ROOT:-$ROOT/../up-pkgs}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

line_of() {
	grep -n "$1" "$2" | head -n1 | cut -d: -f1 || true
}

update="$ROOT/bin/up-update"
pkgs_sh="$ROOT/configs/scripts/up-pkgs.sh"
key_file="$ROOT/configs/keys/up-pkgs.asc"

snap_line=$(line_of 'up-snapshot' "$update")
mig_line=$(line_of 'Running migrations' "$update")
pac_line=$(line_of 'pacman -Syu --noconfirm' "$update")
if [ -n "$snap_line" ] && [ -n "$mig_line" ] && [ "$snap_line" -lt "$mig_line" ]; then
	ok "up-update snapshots before migrations"
else
	bad "up-update does not snapshot before migrations"
fi
if [ -n "$snap_line" ] && [ -n "$pac_line" ] && [ "$snap_line" -lt "$pac_line" ]; then
	ok "up-update snapshots before pacman -Syu"
else
	bad "up-update does not snapshot before pacman -Syu"
fi

if grep -q 'timeshift' "$update" && grep -q 'pacman -S --noconfirm --needed timeshift' "$update"; then
	ok "up-update installs Timeshift before a snapshot when it is missing"
else
	bad "up-update cannot snapshot on a machine that does not have Timeshift yet"
fi

if grep -q 'setup_up_pkgs_repo' "$update"; then
	ok "up-update configures the hosted up-pkgs repo"
else
	bad "up-update does not configure up-pkgs"
fi

# up-update runs with set -e. A package that cannot be fetched must not stop
# it before the configs are refreshed and the restart is offered.
step=$(sed -n '/^echo "→ Installing missing default packages/,/^echo "→ Installing detected GPU/p' "$update" | sed '$d')
if [ "$(
	set +e
	STEP="$step" bash -c '
		set -euo pipefail
		pacman() { return 1; }
		up_clear_unowned_package_files() { :; }
		essential_packages_for_machine() { echo base; }
		SYSTEM_PACKAGES=a SHELL_TOOLS=b COSMETIC_PACKAGES=c UP_PACKAGES=d PACMAN_FAILED=0
		eval "$STEP" >/dev/null
		echo "went on, failed=$PACMAN_FAILED"' 2>/dev/null
)" = "went on, failed=1" ]; then
	ok "up-update goes on, and reports it, when a package cannot be installed"
else
	bad "a package that cannot be installed stops up-update half way"
fi

if grep -q 'yay -Sua' "$update"; then
	bad "up-update still updates packages from the AUR"
else
	ok "up-update does not update AUR packages"
fi

if grep -q 'SYSTEM_PACKAGES' "$update" && grep -q 'UP_PACKAGES' "$update" \
	&& grep -q 'pacman -S --noconfirm --needed' "$update"; then
	ok "up-update installs missing default packages"
else
	bad "up-update does not install missing default packages"
fi
groups="$ROOT/configs/scripts/package-groups.sh"
if grep -q 'essential_packages_for_machine' "$update" \
	&& grep -q 'xorg-server' "$groups" && grep -q 'xf86-input-libinput' "$groups"; then
	ok "up-update keeps a fallback Xorg stack"
else
	bad "up-update installs XLibre packages on a fallback Xorg machine"
fi
syu_line=$(line_of 'pacman -Syu --noconfirm' "$update")
needed_line=$(line_of 'pacman -S --noconfirm --needed $(essential_packages_for_machine)' "$update")
if [ -n "$syu_line" ] && [ -n "$needed_line" ] && [ "$syu_line" -lt "$needed_line" ]; then
	ok "up-update upgrades the system before installing missing defaults"
else
	bad "up-update installs packages before pacman -Syu"
fi

mig="$ROOT/migrations/006-upgrade-defaults.sh"
if [ -x "$mig" ] && grep -q 'setup_up_pkgs_repo' "$mig" \
	&& grep -q 'SYSTEM_PACKAGES' "$mig" && grep -q 'UP_PACKAGES' "$mig" \
	&& grep -q 'pacman -Syu --noconfirm' "$mig"; then
	ok "migration 006 upgrades an existing install to the default packages"
else
	bad "migration 006 does not bring an existing install up to the default packages"
fi
if grep -q 'essential_packages_for_machine' "$mig"; then
	ok "migration 006 keeps a fallback Xorg stack"
else
	bad "migration 006 installs XLibre packages on a fallback Xorg machine"
fi
if grep -q 'gpu-drivers.sh' "$update" && grep -Eq 'if ! bash .*gpu-drivers.sh.*--install' "$update"; then
	ok "a GPU driver install failure does not abort the update"
else
	bad "up-update stops when GPU driver install fails"
fi

if grep -q 'SigLevel = Never' "$pkgs_sh"; then
	bad "up-pkgs still uses SigLevel = Never"
else
	ok "up-pkgs does not disable package signatures"
fi
if grep -q 'SigLevel = Required' "$pkgs_sh"; then
	ok "up-pkgs requires signatures"
else
	bad "up-pkgs does not require signatures"
fi
if grep -q 'pacman-key --add' "$pkgs_sh" && grep -q 'pacman-key --lsign-key' "$pkgs_sh"; then
	ok "up-pkgs trusts the hosted signing key"
else
	bad "up-pkgs does not add and locally sign its key"
fi
if [ -f "$key_file" ] && grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$key_file"; then
	ok "the up-pkgs public key ships with Up"
else
	bad "configs/keys/up-pkgs.asc is missing"
fi

if [ -f "$PKGS_ROOT/bin/build-repo.sh" ] \
	&& grep -Eq 'repo-add .*--sign|gpg --detach-sign|--sign' "$PKGS_ROOT/bin/build-repo.sh"; then
	ok "up-pkgs builds signed packages and a signed database"
else
	bad "up-pkgs build-repo.sh does not sign packages"
fi

mkdir -p "$tmp/bin"
cat >"$tmp/bin/pacman" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${PACMAN_LOG:?}"
exit 0
EOF
cat >"$tmp/bin/pacman-key" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${PACMAN_KEY_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/pacman" "$tmp/bin/pacman-key"

cat >"$tmp/pacman.conf" <<'EOF'
[options]
HoldPkg = pacman glibc

[up-pkgs]
Server = https://github.com/calledtoconstruct/up-pkgs/releases/download/$arch
SigLevel = Never
EOF

export PATH="$tmp/bin:$PATH"
export PACMAN_LOG="$tmp/pacman.log"
export PACMAN_KEY_LOG="$tmp/pacman-key.log"
export UP_PACMAN_CONF="$tmp/pacman.conf"
export UP_ROOT="$ROOT"
: >"$PACMAN_LOG"
: >"$PACMAN_KEY_LOG"

# shellcheck source=../../configs/scripts/up-pkgs.sh
source "$pkgs_sh"
if setup_up_pkgs_repo; then
	ok "setup_up_pkgs_repo succeeds against a fake pacman"
else
	bad "setup_up_pkgs_repo failed against a fake pacman"
fi
if grep -q 'SigLevel = Never' "$UP_PACMAN_CONF"; then
	bad "setup_up_pkgs_repo left SigLevel = Never in pacman.conf"
else
	ok "setup_up_pkgs_repo replaces an unsigned up-pkgs block"
fi
if grep -q 'SigLevel = Required' "$UP_PACMAN_CONF"; then
	ok "setup_up_pkgs_repo writes a signed up-pkgs block"
else
	bad "setup_up_pkgs_repo did not write SigLevel = Required"
fi
if grep -q -- '--add' "$PACMAN_KEY_LOG" && grep -q -- '--lsign-key' "$PACMAN_KEY_LOG"; then
	ok "setup_up_pkgs_repo installs the hosted signing key"
else
	bad "setup_up_pkgs_repo did not install the signing key: $(tr '\n' ' ' <"$PACMAN_KEY_LOG")"
fi

if [ "$fail" -ne 0 ]; then
	echo "update-upgrade: FAIL"
	exit 1
fi
echo "update-upgrade: OK"

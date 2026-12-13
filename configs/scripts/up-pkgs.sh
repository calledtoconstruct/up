#!/bin/bash
# Up's own pacman repository. Packages are built in calledtoconstruct/up-pkgs.
setup_up_pkgs_repo() {
	if ! grep -q '^\[up-pkgs\]$' /etc/pacman.conf 2>/dev/null; then
		cat >>/etc/pacman.conf <<'EOF'

[up-pkgs]
Server = https://github.com/calledtoconstruct/up-pkgs/releases/download/$arch
SigLevel = Never
EOF
	fi
	if declare -f run_and_log >/dev/null 2>&1; then
		run_and_log pacman -Sy --noconfirm
	else
		pacman -Sy --noconfirm
	fi
}

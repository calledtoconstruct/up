#!/bin/bash
# Up's own pacman repository. Packages are built in calledtoconstruct/up-pkgs
# and signed with the key shipped in configs/keys/up-pkgs.asc.

up_pkgs_key_id() {
	local key_file="$1"
	gpg --show-keys --with-colons "$key_file" 2>/dev/null | awk -F: '/^fpr:/ { print $10; exit }'
}

setup_up_pkgs_repo() {
	local conf="${UP_PACMAN_CONF:-/etc/pacman.conf}"
	local key_file="${UP_PKGS_KEY:-${UP_ROOT:-/usr/local/share/up}/configs/keys/up-pkgs.asc}"
	local key_id

	if [ ! -f "$key_file" ]; then
		echo "up-pkgs signing key is missing: $key_file" >&2
		return 1
	fi
	key_id=$(up_pkgs_key_id "$key_file")
	if [ -z "$key_id" ]; then
		echo "Could not read the up-pkgs signing key id." >&2
		return 1
	fi

	if declare -f run_and_log >/dev/null 2>&1; then
		run_and_log pacman-key --add "$key_file" || return 1
		run_and_log pacman-key --lsign-key "$key_id" || return 1
	else
		pacman-key --add "$key_file" || return 1
		pacman-key --lsign-key "$key_id" || return 1
	fi

	if grep -q '^\[up-pkgs\]$' "$conf" 2>/dev/null; then
		# Drop the old unsigned block, then write the signed one.
		awk '
			BEGIN { skip=0 }
			/^\[up-pkgs\]$/ { skip=1; next }
			skip && /^\[/ { skip=0 }
			skip { next }
			{ print }
		' "$conf" >"$conf.up-pkgs"
		mv "$conf.up-pkgs" "$conf"
	fi

	cat >>"$conf" <<'EOF'

[up-pkgs]
Server = https://github.com/calledtoconstruct/up-pkgs/releases/download/$arch
SigLevel = Required
EOF

	if declare -f run_and_log >/dev/null 2>&1; then
		run_and_log pacman -Sy --noconfirm
	else
		pacman -Sy --noconfirm
	fi
}

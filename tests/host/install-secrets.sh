#!/bin/bash
# Passwords and the SSH passphrase never reach the install log in the clear.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL %s\n' "$*" >&2
	exit 1
}

# Every read_input for a secret, as setup.sh has it.
mapfile -t reads < <(grep -oE 'read_input "(password_[^"]*|ssh_passphrase)"[^)]*' "$ROOT/setup.sh")
[ "${#reads[@]}" -ge 2 ] || fail "setup.sh no longer reads the password and passphrase"

export UP_ROOT="$ROOT" STATE_DIR="$tmp/state" INSTALL_LOG_FILE="$tmp/install.log"
mkdir -p "$STATE_DIR"
account=tester
for call in "${reads[@]}"; do
	(
		# shellcheck source=../../configs/scripts/logging.sh
		source "$ROOT/configs/scripts/logging.sh"
		# shellcheck source=../../configs/scripts/state-utils.sh
		source "$ROOT/configs/scripts/state-utils.sh"
		STATE_DIR="$tmp/state"
		log_to_file() { printf '%s\n' "$2" >>"$tmp/log"; }
		write_answer "password_$account" "hush-hush"
		write_answer "ssh_passphrase" "hush-hush"
		eval "$call" >/dev/null
	)
done
[ -s "$tmp/log" ] || fail "nothing was logged, so this test proves nothing"
if grep -q 'hush-hush' "$tmp/log"; then
	fail "a secret is in the install log: $(grep 'hush-hush' "$tmp/log")"
fi
echo "install-secrets: OK"

#!/bin/bash
# up-update installs a commit signed by the Up update key or by GitHub, and a
# failed fetch stops the update.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

helper="$ROOT/configs/scripts/up-update-verify.sh"
update="$ROOT/bin/up-update"

if [ ! -f "$helper" ]; then
	bad "update signature helper is missing"
	echo "update-signature: FAIL"
	exit 1
fi

# shellcheck source=../../configs/scripts/up-update-verify.sh
source "$helper"

export GNUPGHOME="$tmp/gnupg"
mkdir -p "$GNUPGHOME"
chmod 700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-gen-key 'Up Update Test <up-test@example.invalid>' ed25519 sign never >/dev/null 2>&1
gpg --batch --armor --export 'Up Update Test <up-test@example.invalid>' >"$tmp/up-update.asc"

repo="$tmp/repo"
mkdir -p "$repo"
git -C "$repo" init -q
git -C "$repo" config user.name 'Up Test'
git -C "$repo" config user.email 'up-test@example.invalid'
git -C "$repo" config commit.gpgsign false
printf 'one\n' >"$repo/file"
git -C "$repo" add file
git -C "$repo" commit -q -m 'unsigned'
unsigned=$(git -C "$repo" rev-parse HEAD)

if UP_UPDATE_KEY="$tmp/up-update.asc" up_verify_update_commit "$repo" "$unsigned"; then
	bad "an unsigned commit was accepted"
else
	ok "an unsigned commit is refused"
fi

git -C "$repo" -c user.signingkey='Up Update Test <up-test@example.invalid>' commit -q --amend -S --no-edit
signed=$(git -C "$repo" rev-parse HEAD)
if UP_UPDATE_KEY="$tmp/up-update.asc" up_verify_update_commit "$repo" "$signed"; then
	ok "a commit signed by the update key is accepted"
else
	bad "a commit signed by the update key was refused"
fi

gpg --batch --passphrase '' --quick-gen-key 'Other Key <other@example.invalid>' ed25519 sign never >/dev/null 2>&1
git -C "$repo" -c user.signingkey='Other Key <other@example.invalid>' commit -q --amend -S --no-edit
other=$(git -C "$repo" rev-parse HEAD)
if UP_UPDATE_KEY="$tmp/up-update.asc" up_verify_update_commit "$repo" "$other"; then
	bad "a commit signed by another key was accepted"
else
	ok "a commit signed by another key is refused"
fi

if grep -q 'up_verify_update_commit' "$update" \
	&& grep -q 'git fetch failed' "$update" \
	&& grep -q 'Update aborted' "$update"; then
	ok "up-update verifies the fetched commit and stops when fetch fails"
else
	bad "up-update still continues after a failed or unsigned fetch"
fi

if grep -q 'Continuing with the local tree' "$update"; then
	bad "up-update still continues with the local tree after a fetch failure"
else
	ok "up-update does not continue with the local tree after a fetch failure"
fi

if grep -q 'skipping pull' "$update" \
	|| ! grep -q 'Could not restore the Up git checkout. Update aborted.' "$update"; then
	bad "up-update still continues when the vendor checkout cannot be restored"
else
	ok "up-update stops when the vendor checkout cannot be restored"
fi

if [ -f "$ROOT/configs/keys/up-update.asc" ]; then
	ok "the update signing public key ships with Up"
else
	bad "the update signing public key is missing"
fi

if [ -f "$ROOT/configs/keys/github-web-flow.asc" ] \
	&& grep -q 'github-web-flow.asc' "$helper"; then
	ok "the GitHub web-flow key ships with Up"
else
	bad "the GitHub web-flow key is missing"
fi

unset UP_UPDATE_KEY
main_commit=$(git -C "$ROOT" rev-parse -q --verify origin/main 2>/dev/null || true)
if [ -n "$main_commit" ]; then
	if UP_ROOT="$ROOT" up_verify_update_commit "$ROOT" "$main_commit"; then
		ok "origin/main can be installed"
	else
		bad "origin/main was refused"
	fi
fi

if [ "$fail" -eq 0 ]; then
	echo "update-signature: PASS"
else
	echo "update-signature: FAIL"
	exit 1
fi

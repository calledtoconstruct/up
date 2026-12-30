#!/bin/bash
# The desktop can show the installed Up Linux version.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail() {
    echo "FAIL $*" >&2
    exit 1
}

want=$(tr -d '[:space:]' < "$ROOT/version")
[ -n "$want" ] || fail "version file is empty"

got=$(UP_ROOT="$ROOT" bash "$ROOT/bin/up-version")
[ "$got" = "$want" ] || fail "up-version printed '$got', expected '$want'"

grep -F 'Version' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
    || fail "Setup menu does not list Version"

shown=$(UP_ROOT="$ROOT" UP_MENU_SYNC=1 bash "$ROOT/configs/scripts/system-menu.sh" --invoke setup/Version)
printf '%s\n' "$shown" | grep -F "$want" >/dev/null \
    || fail "Setup Version did not show $want: $shown"

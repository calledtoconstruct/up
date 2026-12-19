#!/bin/bash
# Desktop commands in /usr/local/bin must point at the installed tree.
# setup runs with UP_ROOT=/root/up, and the desktop user cannot enter /root.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

grep -F 'for up_bin in /usr/local/share/up/bin/up-*' "$ROOT/setup.sh" >/dev/null \
    || fail 'setup.sh does not link /usr/local/bin from /usr/local/share/up/bin'
if grep -F 'for up_bin in "$UP_ROOT"/bin/up-*' "$ROOT/setup.sh" >/dev/null; then
    fail 'setup.sh still links /usr/local/bin from UP_ROOT'
fi

grep -F 'for f in /usr/local/share/up/bin/up-*' "$ROOT/bin/up-update" >/dev/null \
    || fail 'up-update does not link /usr/local/bin from /usr/local/share/up/bin'
if grep -F 'for f in "$UP_ROOT"/bin/up-*' "$ROOT/bin/up-update" >/dev/null; then
    fail 'up-update still links /usr/local/bin from UP_ROOT'
fi

echo 'bin-links: OK'

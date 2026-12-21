#!/bin/bash
# The lid helper and its passwordless sudoers rule must ship with Up.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

helper="$ROOT/bin/up-apply-lid"
sudoers="$ROOT/configs/sudoers/zz-up-apply-lid"

[ -x "$helper" ] || fail 'bin/up-apply-lid is missing or not executable'
grep -F 'HandleLidSwitch=%s' "$helper" >/dev/null \
    || fail 'up-apply-lid does not write HandleLidSwitch'
grep -F 'suspend|lock|ignore' "$helper" >/dev/null \
    || fail 'up-apply-lid does not accept suspend, lock, and ignore'

[ -f "$sudoers" ] || fail 'configs/sudoers/zz-up-apply-lid is missing'
grep -F 'NOPASSWD: /usr/local/bin/up-apply-lid suspend' "$sudoers" >/dev/null \
    || fail 'sudoers does not allow passwordless suspend'
grep -F '/usr/local/bin/up-apply-lid lock' "$sudoers" >/dev/null \
    || fail 'sudoers does not allow lock'
grep -F '/usr/local/bin/up-apply-lid ignore' "$sudoers" >/dev/null \
    || fail 'sudoers does not allow ignore'

grep -F 'configs/sudoers/zz-up-apply-lid' "$ROOT/setup.sh" >/dev/null \
    || fail 'setup.sh does not install zz-up-apply-lid'
grep -F '/etc/sudoers.d/zz-up-apply-lid' "$ROOT/setup.sh" >/dev/null \
    || fail 'setup.sh does not install the lid rule after wheel'
grep -F 'configs/sudoers/zz-up-apply-lid' "$ROOT/bin/up-update" >/dev/null \
    || fail 'up-update does not install zz-up-apply-lid'
grep -F '/etc/sudoers.d/zz-up-apply-lid' "$ROOT/bin/up-update" >/dev/null \
    || fail 'up-update does not install the lid rule after wheel'

echo 'lid-apply: OK'

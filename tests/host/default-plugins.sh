#!/bin/bash
# The installer takes default plugins from the plugin repository.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

script="$ROOT/configs/scripts/install-default-plugins.sh"
if [ -x "$script" ] \
    && grep -q 'calledtoconstruct/up-plugins.git' "$script" \
    && grep -q 'UPQUICK_PLUGIN_ROOT=' "$script" \
    && grep -q 'install.sh' "$script" \
    && ! grep -q 'install-all' "$script"; then
    ok "installer clones up-plugins and runs its installer"
else
    bad "install-default-plugins.sh does not install from the plugin repository"
fi

if grep -q 'install-default-plugins.sh' "$ROOT/setup.sh"; then
    ok "setup.sh installs default plugins"
else
    bad "setup.sh does not call install-default-plugins.sh"
fi

# shellcheck source=../../configs/scripts/package-groups.sh
source "$ROOT/configs/scripts/package-groups.sh"
if printf '%s\n' $SYSTEM_PACKAGES | grep -qx python; then
    ok "python is installed for the plugin store"
else
    bad "python missing from SYSTEM_PACKAGES"
fi

if [ "$fail" -ne 0 ]; then
    echo "default-plugins: FAIL"
    exit 1
fi
echo "default-plugins: OK"

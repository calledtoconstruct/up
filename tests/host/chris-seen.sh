#!/bin/bash
# Chris notes that were seen and not patched: cache ownership, package install, missing apps.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

home="$tmp/home"
mkdir -p "$home/.cache/starship" "$home/.config"
chown_log="$tmp/chown.log"
: > "$chown_log"

# Run the theme ownership helper as if root were writing another user's home.
id() {
    if [ "${1:-}" = "-u" ]; then
        echo 0
        return 0
    fi
    command id "$@"
}
stat() {
    if [ "${1:-}" = "-c" ] && [ "${2:-}" = "%U:%G" ]; then
        echo "joseph:joseph"
        return 0
    fi
    command stat "$@"
}
chown() {
    printf '%s\n' "$*" >> "$chown_log"
}
chmod() { :; }

# shellcheck disable=SC1090
eval "$(awk '/^own_written_home_files\(\)/,/^}/' "$ROOT/configs/scripts/switch-theme.sh")"
HOME="$home" own_written_home_files
unset -f id stat chown chmod

if grep -Fq "$home/.cache" "$chown_log"; then
    ok "theme ownership returns ~/.cache to the home owner"
else
    bad "theme ownership leaves ~/.cache with the root writer"
fi

if grep -Fq '.cache' "$ROOT/bin/up-update"; then
    ok "up-update returns ~/.cache to the account owner"
else
    bad "up-update does not return ~/.cache to the account owner"
fi

bin="$tmp/bin"
mkdir -p "$bin"
pacman_log="$tmp/pacman.log"
: > "$pacman_log"
cat > "$bin/sudo" << 'EOF'
#!/bin/bash
exec "$@"
EOF
cat > "$bin/pacman" << EOF
#!/bin/bash
printf '%s\n' "\$*" >> "$pacman_log"
if [ "\${1:-}" = "-Slq" ]; then
    echo demo-pkg
fi
exit 0
EOF
cat > "$bin/fzf" << 'EOF'
#!/bin/bash
echo demo-pkg
EOF
chmod +x "$bin/sudo" "$bin/pacman" "$bin/fzf"

if PATH="$bin:/usr/bin:/bin" "$ROOT/bin/up-pkg-install" demo-pkg >/dev/null; then
    :
else
    bad "up-pkg-install demo-pkg exited nonzero"
fi
if grep -Eq -- '(^|[[:space:]])-Syu([[:space:]]|$)' "$pacman_log"; then
    ok "named package install refreshes and upgrades first"
else
    bad "named package install does not refresh the package list"
    cat "$pacman_log" || true
fi

: > "$pacman_log"
if PATH="$bin:/usr/bin:/bin" "$ROOT/bin/up-pkg-install" </dev/null >/dev/null; then
    :
else
    bad "up-pkg-install picker exited nonzero"
fi
if grep -Eq -- '(^|[[:space:]])-Syu([[:space:]]|$)' "$pacman_log"; then
    ok "picked package install refreshes and upgrades first"
else
    bad "picked package install does not refresh the package list"
    cat "$pacman_log" || true
fi

if grep -Fq 'up-launch-or-notify obsidian' "$ROOT/configs/keybindings.toml" \
    && grep -Fq 'up-launch-or-notify --terminal lazydocker' "$ROOT/configs/keybindings.toml"; then
    ok "Obsidian and Docker shortcuts notify when the program is missing"
else
    bad "Obsidian or Docker shortcut still launches a missing program directly"
fi

exit "$fail"

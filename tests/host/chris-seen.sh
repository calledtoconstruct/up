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
    # The temp home is owned by whoever runs the test. Do not pretend it is joseph.
    if [ "${1:-}" = "-c" ] && [ "${2:-}" = "%U:%G" ] && [ "${3:-}" = "$home" ]; then
        command stat -c '%U:%G' "$home"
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
if grep -Fq "$home/.cache" "$chown_log"; then
    ok "theme ownership returns ~/.cache to the home owner"
else
    bad "theme ownership leaves ~/.cache with the root writer"
fi

# A relocated cache is a symlink. chown -R does not enter it.
real_cache="$tmp/real-cache"
mkdir -p "$real_cache/starship"
rm -rf "$home/.cache"
ln -s "$real_cache" "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$real_cache" "$chown_log"; then
    ok "theme ownership follows a symlinked ~/.cache"
else
    bad "theme ownership leaves a symlinked ~/.cache root-owned"
fi

# A cache symlink to / must not hand the whole filesystem to the account.
rm -f "$home/.cache"
ln -s / "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if awk '{print $NF}' "$chown_log" | grep -qx '/'; then
    bad "theme ownership chowns / through a cache symlink"
else
    ok "theme ownership does not chown / through a cache symlink"
fi

# A link to a directory the account does not own must stay untouched.
rm -f "$home/.cache"
ln -s /usr "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if awk '{print $NF}' "$chown_log" | grep -qx '/usr'; then
    bad "theme ownership chowns /usr through a cache symlink"
else
    ok "theme ownership leaves a cache symlink to /usr alone"
fi
unset -f id stat chown chmod

if grep -Fq '.cache' "$ROOT/bin/up-update"; then
    ok "up-update returns ~/.cache to the account owner"
else
    bad "up-update does not return ~/.cache to the account owner"
fi
if awk '/for extra in/,/^[[:space:]]*done/' "$ROOT/bin/up-update" | grep -q 'readlink -f'; then
    ok "up-update follows a symlinked home path before chown"
else
    bad "up-update chowns a symlinked ~/.cache without following it"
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

# Offline, or one unreachable repo, makes -Syu fail. A cached package
# should still install from the local database.
cat > "$bin/pacman" << EOF
#!/bin/bash
printf '%s\n' "\$*" >> "$pacman_log"
if [ "\${1:-}" = "-Slq" ]; then
    echo demo-pkg
    exit 0
fi
if [ "\${1:-}" = "-Sy" ]; then
    exit 1
fi
exit 0
EOF
chmod +x "$bin/pacman"
: > "$pacman_log"
if PATH="$bin:/usr/bin:/bin" "$ROOT/bin/up-pkg-install" demo-pkg >/dev/null \
    && grep -Eq -- '(^|[[:space:]])-S --needed --noconfirm demo-pkg$' "$pacman_log"; then
    ok "a cached install continues when the package refresh fails"
else
    bad "a failed refresh stops a cached package install"
    cat "$pacman_log" || true
fi

# A refresh that worked and an upgrade that failed must not install anyway.
cat > "$bin/pacman" << EOF
#!/bin/bash
printf '%s\n' "\$*" >> "$pacman_log"
if [ "\${1:-}" = "-Syu" ]; then
    exit 1
fi
exit 0
EOF
chmod +x "$bin/pacman"
: > "$pacman_log"
if PATH="$bin:/usr/bin:/bin" "$ROOT/bin/up-pkg-install" demo-pkg >/dev/null; then
    bad "a failed upgrade still installed the package"
    cat "$pacman_log" || true
elif grep -Eq -- '(^|[[:space:]])-S --needed --noconfirm demo-pkg$' "$pacman_log"; then
    bad "a failed upgrade fell back to a local install"
    cat "$pacman_log" || true
else
    ok "a failed upgrade does not install from the new package list"
fi

if grep -Fq 'up-launch-or-notify obsidian' "$ROOT/configs/keybindings.toml" \
    && grep -Fq 'up-launch-or-notify --terminal lazydocker' "$ROOT/configs/keybindings.toml"; then
    ok "Obsidian and Docker shortcuts notify when the program is missing"
else
    bad "Obsidian or Docker shortcut still launches a missing program directly"
fi

exit "$fail"

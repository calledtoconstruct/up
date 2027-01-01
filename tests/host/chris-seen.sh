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
export UP_HOME_OWNER_TRACE="$chown_log"

# shellcheck disable=SC1090
# shellcheck disable=SC1091
source "$ROOT/configs/scripts/home-owner.sh"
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

# A stable symlink chain to a cache the account owns is the relocated cache.
hop="$tmp/hop"
ln -s "$real_cache" "$hop"
rm -f "$home/.cache"
ln -s "$hop" "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$real_cache" "$chown_log"; then
    ok "theme ownership follows a symlink chain to an owned cache"
else
    bad "theme ownership leaves a symlink chain to an owned cache root-owned"
    cat "$chown_log" || true
fi

# The same chain must not land on a system directory.
rm -f "$home/.cache" "$hop"
ln -s /usr "$hop"
ln -s "$hop" "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if awk '{print $NF}' "$chown_log" | grep -qx '/usr'; then
    bad "theme ownership chowns /usr through a symlink chain"
else
    ok "theme ownership leaves a symlink chain to /usr alone"
fi

# ~/.config is often a symlink. The repair still has to reach the files root wrote.
rm -rf "$home/.config"
mkdir -p "$home/dot-config"
printf 'aetherweft\n' > "$home/dot-config/up-theme"
ln -s "$home/dot-config" "$home/.config"
rm -f "$home/.cache"
mkdir -p "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$home/dot-config/up-theme" "$chown_log"; then
    ok "theme ownership repairs a file under a symlinked ~/.config"
else
    bad "theme ownership skips a file under a symlinked ~/.config"
    cat "$chown_log" || true
fi

# A FIFO in the cache must not block the repair.
mkfifo "$home/.cache/block-pipe"
: > "$chown_log"
if timeout 5 python3 "$ROOT/configs/scripts/home-owner.py" \
    "$home/.cache" "$(command stat -c '%U:%G' "$home")" "$home"; then
    ok "theme ownership does not block on a cache FIFO"
else
    bad "theme ownership blocks on a cache FIFO"
fi
rm -f "$home/.cache/block-pipe"

# A relative link that crosses another symlink must repair the real target.
mkdir -p "$home/a/secret" "$home/c/d" "$home/c/secret"
ln -s "$home/c/d" "$home/a/b"
rm -rf "$home/.cache"
ln -s "a/b/../secret" "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$home/c/secret" "$chown_log" && ! grep -Fq "$home/a/secret" "$chown_log"; then
    ok "theme ownership repairs the real relative symlink target"
else
    bad "theme ownership repairs the lexical relative symlink path"
    cat "$chown_log" || true
fi

# An owned runtime directory is not a relocated cache.
runtime="/run/user/$(command id -u)"
if [ -d "$runtime" ]; then
    rm -rf "$home/.cache"
    ln -s "$runtime" "$home/.cache"
    : > "$chown_log"
    if ! timeout 5 python3 "$ROOT/configs/scripts/home-owner.py" \
        "$home/.cache" "$(command stat -c '%U:%G' "$home")" "$home"; then
        bad "theme ownership blocks on an owned runtime directory"
    elif grep -Fq "$runtime" "$chown_log"; then
        bad "theme ownership repairs an owned runtime directory"
        cat "$chown_log" || true
    else
        ok "theme ownership leaves an owned runtime directory alone"
    fi
else
    ok "theme ownership leaves an owned runtime directory alone"
fi

# A repair error must not abort the caller.
if repair_home_path "$home/.cache" "no-such-user:no-such-user" "$home"; then
    ok "a failed ownership repair does not abort the caller"
else
    bad "a failed ownership repair aborts the caller"
fi

# A relocated cache the account owns stays repairable under /var/tmp.
var_cache="/var/tmp/up-cache-test-$$"
mkdir -p "$var_cache"
rm -f "$home/.cache"
ln -s "$var_cache" "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$var_cache" "$chown_log"; then
    ok "theme ownership repairs an owned cache under /var/tmp"
else
    bad "theme ownership skips an owned cache under /var/tmp"
    cat "$chown_log" || true
fi
rm -rf "$var_cache"

# A relocated cache the account owns stays repairable under /dev/shm.
shm_cache="/dev/shm/up-cache-test-$$"
mkdir -p "$shm_cache"
rm -f "$home/.cache"
ln -s "$shm_cache" "$home/.cache"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$shm_cache" "$chown_log"; then
    ok "theme ownership repairs an owned cache under /dev/shm"
else
    bad "theme ownership skips an owned cache under /dev/shm"
    cat "$chown_log" || true
fi
rm -rf "$shm_cache"

# theme.conf, up-theme, and up-background are files. A symlink must still be repaired.
theme_file="$tmp/dotfiles-up-theme"
printf 'aetherweft\n' > "$theme_file"
rm -rf "$home/.config"
mkdir -p "$home/.config"
ln -s "$theme_file" "$home/.config/up-theme"
: > "$chown_log"
HOME="$home" own_written_home_files
if grep -Fq "$theme_file" "$chown_log"; then
    ok "theme ownership repairs a symlinked up-theme file"
else
    bad "theme ownership leaves a symlinked up-theme file root-owned"
    cat "$chown_log" || true
fi

# Restore a real cache directory before the remaining ownership checks.
rm -rf "$home/.cache" "$home/.config"
mkdir -p "$home/.cache" "$home/.config"

# Root can create the relocated directory. Inside this home, give it back.
inside_cache="$home/relocated-cache"
mkdir -p "$inside_cache"
rm -rf "$home/.cache"
ln -s "$inside_cache" "$home/.cache"
: > "$chown_log"
stat() {
    if [ "${1:-}" = "-c" ] && [ "${2:-}" = "%U:%G" ] && [ "${3:-}" = "$home" ]; then
        command stat -c '%U:%G' "$home"
        return 0
    fi
    if [ "${1:-}" = "-c" ] && [ "${2:-}" = "%U" ] && [ "${3:-}" = "$inside_cache" ]; then
        echo root
        return 0
    fi
    command stat "$@"
}
HOME="$home" own_written_home_files
if grep -Fq "$inside_cache" "$chown_log"; then
    ok "theme ownership returns a root-created cache directory inside the home"
else
    bad "theme ownership skips a root-created cache directory inside the home"
    cat "$chown_log" || true
fi
unset -f id stat chown chmod

if grep -Fq '.cache' "$ROOT/bin/up-update"; then
    ok "up-update returns ~/.cache to the account owner"
else
    bad "up-update does not return ~/.cache to the account owner"
fi
if awk '/for extra in/,/^[[:space:]]*done/' "$ROOT/bin/up-update" | grep -q 'repair_home_path'; then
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

# A refresh that updated a database and then failed must not install from the mixed list.
sync_dir="$tmp/sync"
mkdir -p "$sync_dir"
printf 'old\n' > "$sync_dir/core.db"
cat > "$bin/pacman" << EOF
#!/bin/bash
printf '%s\n' "\$*" >> "$pacman_log"
if [ "\${1:-}" = "-Sy" ]; then
    printf 'new\n' > "$sync_dir/core.db"
    exit 1
fi
exit 0
EOF
chmod +x "$bin/pacman"
: > "$pacman_log"
if PACMAN_SYNC_DIR="$sync_dir" PATH="$bin:/usr/bin:/bin" "$ROOT/bin/up-pkg-install" demo-pkg >/dev/null; then
    bad "a partial refresh still installed the package"
    cat "$pacman_log" || true
elif grep -Eq -- '(^|[[:space:]])-S --needed --noconfirm demo-pkg$' "$pacman_log"; then
    bad "a partial refresh fell back to a local install"
    cat "$pacman_log" || true
else
    ok "a partial refresh does not install from a mixed package list"
fi

# An unreadable sync directory must not look like an unchanged refresh.
chmod 000 "$sync_dir"
cat > "$bin/pacman" << EOF
#!/bin/bash
printf '%s\n' "\$*" >> "$pacman_log"
if [ "\${1:-}" = "-Sy" ]; then
    exit 1
fi
exit 0
EOF
chmod +x "$bin/pacman"
: > "$pacman_log"
if PACMAN_SYNC_DIR="$sync_dir" PATH="$bin:/usr/bin:/bin" "$ROOT/bin/up-pkg-install" demo-pkg >/dev/null; then
    bad "an unreadable sync directory still installed the package"
    cat "$pacman_log" || true
elif grep -Eq -- '(^|[[:space:]])-S --needed --noconfirm demo-pkg$' "$pacman_log"; then
    bad "an unreadable sync directory fell back to a local install"
    cat "$pacman_log" || true
else
    ok "an unreadable sync directory does not install from the local list"
fi
chmod 700 "$sync_dir"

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

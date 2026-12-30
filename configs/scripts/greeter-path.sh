#!/bin/bash
# Decide whether the greeter helper may copy a wallpaper. Sourced, not run.

greeter_source_ok() {
    local src="${1:-}"
    local resolved root roots
    local -a allowed=()

    [ -n "$src" ] || return 1
    [ -e "$src" ] || return 1
    resolved=$(realpath -e -- "$src" 2>/dev/null) || return 1
    [ -f "$resolved" ] && [ ! -L "$resolved" ] || return 1

    roots="${UP_GREETER_BACKGROUND_ROOTS:-/usr/local/share/up/configs/backgrounds:/usr/share/backgrounds}"
    IFS=: read -r -a allowed <<<"$roots"
    allowed+=("${UP_GREETER_HOME_ROOT:-/home}")

    local ok=1
    for root in "${allowed[@]}"; do
        [ -n "$root" ] || continue
        root=$(realpath -e -- "$root" 2>/dev/null) || continue
        case "$resolved" in
            "$root"/*) ok=0; break ;;
        esac
    done
    [ "$ok" -eq 0 ] || return 1

    # JPEG or PNG only. A text file or a private key is not a wallpaper.
    local magic
    magic=$(od -An -tx1 -N4 -- "$resolved" 2>/dev/null | tr -d ' \n')
    case "$magic" in
        ffd8ff*) return 0 ;;
        89504e47) return 0 ;;
    esac
    return 1
}

# Copy a wallpaper without following a symlink swapped in after the path check.
# The opened file must still sit under an allowed tree, and the destination
# directory must not be writable by anyone except root.
greeter_copy_image() {
    local src="${1:-}"
    local dest="${2:-}"
    local roots
    [ -n "$src" ] && [ -n "$dest" ] || return 1
    roots="${UP_GREETER_BACKGROUND_ROOTS:-/usr/local/share/up/configs/backgrounds:/usr/share/backgrounds}"
    roots="$roots:${UP_GREETER_HOME_ROOT:-/home}"
    python3 - "$src" "$dest" "$roots" <<'PY'
import os
import stat
import sys
import tempfile

src, dest, roots = sys.argv[1], sys.argv[2], sys.argv[3]

def allowed(path):
    for root in roots.split(":"):
        if not root:
            continue
        try:
            root = os.path.realpath(root)
        except OSError:
            continue
        if path == root or path.startswith(root + os.sep):
            return True
    return False

try:
    fd = os.open(src, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
except OSError:
    sys.exit(3)
try:
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode):
        sys.exit(3)
    fd_path = os.readlink("/proc/self/fd/%d" % fd)
    if fd_path.endswith(" (deleted)") or not allowed(fd_path):
        sys.exit(3)
    magic = os.read(fd, 8)
    if not (magic.startswith(b"\xff\xd8\xff") or magic.startswith(b"\x89PNG")):
        sys.exit(3)
    os.lseek(fd, 0, os.SEEK_SET)
    dest_dir = os.path.dirname(dest) or "."
    dest_info = os.stat(dest_dir, follow_symlinks=False)
    if not stat.S_ISDIR(dest_info.st_mode) or dest_info.st_mode & 0o022:
        sys.exit(3)
    tmp_fd, tmp_path = tempfile.mkstemp(prefix=".current.", dir=dest_dir)
    try:
        while True:
            chunk = os.read(fd, 1024 * 1024)
            if not chunk:
                break
            os.write(tmp_fd, chunk)
        os.fchmod(tmp_fd, 0o644)
        if os.geteuid() == 0:
            os.fchown(tmp_fd, 0, 0)
        os.close(tmp_fd)
        tmp_fd = -1
        check = os.open(tmp_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
        try:
            if not stat.S_ISREG(os.fstat(check).st_mode):
                sys.exit(3)
        finally:
            os.close(check)
        os.replace(tmp_path, dest)
        tmp_path = ""
    finally:
        if tmp_fd >= 0:
            os.close(tmp_fd)
        if tmp_path:
            try:
                os.unlink(tmp_path)
            except OSError:
                pass
finally:
    os.close(fd)
PY
}

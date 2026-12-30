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
# The destination is replaced, so a symlink left at current.jpg is not written through.
greeter_copy_image() {
    local src="${1:-}"
    local dest="${2:-}"
    [ -n "$src" ] && [ -n "$dest" ] || return 1
    python3 - "$src" "$dest" <<'PY'
import os
import stat
import sys
import tempfile

src, dest = sys.argv[1], sys.argv[2]
try:
    fd = os.open(src, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
except OSError:
    sys.exit(3)
try:
    info = os.fstat(fd)
    if not stat.S_ISREG(info.st_mode):
        sys.exit(3)
    magic = os.read(fd, 8)
    if not (magic.startswith(b"\xff\xd8\xff") or magic.startswith(b"\x89PNG")):
        sys.exit(3)
    os.lseek(fd, 0, os.SEEK_SET)
    dest_dir = os.path.dirname(dest) or "."
    tmp_fd, tmp_path = tempfile.mkstemp(prefix=".current.", dir=dest_dir)
    try:
        with os.fdopen(tmp_fd, "wb") as out:
            while True:
                chunk = os.read(fd, 1024 * 1024)
                if not chunk:
                    break
                out.write(chunk)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, dest)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise
finally:
    os.close(fd)
PY
}

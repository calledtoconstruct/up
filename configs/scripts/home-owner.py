#!/usr/bin/env python3
"""Return root-owned home files to the account without following a replaced path."""

import grp
import os
import pwd
import stat
import sys


def trace(path: str) -> None:
    log = os.environ.get("UP_HOME_OWNER_TRACE")
    if not log:
        return
    with open(log, "a", encoding="utf-8") as handle:
        handle.write(path + "\n")


def fd_path(fd: int) -> str:
    return os.readlink(f"/proc/self/fd/{fd}")


def open_dir(path: str) -> int:
    return os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)


def resolve_fd(path: str) -> int:
    """Open an absolute path, following symlinks one component at a time."""
    if not path.startswith("/"):
        raise OSError("path is not absolute")
    fd = open_dir("/")
    pending = [part for part in path.split("/") if part and part != "."]
    follows = 0
    try:
        while pending:
            part = pending.pop(0)
            if part == "..":
                parent = os.open("..", os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC, dir_fd=fd)
                os.close(fd)
                fd = parent
                continue
            info = os.stat(part, dir_fd=fd, follow_symlinks=False)
            if stat.S_ISLNK(info.st_mode):
                follows += 1
                if follows > 40:
                    raise OSError("too many symlinks")
                raw = os.readlink(part, dir_fd=fd)
                extra = [item for item in raw.split("/") if item and item != "."]
                if raw.startswith("/"):
                    os.close(fd)
                    fd = open_dir("/")
                pending = extra + pending
                continue
            flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC
            if pending:
                flags |= os.O_DIRECTORY
            nxt = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = nxt
        return fd
    except Exception:
        os.close(fd)
        raise


def inside(home: str, path: str) -> bool:
    return path == home or path.startswith(home + "/")


def system_path(path: str) -> bool:
    if path == "/run/media" or path.startswith("/run/media/"):
        return False
    if path == "/dev/shm" or path.startswith("/dev/shm/"):
        return False
    if path in {
        "/",
        "/bin",
        "/boot",
        "/dev",
        "/etc",
        "/lib",
        "/lib64",
        "/proc",
        "/root",
        "/run",
        "/sbin",
        "/sys",
        "/usr",
        "/var",
    }:
        return True
    prefixes = (
        "/bin/",
        "/boot/",
        "/dev/",
        "/etc/",
        "/lib/",
        "/lib64/",
        "/proc/",
        "/root/",
        "/run/",
        "/sbin/",
        "/sys/",
        "/usr/",
    )
    if path.startswith(prefixes):
        return True
    return path.startswith("/var/") and path != "/var/tmp" and not path.startswith("/var/tmp/")


def repair_fd(fd: int, uid: int, gid: int) -> None:
    info = os.fstat(fd)
    if info.st_uid == 0:
        os.fchown(fd, uid, gid)
    if not stat.S_ISDIR(info.st_mode):
        return
    for name in os.listdir(fd):
        try:
            child = os.open(
                name,
                os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC,
                dir_fd=fd,
            )
        except OSError:
            continue
        try:
            repair_fd(child, uid, gid)
        finally:
            os.close(child)


def allowed(home: str, target: str, fd: int, uid: int) -> bool:
    if target == "/" or system_path(target):
        return False
    if inside(home, target):
        return True
    return os.fstat(fd).st_uid == uid


def main() -> int:
    path, owner, home = sys.argv[1:4]
    user, group = owner.split(":", 1)
    uid = pwd.getpwnam(user).pw_uid
    gid = grp.getgrnam(group).gr_gid
    home_fd = resolve_fd(home)
    try:
        home_real = fd_path(home_fd)
        target_fd = resolve_fd(path)
        try:
            target = fd_path(target_fd)
            if not allowed(home_real, target, target_fd, uid):
                return 0
            repair_fd(target_fd, uid, gid)
            trace(target)
        finally:
            os.close(target_fd)
    finally:
        os.close(home_fd)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        sys.exit(0)

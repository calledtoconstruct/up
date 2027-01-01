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


def open_walk(path: str) -> int:
    """Open an absolute path. Any symlink component fails the open."""
    if path == "/":
        return os.open("/", os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    if not path.startswith("/"):
        raise OSError("path is not absolute")
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    parts = [part for part in path.split("/") if part]
    if any(part in (".", "..") for part in parts):
        os.close(fd)
        raise OSError("path is not normalized")
    try:
        for index, part in enumerate(parts):
            flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC
            if index != len(parts) - 1:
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
                os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=fd,
            )
        except OSError:
            continue
        try:
            repair_fd(child, uid, gid)
        finally:
            os.close(child)


def allowed(home: str, target: str, fd: int, uid: int) -> bool:
    if target == "/":
        return False
    if inside(home, target):
        return True
    return os.fstat(fd).st_uid == uid


def main() -> int:
    path, owner, home = sys.argv[1:4]
    user, group = owner.split(":", 1)
    uid = pwd.getpwnam(user).pw_uid
    gid = grp.getgrnam(group).gr_gid
    home = os.path.normpath(home)
    path = os.path.normpath(path)

    parent_name = os.path.dirname(path)
    base = os.path.basename(path)
    try:
        parent_fd = open_walk(parent_name)
    except OSError:
        return 0
    try:
        try:
            link_fd = os.open(
                base,
                os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC,
                dir_fd=parent_fd,
            )
        except OSError:
            return 0
        try:
            info = os.fstat(link_fd)
            if stat.S_ISLNK(info.st_mode):
                raw = os.readlink(base, dir_fd=parent_fd)
                target = raw if raw.startswith("/") else os.path.join(parent_name, raw)
                target = os.path.normpath(target)
            else:
                target = path
        finally:
            os.close(link_fd)
    finally:
        os.close(parent_fd)

    try:
        target_fd = open_walk(target)
    except OSError:
        return 0
    try:
        if not allowed(home, target, target_fd, uid):
            return 0
        repair_fd(target_fd, uid, gid)
        trace(target)
    finally:
        os.close(target_fd)
    return 0


if __name__ == "__main__":
    sys.exit(main())

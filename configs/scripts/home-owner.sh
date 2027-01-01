#!/bin/bash
# Return root-written home files to the account.
# The repair opens each path without following a symlink component, then
# changes only root-owned files on the opened inode.

repair_home_path() {
    local path=$1 owner=$2 home=$3
    local helper
    helper=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    python3 "$helper/home-owner.py" "$path" "$owner" "$home" || true
}

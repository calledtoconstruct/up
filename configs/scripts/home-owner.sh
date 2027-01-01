#!/bin/bash
# Return root-written home files to the account.
# A symlink is followed only when the target stays in that home, the account
# already owns it, or root created it under a directory the account owns.
# System trees stay untouched. Only files root owns are reassigned, and the
# chown does not follow a path that is replaced after the check.

home_owner_system_path() {
    case "$1" in
        /|/usr|/usr/*|/etc|/etc/*|/var|/var/*|/boot|/boot/*|/bin|/bin/*|/sbin|/sbin/*|/lib|/lib/*|/lib64|/lib64/*|/root|/root/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/run|/run/*|/opt|/opt/*|/home|/home/*)
            return 0
            ;;
    esac
    return 1
}

home_owner_inside() {
    local home=$1 path=$2
    [ "$path" = "$home" ] && return 0
    case "$path" in
        "$home"/*) return 0 ;;
    esac
    return 1
}

repair_home_path() {
    local path=$1 owner=$2 home=$3
    local user=${owner%%:*}
    local real_home target target_owner parent parent_owner

    [ -e "$path" ] || return 0
    real_home=$(readlink -f "$home" 2>/dev/null || true)
    [ -n "$real_home" ] || return 0

    target=$path
    if [ -L "$path" ]; then
        target=$(readlink -f "$path" 2>/dev/null || true)
        [ -n "$target" ] || return 0
        if home_owner_system_path "$target" && ! home_owner_inside "$real_home" "$target"; then
            return 0
        fi
        target_owner=$(stat -c '%U' "$target" 2>/dev/null || true)
        [ -n "$target_owner" ] || return 0
        if home_owner_inside "$real_home" "$target"; then
            :
        elif [ "$target_owner" = "$user" ]; then
            :
        elif [ "$target_owner" = root ]; then
            parent=$(dirname "$target")
            parent_owner=$(stat -c '%U' "$parent" 2>/dev/null || true)
            [ "$parent_owner" = "$user" ] || return 0
        else
            return 0
        fi
    fi

    # -h leaves a replacement symlink alone. --from=root leaves other owners alone.
    if [ -d "$target" ] && [ ! -L "$target" ]; then
        chown -hRP --from=root "$owner" "$target" 2>/dev/null || true
    elif [ -e "$target" ] && [ ! -L "$target" ]; then
        chown -h --from=root "$owner" "$target" 2>/dev/null || true
    fi
}

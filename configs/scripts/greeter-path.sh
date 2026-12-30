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

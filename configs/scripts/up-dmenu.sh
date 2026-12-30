#!/bin/bash
# Shared dmenu picker. Prefer rofi, then a terminal fzf, then stdin.

up_dmenu() {
    local prompt="${1:-Choose}"
    shift || true

    if command -v rofi >/dev/null 2>&1; then
        rofi -dmenu -i -p "$prompt" -kb-cancel Escape "$@"
        return
    fi

    if [ -n "${DISPLAY:-}" ] && command -v alacritty >/dev/null 2>&1 && command -v fzf >/dev/null 2>&1; then
        local tmp status
        tmp=$(mktemp)
        status=0
        alacritty --class up-dmenu -e bash -lc "fzf --prompt=$(printf '%q' "$prompt> ") > $(printf '%q' "$tmp")" || status=$?
        if [ "$status" -eq 0 ] && [ -s "$tmp" ]; then
            cat "$tmp"
        fi
        rm -f "$tmp"
        return 0
    fi

    local -a options=()
    local line choice=""
    while IFS= read -r line; do
        [ -n "$line" ] && options+=("$line")
    done

    if { true >/dev/tty; } 2>/dev/null; then
        local i=1
        printf '%s\n' "$prompt" > /dev/tty
        for line in "${options[@]}"; do
            printf '%2d) %s\n' "$i" "$line" > /dev/tty
            i=$((i + 1))
        done
        printf '> ' > /dev/tty
        read -r choice < /dev/tty || true
        if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "${#options[@]}" ]; then
            printf '%s\n' "${options[$((choice - 1))]}"
            return 0
        fi
        printf '%s\n' "$choice"
        return 0
    fi

    return 1
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    up_dmenu "$@"
fi

#!/bin/bash
# Shared picker. UpQuick is the desktop shell.
# upquick --pick reads the rows on stdin and prints the chosen row.
# Exit 0 is a choice, 1 is cancel, and 2 means the picker could not run.

up_dmenu() {
    local prompt="${1:-Choose}"
    shift || true

    local -a options=()
    local line choice=""
    while IFS= read -r line; do
        [ -n "$line" ] && options+=("$line")
    done

    if [ ${#options[@]} -eq 0 ]; then
        return 1
    fi

    local upquick_bin="${UPQUICK_BIN:-upquick}"
    local pick_status=0
    if [ ${#options[@]} -le 256 ] && [ -n "${DISPLAY:-}" ] && command -v "$upquick_bin" >/dev/null 2>&1; then
        choice=$(printf '%s\n' "${options[@]}" | "$upquick_bin" --pick "$prompt") || pick_status=$?
        if [ "$pick_status" -eq 0 ]; then
            printf '%s\n' "$choice"
            return 0
        fi
        # Exit 1 is a cancel, including a temporary picker that has already exited.
        if [ "$pick_status" -eq 1 ]; then
            return 1
        fi
    fi

    if [ -n "${DISPLAY:-}" ] && command -v alacritty >/dev/null 2>&1 && command -v fzf >/dev/null 2>&1; then
        local tmp_in tmp_out status
        tmp_in=$(mktemp)
        tmp_out=$(mktemp)
        status=0
        printf '%s\n' "${options[@]}" > "$tmp_in"
        alacritty --class up-dmenu -e bash -lc "fzf --prompt=$(printf '%q' "$prompt> ") < $(printf '%q' "$tmp_in") > $(printf '%q' "$tmp_out")" || status=$?
        if [ "$status" -eq 0 ] && [ -s "$tmp_out" ]; then
            cat "$tmp_out"
        fi
        rm -f "$tmp_in" "$tmp_out"
        return 0
    fi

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

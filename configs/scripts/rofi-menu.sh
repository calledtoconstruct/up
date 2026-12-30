#!/bin/bash
# Menu stack helpers for --invoke. Interactive menus run through UpQuick.

if [ -n "${ROFI_MENU_LOADED:-}" ]; then
    return 0 2>/dev/null || exit 0
fi
ROFI_MENU_LOADED=1

declare -a MENU_STACK=()

menu_stack_reset() {
    MENU_STACK=()
}

menu_stack_push() {
    local id="${1:-}"
    if [ -z "$id" ]; then
        echo "menu_stack_push: empty id" >&2
        return 1
    fi
    MENU_STACK+=("$id")
}

menu_stack_peek() {
    local n=${#MENU_STACK[@]}
    if [ "$n" -eq 0 ]; then
        return 1
    fi
    printf '%s\n' "${MENU_STACK[$((n - 1))]}"
}

export -f menu_stack_reset menu_stack_push menu_stack_peek \
    2>/dev/null || true

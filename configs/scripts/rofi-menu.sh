#!/bin/bash
# Menu stack helpers for --invoke. Interactive menus run through UpQuick.

if [ -n "${ROFI_MENU_LOADED:-}" ]; then
    return 0 2>/dev/null || exit 0
fi
ROFI_MENU_LOADED=1

MENU_BACK_LABEL="←  Back"

MENU_RESULT_SELECT=0
MENU_RESULT_BACK=1
MENU_RESULT_CANCEL=2

MENU_CHOICE=""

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

menu_stack_pop() {
    local n=${#MENU_STACK[@]}
    if [ "$n" -eq 0 ]; then
        return 1
    fi
    unset "MENU_STACK[$((n - 1))]"
    # Re-compact (bash sparse arrays after unset)
    MENU_STACK=("${MENU_STACK[@]}")
}

menu_stack_peek() {
    local n=${#MENU_STACK[@]}
    if [ "$n" -eq 0 ]; then
        return 1
    fi
    printf '%s\n' "${MENU_STACK[$((n - 1))]}"
}

menu_stack_depth() {
    printf '%s\n' "${#MENU_STACK[@]}"
}

menu_stack_is_root() {
    [ "${#MENU_STACK[@]}" -le 1 ]
}

menu_is_back() {
    local choice="${1:-}"
    [ -z "$choice" ] && return 1
    [ "$choice" = "$MENU_BACK_LABEL" ] && return 0
    case "$choice" in
        "← Back"|"←Back"|"←  Back"|"⬅  Back"|"⬅ Back") return 0 ;;
    esac
    if [[ "$choice" =~ ^[[:space:]]*←[[:space:]]+Back[[:space:]]*$ ]]; then
        return 0
    fi
    return 1
}

menu_normalize_options() {
    local raw="$1"
    if [[ "$raw" == *'\n'* ]]; then
        raw=$(printf '%b' "$raw")
    fi
    printf '%s\n' "$raw" | sed '/^$/d'
}

menu_pick() {
    local prompt="${1:-Menu}"
    local options_raw="${2:-}"
    local lines="${3:-}"
    local width="${4:-400}"

    local options
    options=$(menu_normalize_options "$options_raw")

    local is_root=false
    if menu_stack_is_root; then
        is_root=true
    fi

    if [ "$is_root" = false ]; then
        if [ -n "$options" ]; then
            options="${options}"$'\n'"${MENU_BACK_LABEL}"
        else
            options="${MENU_BACK_LABEL}"
        fi
    fi

    if [ -z "$options" ]; then
        MENU_CHOICE=""
        if [ "$is_root" = true ]; then
            return "$MENU_RESULT_CANCEL"
        fi
        return "$MENU_RESULT_BACK"
    fi

    local count
    count=$(printf '%s\n' "$options" | wc -l)
    if [ -z "$lines" ] || [ "$lines" -lt 1 ] 2>/dev/null; then
        lines=$count
    fi
    # Cap visible lines so tall lists still scroll
    if [ "$lines" -gt 15 ]; then
        lines=15
    fi

    local choice=""
    local rc=1

    # Escape, empty, or cancel → back or exit depending on stack depth
    if [ -z "$choice" ] || [ "$rc" -ne 0 ]; then
        MENU_CHOICE=""
        if [ "$is_root" = true ]; then
            return "$MENU_RESULT_CANCEL"
        fi
        return "$MENU_RESULT_BACK"
    fi

    if menu_is_back "$choice"; then
        MENU_CHOICE=""
        return "$MENU_RESULT_BACK"
    fi

    MENU_CHOICE="$choice"
    return "$MENU_RESULT_SELECT"
}

export MENU_BACK_LABEL MENU_RESULT_SELECT MENU_RESULT_BACK MENU_RESULT_CANCEL
export -f menu_stack_reset menu_stack_push menu_stack_pop menu_stack_peek \
    menu_stack_depth menu_stack_is_root menu_is_back menu_normalize_options menu_pick \
    2>/dev/null || true

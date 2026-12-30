#!/bin/bash
# Error handling for setup.sh. Do NOT set shell options here.

if [ -n "${ERROR_HANDLING_LOADED:-}" ]; then
    return 0
fi
ERROR_HANDLING_LOADED=1

STATE_DIR="${STATE_DIR:-/up-state}"

initialize_error_handling() {
    ERROR_LOG_FILE=$(init_log_file)

    FAILED_ESSENTIAL=()
    FAILED_OPTIONAL=()
    FAILED_AUR=()
    SUCCESS_COUNT=0

    log_info "Error handling initialized"
}

update_error_status() {
    local message="$1"
    if [ -d "$STATE_DIR" ]; then
        echo "ERROR: $message" > "$STATE_DIR/status.txt"
    fi
}

log_package_failure() {
    local type="$1"
    local package="$2"
    local reason="$3"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')

    case $type in
        "essential") FAILED_ESSENTIAL+=("$package") ;;
        "optional") FAILED_OPTIONAL+=("$package") ;;
        "aur") FAILED_AUR+=("$package") ;;
    esac

    echo "[$timestamp] [FAILURE] $type package $package failed: $reason" >> "$ERROR_LOG_FILE"

    update_error_status "Package $package failed: $reason"

    case $type in
        "essential") echo -e "\033[0;31m❌ Essential package $package failed: $reason\033[0m" ;;
        "optional") echo -e "\033[1;33m⚠️  Optional package $package failed: $reason\033[0m" ;;
        "aur") echo -e "\033[1;33m⚠️  AUR package $package failed: $reason\033[0m" ;;
    esac
}

export -f initialize_error_handling
export -f log_package_failure
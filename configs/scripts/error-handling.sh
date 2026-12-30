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

export -f initialize_error_handling

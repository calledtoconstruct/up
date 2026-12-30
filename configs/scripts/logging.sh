#!/bin/bash
# Shared logging for bootstrap, setup, and update scripts.
# Do NOT set shell options here; they affect the calling script.

if [ -n "${LOGGING_LOADED:-}" ]; then
    return 0
fi
LOGGING_LOADED=1

if [ -z "${UP_ROOT:-}" ]; then
    echo "ERROR: UP_ROOT environment variable not set"
    exit 1
fi

source "$UP_ROOT/configs/scripts/colors.sh"

get_log_file() {
    local log_file=""

    if [ -n "${UP_LOG_FILE:-}" ]; then
        echo "$UP_LOG_FILE"
        return
    fi

    # mkdir -p succeeds on an existing root-owned dir; still check -w.
    if mkdir -p "/var/log/up" 2>/dev/null && [ -w "/var/log/up" ]; then
        log_file="/var/log/up/install.log"
    elif mkdir -p "$HOME/.var/log/up" 2>/dev/null && [ -w "$HOME/.var/log/up" ]; then
        log_file="$HOME/.var/log/up/install.log"
    else
        log_file="/tmp/up-install.log"
    fi

    echo "$log_file"
}

init_log_file() {
    local log_file
    log_file=$(get_log_file)

    local log_dir
    log_dir=$(dirname "$log_file")
    mkdir -p "$log_dir" 2>/dev/null || true

    echo "=== Up Installation Log ===" > "$log_file"
    echo "Timestamp: $(date)" >> "$log_file"
    echo "" >> "$log_file"

    echo "$log_file"
}

get_or_init_log_file() {
    local log_file
    log_file=$(get_log_file)

    if [ ! -f "$log_file" ]; then
        init_log_file
    fi

    echo "$log_file"
}

log_to_file() {
    local level="${1:-INFO}"
    local message="$2"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local log_file
    log_file=$(get_or_init_log_file)

    mkdir -p "$(dirname "$log_file")" 2>/dev/null || true
    echo "[$timestamp] [$level] $message" >> "$log_file" 2>/dev/null || \
        echo "[$timestamp] [$level] $message" >> /tmp/up-install.log 2>/dev/null || true
}

log_for_user() {
    local level="${1:-INFO}"
    local message="$2"

    log_to_file "$level" "$message"

    case "$level" in
        "INFO")    echo -e "${BLUE}[INFO]${NC} $message" ;;
        "SUCCESS") echo -e "${GREEN}[SUCCESS]${NC} $message" ;;
        "WARNING") echo -e "${YELLOW}[WARNING]${NC} $message" ;;
        "ERROR")   echo -e "${RED}[ERROR]${NC} $message" ;;
        "FATAL")   echo -e "${RED}[FATAL]${NC} $message" ;;
        *)         echo "$message" ;;
    esac
}

log_info() {
    log_for_user "INFO" "$1"
}

log_success() {
    log_for_user "SUCCESS" "$1"
}

log_warning() {
    log_for_user "WARNING" "$1"
}

log_error() {
    log_for_user "ERROR" "$1"
}

log_fatal() {
    log_for_user "FATAL" "$1"
    exit 1
}

log_warn() {
    log_warning "$@"
}

export -f get_log_file
export -f init_log_file
export -f get_or_init_log_file
export -f log_to_file
export -f log_for_user
export -f log_warning
export -f log_error
export -f log_fatal
export -f log_warn
export -f log_info
export -f log_success

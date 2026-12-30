#!/bin/bash
# State files for installer host/chroot coordination. Do NOT set shell options here.
#
# Answers are durable (.answer) so a consumer re-wait after a failed validation
# does not deadlock if the producer already moved on. One-shot keys such as
# error_response and pacstrap_retry must call clear_answer before read_input.

if [ -n "${STATE_UTILS_LOADED:-}" ]; then
    return 0
fi
STATE_UTILS_LOADED=1

STATE_DIR="${STATE_DIR:-/tmp/up-state}"

lock_state_dir() {
    mkdir -p "$STATE_DIR" 2>/dev/null || true
    chmod 700 "$STATE_DIR" 2>/dev/null || true
}

state_set() {
    local key="$1"
    local value="$2"
    lock_state_dir
    local dest="$STATE_DIR/$key"
    local tmp="${dest}.tmp.$$"
    printf '%s\n' "$value" > "$tmp"
    mv -f "$tmp" "$dest"
}

state_get() {
    local key="$1"
    cat "$STATE_DIR/$key" 2>/dev/null || echo ""
}

state_wait() {
    local key="$1"
    local timeout="${2:-300}"
    local elapsed=0

    while [ ! -f "$STATE_DIR/$key" ] && [ $elapsed -lt $timeout ]; do
        sleep 1
        elapsed=$((elapsed + 1))
    done

    if [ -f "$STATE_DIR/$key" ]; then
        cat "$STATE_DIR/$key"
    else
        echo ""
    fi
}

state_exists() {
    local key="$1"
    [ -f "$STATE_DIR/$key" ]
}

state_delete() {
    local key="$1"
    rm -f "$STATE_DIR/$key" 2>/dev/null || true
}

# xargs would split or quote some installer answers.
trim_value() {
    local s="${1-}"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

# Also writes TYPE.input so older readers keep working until removed.
write_answer() {
    local input_type="$1"
    local value="${2-}"
    lock_state_dir

    local answer_file="$STATE_DIR/${input_type}.answer"
    local input_file="$STATE_DIR/${input_type}.input"
    local tmp="${answer_file}.tmp.$$"

    # printf preserves empty values (e.g. optional SSH passphrase)
    printf '%s\n' "$value" > "$tmp"
    mv -f "$tmp" "$answer_file"

    tmp="${input_file}.tmp.$$"
    printf '%s\n' "$value" > "$tmp"
    mv -f "$tmp" "$input_file"

    case "$input_type" in
        password_*|disk_passphrase)
            chmod 600 "$answer_file" "$input_file" 2>/dev/null || true
            ;;
    esac

    rm -f "$STATE_DIR/${input_type}.reprompt" 2>/dev/null || true
}

clear_answer() {
    local input_type="$1"
    rm -f \
        "$STATE_DIR/${input_type}.answer" \
        "$STATE_DIR/${input_type}.input" \
        2>/dev/null || true
}

request_reprompt() {
    local input_type="$1"
    local message="${2:-Please re-enter $input_type}"
    clear_answer "$input_type"
    state_set "${input_type}.reprompt" "$message"
    state_set "waiting_for.txt" "$input_type"
}

update_phase() {
    local phase_num="$1"
    local phase_name="$2"
    state_set "current_phase.txt" "$phase_num|$phase_name"
    # File-only: safe if ever used inside command substitution
    if declare -f log_to_file >/dev/null 2>&1; then
        log_to_file "INFO" "Phase updated: $phase_num - $phase_name" 2>/dev/null || true
    fi
}

update_progress() {
    local current="$1"
    local total="$2"
    local status="$3"
    state_set "progress_current.txt" "$current"
    state_set "progress_total.txt" "$total"
    state_set "status.txt" "$status"
    if declare -f log_to_file >/dev/null 2>&1; then
        log_to_file "INFO" "Progress: $current/$total - $status" 2>/dev/null || true
    fi
}

# Prefers TYPE.input (deleted after read) over TYPE.answer (durable).
# Empty files are not treated as "use default" unless a default was given;
# intentional empty answers are accepted once a file exists.
read_input() {
    local input_type="$1"
    local default="${2-}"
    local sensitive="${3:-false}"
    local input_file="$STATE_DIR/${input_type}.input"
    local answer_file="$STATE_DIR/${input_type}.answer"
    local value=""
    local got_file=0

    mkdir -p "$STATE_DIR" 2>/dev/null || true
    state_set "waiting_for.txt" "$input_type"
    state_set "waiting_for_status.txt" "Waiting for input: $input_type"

    while true; do
        if [ -f "$STATE_DIR/install_cancelled.txt" ]; then
            log_info "Installation cancelled while waiting for $input_type" 2>/dev/null || true
            rm -f "$STATE_DIR/waiting_for.txt" "$STATE_DIR/waiting_for_status.txt" 2>/dev/null || true
            exit 1
        fi

        got_file=0
        value=""

        # Never use $(< file || true) — bash parses that as empty.
        if [ -f "$input_file" ]; then
            value=$(cat "$input_file" 2>/dev/null) || value=""
            rm -f "$input_file"
            got_file=1
        elif [ -f "$answer_file" ]; then
            value=$(cat "$answer_file" 2>/dev/null) || value=""
            got_file=1
        fi

        if [ "$got_file" -eq 0 ]; then
            sleep 1
            continue
        fi

        value=$(printf '%s' "$value" | tr -d '\r' | sed '/^$/d' | tail -n1)
        value=$(trim_value "$value")

        if [ -z "$value" ] && [ -n "$default" ]; then
            value="$default"
        fi

        break
    done

    rm -f "$STATE_DIR/waiting_for.txt" "$STATE_DIR/waiting_for_status.txt" 2>/dev/null || true

    # Callers use value=$(read_input ...); log_info would corrupt the captured value.
    if declare -f log_to_file >/dev/null 2>&1; then
        if [ "$sensitive" = "true" ]; then
            log_to_file "INFO" "Read $input_type: [REDACTED]" 2>/dev/null || true
        else
            log_to_file "INFO" "Read $input_type: $value" 2>/dev/null || true
        fi
    fi

    printf '%s\n' "$value"
}

# Returns retry, continue, or exit.
prompt_on_error() {
    local error_msg="$1"
    local options="${2:-retry_continue_exit}"

    if [ "${UP_UNATTENDED:-}" = "1" ]; then
        printf '%s\n' "continue"
        return 0
    fi
    
    clear_answer "error_response"

    state_set "install_error.txt" "$error_msg"
    state_set "error_options.txt" "$options"
    state_set "pane_state.txt" "error_pending"

    local response
    response=$(read_input "error_response")

    rm -f "$STATE_DIR/install_error.txt"
    rm -f "$STATE_DIR/error_options.txt"
    clear_answer "error_response"
    
    printf '%s\n' "$response"
}

prompt_package_error() {
    local pkg_type="$1"
    shift
    local failed_pkgs=("$@")

    if [ "${UP_UNATTENDED:-}" = "1" ]; then
        if [ "$pkg_type" = "essential" ]; then
            printf '%s\n' "retry"
        else
            printf '%s\n' "continue"
        fi
        return 0
    fi
    
    local error_msg="Failed to install $pkg_type packages"

    clear_answer "error_response"

    state_set "install_error.txt" "$error_msg"
    mkdir -p "$STATE_DIR" 2>/dev/null || true
    printf "%s\n" "${failed_pkgs[@]}" > "$STATE_DIR/failed_packages.txt"
    state_set "error_options.txt" "retry_continue_exit"
    state_set "pane_state.txt" "error_pending"

    local response
    response=$(read_input "error_response")

    rm -f "$STATE_DIR/install_error.txt"
    rm -f "$STATE_DIR/failed_packages.txt"
    rm -f "$STATE_DIR/error_options.txt"
    clear_answer "error_response"
    
    printf '%s\n' "$response"
}

export -f state_set state_get state_wait state_exists state_delete
export -f trim_value write_answer clear_answer request_reprompt
export -f update_phase update_progress read_input
export -f prompt_on_error prompt_package_error

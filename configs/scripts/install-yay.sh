#!/bin/bash
# Function to install yay AUR helper
# Usage: source this file and call install_yay
# Sets: YAY_AVAILABLE=true if successful, false otherwise

set -euo pipefail

# Global state variable - can be checked after install_yay completes
YAY_AVAILABLE=false
export YAY_AVAILABLE

# Helper to log to file only
_yay_log() {
    local message="$1"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local log_file="${INSTALL_LOG_FILE:-/var/log/up/install.log}"
    mkdir -p "$(dirname "$log_file")" 2>/dev/null || true
    echo "[$timestamp] [YAY] $message" >> "$log_file"
}

# Run command and log output safely (isolates TUI operations from command status)
_yay_run() {
    local tmp_file
    tmp_file=$(mktemp)
    
    # Run command, capture all output to temp file
    # Use "$@" to pass arguments properly without eval
    "$@" > "$tmp_file" 2>&1
    local cmd_status=$?
    
    # Log output through TUI (non-fatally)
    while IFS= read -r line; do
        _yay_log "  $line" || true
    done < "$tmp_file" 2>/dev/null || true
    
    rm -f "$tmp_file"
    return $cmd_status
}

install_yay() {
    # Check if yay is already available
    if command -v yay &> /dev/null; then
        _yay_log "→ yay already installed"
        YAY_AVAILABLE=true
        return 0
    fi
    
    _yay_log "→ Installing yay from the signed up-pkgs repository..."

    local up_root="${UP_ROOT:-/usr/local/share/up}"
    # shellcheck source=up-pkgs.sh
    source "$up_root/configs/scripts/up-pkgs.sh"
    if ! setup_up_pkgs_repo; then
        _yay_log "→ Warning: the signed up-pkgs repository is unavailable"
        YAY_AVAILABLE=false
        return 1
    fi

    # base-devel stays off the default install. AUR builds need it when asked.
    # The system upgrade stays on up-update.
    _yay_run pacman -S --needed --noconfirm --quiet yay git base-devel || true

    if command -v yay &> /dev/null; then
        _yay_log "→ yay installed successfully"
        YAY_AVAILABLE=true
        return 0
    fi

    _yay_log "→ Warning: yay installation failed"
    _yay_log "→ The signed up-pkgs repository must carry the yay package."
    YAY_AVAILABLE=false
    return 1
}

#!/bin/bash
# Configure UFW after package installation. Do NOT set shell options when sourced.

setup_firewall() {
    if declare -f log_info >/dev/null 2>&1; then
        log_info "Configuring UFW firewall..."
    fi

    ufw --force default deny incoming >/dev/null 2>&1 || true
    ufw --force default allow outgoing >/dev/null 2>&1 || true

    if systemctl is-enabled sshd >/dev/null 2>&1 || systemctl is-enabled sshd.service >/dev/null 2>&1; then
        ufw allow 22/tcp >/dev/null 2>&1 || true
    else
        ufw --force delete allow 22/tcp >/dev/null 2>&1 || true
        ufw --force delete allow OpenSSH >/dev/null 2>&1 || true
    fi

    ufw allow 53317/tcp comment 'LocalSend' >/dev/null 2>&1 || true
    ufw allow 53317/udp comment 'LocalSend' >/dev/null 2>&1 || true

    ufw --force enable >/dev/null 2>&1 || true
    systemctl enable ufw >/dev/null 2>&1 || true

    if declare -f log_info >/dev/null 2>&1; then
        log_info "Firewall configured: deny in / allow out / LocalSend (53317) allowed"
    fi
    return 0
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    setup_firewall
fi

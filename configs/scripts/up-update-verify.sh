#!/bin/bash
# Accept an update commit signed by the Up update key, or by GitHub when
# GitHub created the merge commit on main. Unsigned commits are refused.

up_verify_update_commit() {
    local repo="${1:-}"
    local commit="${2:-}"
    local root="${UP_ROOT:-/usr/local/share/up}"
    local key="${UP_UPDATE_KEY:-$root/configs/keys/up-update.asc}"
    local github_key="${UP_GITHUB_KEY:-$root/configs/keys/github-web-flow.asc}"
    local home status=1

    [ -n "$repo" ] && [ -n "$commit" ] || return 1
    [ -f "$key" ] || return 1

    home=$(mktemp -d)
    chmod 700 "$home"
    if GNUPGHOME="$home" gpg --batch --quiet --import "$key" >/dev/null 2>&1; then
        # A test override names the only key that test trusts.
        if [ -z "${UP_UPDATE_KEY:-}" ] && [ -f "$github_key" ]; then
            GNUPGHOME="$home" gpg --batch --quiet --import "$github_key" >/dev/null 2>&1 || true
        fi
        if GNUPGHOME="$home" git -C "$repo" verify-commit "$commit" >/dev/null 2>&1; then
            status=0
        fi
    fi
    rm -rf "$home"
    return "$status"
}

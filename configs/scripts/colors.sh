#!/bin/bash
# Shared color definitions. Do NOT set shell options here.

export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[1;33m'
export BLUE='\033[0;34m'
export CYAN='\033[0;36m'
export NC='\033[0m'

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

compute_hash() {
    md5sum | cut -d' ' -f1
}

# Returns 0 if content changed, 1 if it matches the stored hash.
content_changed() {
    local hash_file="$1"
    local new_hash
    new_hash=$(compute_hash)

    if [ -f "$hash_file" ]; then
        local old_hash
        old_hash=$(cat "$hash_file")
        if [ "$new_hash" = "$old_hash" ]; then
            return 1
        fi
    fi

    echo "$new_hash" > "$hash_file"
    return 0
}

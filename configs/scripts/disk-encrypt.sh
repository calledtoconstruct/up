#!/bin/bash
# LUKS helpers for the installer. Sourced by bootstrap.sh and setup.sh.

up_encrypt_root() {
    local part="$1"
    local passphrase="$2"
    printf '%s' "$passphrase" | cryptsetup luksFormat --batch-mode --type luks2 "$part" -
    printf '%s' "$passphrase" | cryptsetup open "$part" up-root -
}

up_luks_uuid() {
    cryptsetup luksUUID "$1"
}

up_enable_encrypted_boot() {
    local uuid="$1"
    local hooks=/etc/mkinitcpio.conf
    local grub=/etc/default/grub

    if [ -f "$hooks" ] && ! grep -q ' encrypt ' "$hooks"; then
        sed -i 's/^HOOKS=(\(.*\)block \(.*\)filesystems/HOOKS=(\1keyboard keymap block encrypt \2filesystems/' "$hooks"
        if ! grep -q ' encrypt ' "$hooks"; then
            sed -i 's/^HOOKS=(/HOOKS=(keyboard keymap encrypt /' "$hooks"
        fi
    fi

    if [ -f "$grub" ]; then
        if grep -q '^GRUB_CMDLINE_LINUX=' "$grub"; then
            sed -i "s|^GRUB_CMDLINE_LINUX=.*|GRUB_CMDLINE_LINUX=\"cryptdevice=UUID=${uuid}:up-root\"|" "$grub"
        else
            printf 'GRUB_CMDLINE_LINUX="cryptdevice=UUID=%s:up-root"\n' "$uuid" >>"$grub"
        fi
    fi

    printf 'up-root UUID=%s none luks\n' "$uuid" > /etc/crypttab
    if [ -f /root/up/.swap-encrypt ]; then
        printf 'up-swap PARTUUID=%s /dev/urandom swap,cipher=aes-xts-plain64,size=256\n' \
            "$(cat /root/up/.swap-encrypt)" >> /etc/crypttab
    fi
    chmod 644 /etc/crypttab
    mkinitcpio -P
}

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

# An initramfs built with the systemd hook unlocks the disk with sd-encrypt and
# rd.luks.name. One built with udev uses encrypt and cryptdevice. Each ignores
# the other's hook and option, and then the root disk is never found.
up_encrypt_hooks() {
    local conf="$1"
    if grep -q '^HOOKS=(.*\bsystemd\b' "$conf"; then
        grep -q '^HOOKS=(.*\bsd-encrypt\b' "$conf" \
            || sed -i 's/^\(HOOKS=(.*\)\bfilesystems\b/\1sd-encrypt filesystems/' "$conf"
        grep -q '^HOOKS=(.*\bsd-encrypt\b' "$conf"
    else
        grep -q '^HOOKS=(.*[ (]encrypt\b' "$conf" \
            || sed -i 's/^\(HOOKS=(.*\)\bfilesystems\b/\1keyboard keymap encrypt filesystems/' "$conf"
        grep -q '^HOOKS=(.*[ (]encrypt\b' "$conf"
    fi
}

up_encrypt_cmdline() {
    local conf="$1"
    local uuid="$2"
    if grep -q '^HOOKS=(.*\bsystemd\b' "$conf"; then
        printf 'rd.luks.name=%s=up-root root=/dev/mapper/up-root\n' "$uuid"
    else
        printf 'cryptdevice=UUID=%s:up-root root=/dev/mapper/up-root\n' "$uuid"
    fi
}

up_enable_encrypted_boot() {
    local uuid="$1"
    local hooks="${UP_MKINITCPIO_CONF:-/etc/mkinitcpio.conf}"
    local grub="${UP_GRUB_DEFAULT:-/etc/default/grub}"
    local crypttab="${UP_CRYPTTAB:-/etc/crypttab}"
    local cmdline

    if ! up_encrypt_hooks "$hooks"; then
        echo "Could not add the unlock step to $hooks. The encrypted disk would not start." >&2
        return 1
    fi
    cmdline=$(up_encrypt_cmdline "$hooks" "$uuid")

    if [ -f "$grub" ]; then
        if grep -q '^GRUB_CMDLINE_LINUX=' "$grub"; then
            sed -i "s|^GRUB_CMDLINE_LINUX=.*|GRUB_CMDLINE_LINUX=\"${cmdline}\"|" "$grub"
        else
            printf 'GRUB_CMDLINE_LINUX="%s"\n' "$cmdline" >>"$grub"
        fi
    fi

    printf 'up-root UUID=%s none luks\n' "$uuid" > "$crypttab"
    if [ -f /root/up/.swap-encrypt ]; then
        printf 'up-swap PARTUUID=%s /dev/urandom swap,cipher=aes-xts-plain64,size=256\n' \
            "$(cat /root/up/.swap-encrypt)" >> "$crypttab"
    fi
    chmod 644 "$crypttab"
    mkinitcpio -P
}

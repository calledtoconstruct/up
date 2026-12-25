#!/bin/bash
# Printer discovery, fingerprint PAM, and Timeshift rsync config.
# Sourced by setup.sh, migrations, and the snapshot/fingerprint helpers.

setup_nss_mdns() {
    local file="${UP_NSSWITCH:-/etc/nsswitch.conf}"
    [ -f "$file" ] || return 0
    if grep -Eq '^hosts:.*mdns' "$file"; then
        return 0
    fi
    if grep -q '^hosts:.*mymachines' "$file"; then
        sed -i 's/^hosts:\(.*\)mymachines/hosts:\1mymachines mdns_minimal [NOTFOUND=return]/' "$file"
    elif grep -q '^hosts:' "$file"; then
        sed -i 's/^hosts:/hosts: mdns_minimal [NOTFOUND=return]/' "$file"
    else
        printf '%s\n' 'hosts: mdns_minimal [NOTFOUND=return] files dns' >>"$file"
    fi
}

setup_fingerprint_pam() {
    local dir="${UP_PAM_DIR:-/etc/pam.d}"
    local file line
    for file in system-local-login lightdm sudo i3lock; do
        [ -f "$dir/$file" ] || continue
        if grep -q 'pam_fprintd.so' "$dir/$file"; then
            continue
        fi
        if [ "$file" = sudo ]; then
            line='auth      sufficient pam_fprintd.so max-tries=1 timeout=10'
        else
            line='auth      sufficient pam_fprintd.so'
        fi
        if grep -q '^#%PAM-1.0' "$dir/$file"; then
            sed -i "/^#%PAM-1.0/a $line" "$dir/$file"
        else
            printf '%s\n' "$line" | cat - "$dir/$file" >"$dir/$file.up-fp"
            mv "$dir/$file.up-fp" "$dir/$file"
        fi
    done
}

setup_timeshift_config() {
    local conf="${UP_TIMESHIFT_CONF:-/etc/timeshift/timeshift.json}"
    local uuid
    [ -f "$conf" ] && return 0
    uuid=$(findmnt -n -o UUID / 2>/dev/null || true)
    if [ -z "$uuid" ]; then
        echo "Could not read the root filesystem UUID for Timeshift." >&2
        return 1
    fi
    mkdir -p "$(dirname "$conf")"
    cat >"$conf" <<EOF
{
    "backup_device_uuid" : "$uuid",
    "do_first_run" : "false",
    "btrfs_mode" : "false",
    "include_btrfs_home_for_backup" : "false",
    "include_btrfs_home_for_restore" : "false",
    "schedule_monthly" : "false",
    "schedule_weekly" : "false",
    "schedule_daily" : "false",
    "schedule_hourly" : "false",
    "schedule_boot" : "false",
    "count_monthly" : "2",
    "count_weekly" : "3",
    "count_daily" : "5",
    "count_hourly" : "6",
    "count_boot" : "5",
    "snapshot_size" : "0",
    "snapshot_count" : "0",
    "exclude" : [
        "/var/cache/**",
        "/var/tmp/**"
    ],
    "exclude-apps" : []
}
EOF
}

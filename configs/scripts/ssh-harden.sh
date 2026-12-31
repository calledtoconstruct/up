#!/bin/bash
# Bare metal refuses SSH passwords. A cloud-init image leaves password SSH to
# cloud-init, because My Own Data Center sets ssh_pwauth and usually has no key.
# 40-up-ssh.conf is read before cloud-init's 50 drop-in, and OpenSSH keeps the
# first value it sees, so that file must not set PasswordAuthentication on a
# cloud image.
set -euo pipefail

root="${UP_SSH_SYSROOT:-}"
dropin="$root/etc/ssh/sshd_config.d"
install -d -m 755 "$dropin"

cloud=0
if [ -d "$root/etc/cloud" ] || [ -x "$root/usr/bin/cloud-init" ]; then
    cloud=1
fi

if [ "$cloud" = 1 ]; then
    cat > "$dropin/40-up-ssh.conf" <<'EOF'
PermitRootLogin no
PubkeyAuthentication yes
EOF
    # A previous harden may have forced cloud-init's file to no. Put back what
    # the seed asked for, so the catalog password can still sign in.
    seed="$root/var/lib/cloud/instance/user-data.txt"
    conf="$dropin/50-cloud-init.conf"
    if [ -f "$seed" ] && [ -f "$conf" ] && grep -q '^ssh_pwauth:[[:space:]]*true' "$seed"; then
        sed -i 's/^PasswordAuthentication no/PasswordAuthentication yes/' "$conf"
    fi
else
    cat > "$dropin/40-up-ssh.conf" <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
PubkeyAuthentication yes
EOF
fi
chmod 644 "$dropin/40-up-ssh.conf"

if [ -z "$root" ] && systemctl is-active --quiet sshd 2>/dev/null; then
    systemctl reload sshd 2>/dev/null || systemctl restart sshd 2>/dev/null || true
fi

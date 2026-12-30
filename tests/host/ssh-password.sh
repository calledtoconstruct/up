#!/bin/bash
# Bare metal refuses SSH passwords. A cloud-init image leaves that choice to
# the seed. The firewall opens port 22 only when sshd is enabled.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

seal="$ROOT/tests/vm/seal-modc.sh"
harden="$ROOT/configs/scripts/ssh-harden.sh"
fw="$ROOT/configs/scripts/setup-firewall.sh"
mig="$ROOT/migrations/009-ssh-and-firewall.sh"

if [ -f "$harden" ] && grep -q 'PasswordAuthentication no' "$harden" \
	&& grep -q 'PermitRootLogin no' "$harden" \
	&& grep -q 'cloud-init' "$harden"; then
	ok "SSH hardening refuses passwords on bare metal and leaves cloud-init in charge"
else
	bad "SSH hardening does not separate bare metal from cloud-init"
fi

if grep -q 'ssh-harden.sh' "$seal" && grep -q '40-up-ssh.conf' "$seal"; then
	ok "the cloud seal installs SSH hardening before cloud-init"
else
	bad "the cloud seal does not install SSH hardening"
fi

if grep -q 'systemctl is-enabled sshd' "$fw" && ! grep -q 'ufw allow OpenSSH' "$fw"; then
	ok "the firewall opens SSH only when sshd is enabled"
else
	bad "the firewall still opens SSH on every install"
fi
if grep -q 'systemctl enable sshd.service' "$ROOT/setup.sh" \
	&& grep -q 'setup-firewall.sh' "$ROOT/install-unattended.sh"; then
	ok "SSH is enabled before the firewall decides on port 22"
else
	bad "the firewall runs before sshd is enabled"
fi

openssh_line=$(grep -n 'pacman -S --noconfirm --needed openssh' "$ROOT/setup.sh" | head -n1 | cut -d: -f1)
keygen_line=$(grep -n 'ssh_keygen_cmd=(ssh-keygen' "$ROOT/setup.sh" | head -n1 | cut -d: -f1)
if [ -n "$openssh_line" ] && [ -n "$keygen_line" ] && [ "$openssh_line" -lt "$keygen_line" ]; then
	ok "openssh is installed before the login key is generated"
else
	bad "ssh-keygen runs before openssh is installed"
fi

if [ -f "$mig" ] && grep -q 'ssh-harden.sh' "$mig" && grep -q 'setup-firewall.sh' "$mig"; then
	ok "existing installs get the SSH and firewall change"
else
	bad "existing installs do not get the SSH and firewall change"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bare"
UP_SSH_SYSROOT="$work/bare" bash "$harden"
if grep -q 'PasswordAuthentication no' "$work/bare/etc/ssh/sshd_config.d/40-up-ssh.conf" \
	&& grep -q 'KbdInteractiveAuthentication no' "$work/bare/etc/ssh/sshd_config.d/40-up-ssh.conf"; then
	ok "a bare-metal harden refuses password SSH"
else
	bad "a bare-metal harden still allows password SSH"
fi

mkdir -p "$work/cloud/etc/cloud" "$work/cloud/etc/ssh/sshd_config.d" "$work/cloud/var/lib/cloud/instance"
printf 'ssh_pwauth: true\n' > "$work/cloud/var/lib/cloud/instance/user-data.txt"
printf 'PasswordAuthentication no\n' > "$work/cloud/etc/ssh/sshd_config.d/50-cloud-init.conf"
UP_SSH_SYSROOT="$work/cloud" bash "$harden"
if ! grep -q 'PasswordAuthentication' "$work/cloud/etc/ssh/sshd_config.d/40-up-ssh.conf" \
	&& grep -q 'PasswordAuthentication yes' "$work/cloud/etc/ssh/sshd_config.d/50-cloud-init.conf" \
	&& grep -q 'PermitRootLogin no' "$work/cloud/etc/ssh/sshd_config.d/40-up-ssh.conf"; then
	ok "a cloud harden lets the seed keep password SSH"
else
	bad "a cloud harden overrides the seed password setting"
fi

if [ "$fail" -eq 0 ]; then
	echo "ssh-password: PASS"
else
	echo "ssh-password: FAIL"
	exit 1
fi

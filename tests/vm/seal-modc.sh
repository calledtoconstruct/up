#!/bin/bash
# Turn the VM-test install into a cloud-init disk for My Own Data Center.
# This runs over SSH inside the installed guest. Never run it on the host:
# it removes the build account and the guest's SSH host keys.
set -euo pipefail

BUILD_USER="${1:-tester}"
if [[ ! "$BUILD_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
	echo "seal-modc: bad build user" >&2
	exit 1
fi
if [ -d /run/archiso ]; then
	echo "seal-modc refuses to run on the live ISO" >&2
	exit 1
fi
if [ ! -f /var/lib/up/vm-test ]; then
	echo "seal-modc only runs in the VM-test guest" >&2
	exit 1
fi
if [ ! -d "/home/$BUILD_USER/.config/i3" ]; then
	echo "seal-modc: $BUILD_USER has no Up desktop to copy" >&2
	exit 1
fi

echo "SEAL_MODC_BEGIN"

# A hard power-off can leave pacman's lock behind. Remove it when that process is gone.
if [ -f /var/lib/pacman/db.lck ]; then
	lockpid=$(cat /var/lib/pacman/db.lck 2>/dev/null || true)
	if [ -z "$lockpid" ] || [ ! -d "/proc/${lockpid}" ]; then
		sudo rm -f /var/lib/pacman/db.lck
	fi
fi

sudo pacman -Sy --needed --noconfirm cloud-init cloud-guest-utils qemu-guest-agent openssh
# cloud-init 26 replaced cloud-init.service with these units. The generator
# starts cloud-init.target when it finds the NoCloud seed.
for unit in cloud-init-local.service cloud-init-main.service cloud-init-network.service cloud-config.service cloud-final.service qemu-guest-agent.service sshd.service lightdm.service; do
	if ! systemctl cat "$unit" >/dev/null 2>&1; then
		echo "seal-modc: missing unit $unit" >&2
		exit 1
	fi
	sudo systemctl enable "$unit"
done

# Every account cloud-init creates should get the same desktop.
sudo mkdir -p /etc/skel
sudo tar -C "/home/$BUILD_USER" \
	--exclude .ssh \
	--exclude .cache \
	--exclude .bash_history \
	--exclude .gnupg \
	-cf - . | sudo tar -C /etc/skel -xf -
sudo chmod 755 /etc/skel

sudo install -d -m 0755 /usr/local/lib/up /etc/cloud/cloud.cfg.d /etc/systemd/system/lightdm.service.d
sudo tee /usr/local/lib/up/modc-account.sh >/dev/null <<'EOF'
#!/bin/bash
# First boot: the catalog user is created from /etc/skel, then needs Up's groups.
set -euo pipefail
awk -F: '$3>=1000 && $3<65534 {print $1}' /etc/passwd | while read -r user; do
	home=$(getent passwd "$user" | cut -d: -f6)
	if [ -n "$home" ] && [ -d "$home" ] && [ ! -f "$home/.config/i3/config" ] && [ -f /etc/skel/.config/i3/config ]; then
		cp -a /etc/skel/. "$home/"
		chown -R "$user:$user" "$home"
	fi
	usermod -aG up,audio,video,storage "$user" || true
done
EOF
sudo chmod 755 /usr/local/lib/up/modc-account.sh
sudo tee /etc/cloud/cloud.cfg.d/90-modc.cfg >/dev/null <<'EOF'
datasource_list: [ NoCloud, None ]
EOF
sudo tee /etc/cloud/cloud.cfg.d/91-up-account.cfg >/dev/null <<'EOF'
runcmd:
  - /usr/local/lib/up/modc-account.sh
EOF
sudo tee /etc/systemd/system/lightdm.service.d/wait-cloud-init.conf >/dev/null <<'EOF'
[Unit]
After=cloud-final.service
Wants=cloud-final.service
EOF

# The build account is logged in for this SSH session, so delete it on the next boot.
sudo tee /etc/systemd/system/up-remove-builder.service >/dev/null <<EOF
[Unit]
Description=Remove the Up image build account
DefaultDependencies=no
Before=cloud-init-local.service
After=systemd-remount-fs.service

[Service]
Type=oneshot
ExecStart=/usr/bin/userdel -r ${BUILD_USER}
ExecStart=/bin/rm -f /etc/sudoers.d/zz-up-vm-test /var/lib/up/vm-test /etc/systemd/system/up-remove-builder.service /etc/systemd/system/sysinit.target.wants/up-remove-builder.service

[Install]
WantedBy=sysinit.target
EOF
sudo systemctl enable up-remove-builder.service

sudo passwd -l "$BUILD_USER"
sudo rm -f /etc/lightdm/lightdm.conf.d/60-up-vm-autologin.conf
sudo rm -f /etc/ssh/sshd_config.d/50-up-vm-test.conf
sudo rm -rf /root/.ssh

sudo cloud-init clean --logs --seed || true
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*
sudo pacman -Scc --noconfirm
sudo journalctl --vacuum-size=1M || true
# The SSH session is already open. Drop the build login before the disk is published.
sudo rm -f /etc/sudoers.d/zz-up-vm-test "/home/$BUILD_USER/.ssh/authorized_keys"
sync
echo "SEAL_MODC_OK"

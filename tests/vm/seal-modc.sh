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

# A killed pacman leaves the local database in place and the files at size 0.
# --needed then skips them, and the published disk cannot boot cloud-init.
CLOUD_PKGS=(cloud-init cloud-guest-utils qemu-guest-agent openssh accountsservice)
sudo pacman -Sy --needed --noconfirm "${CLOUD_PKGS[@]}" </dev/null
sync
payload_ok() {
	local desc
	[ -s /usr/bin/cloud-init ] && [ -s /usr/bin/qemu-ga ] && [ -s /usr/bin/nc ] || return 1
	desc=$(echo /var/lib/pacman/local/cloud-init-*/desc)
	[ -s "$desc" ] || return 1
	python3 -c 'import cloudinit.cmd.main, os; raise SystemExit(0 if os.path.getsize(cloudinit.cmd.main.__file__) > 0 else 1)'
}
if ! payload_ok; then
	echo "seal-modc: cloud-init payload is empty, reinstalling"
	sudo pacman -S --noconfirm --overwrite '*' "${CLOUD_PKGS[@]}" libyaml </dev/null
	sync
fi
payload_ok || {
	echo "seal-modc: cloud-init payload is still empty" >&2
	exit 1
}
# Vendor GPU and Wi-Fi blobs are unused on a virtio disk. Laptop installs
# still get linux-firmware from the bootstrap list.
if pacman -Qq linux-firmware >/dev/null 2>&1; then
	sudo pacman -Rns --noconfirm linux-firmware </dev/null
fi
for fw in linux-firmware linux-firmware-nvidia linux-firmware-intel; do
	if pacman -Qq "$fw" >/dev/null 2>&1; then
		echo "seal-modc: $fw is still installed" >&2
		exit 1
	fi
done
# Arch's cloud-init 26 units talk to one process over sockets and order
# cloud-final after multi-user.target. That cycle drops NetworkManager, so the
# guest never gets an address. Always install one-shot stages instead.
write_unit() {
	local unit="$1"
	local force="${2:-}"
	local dest="/usr/lib/systemd/system/$unit"
	if [ -z "$force" ] && [ -s "$dest" ] && [ ! -L "$dest" ]; then
		return 0
	fi
	echo "seal-modc: writing $unit"
	sudo rm -f "$dest"
	sudo tee "$dest" >/dev/null
}
write_unit cloud-init-local.service force <<'EOF'
[Unit]
Description=Cloud-init local stage
DefaultDependencies=no
After=systemd-remount-fs.service
Before=sysinit.target NetworkManager.service
ConditionPathExists=!/etc/cloud/cloud-init.disabled

[Service]
Type=oneshot
ExecStart=/usr/bin/cloud-init init --local
RemainAfterExit=yes
TimeoutStartSec=infinity

[Install]
WantedBy=cloud-init.target
EOF
write_unit cloud-init-main.service force <<'EOF'
[Unit]
Description=Cloud-init network stage
After=network-online.target cloud-init-local.service
Wants=network-online.target
ConditionPathExists=!/etc/cloud/cloud-init.disabled

[Service]
Type=oneshot
ExecStart=/usr/bin/cloud-init init
RemainAfterExit=yes
TimeoutStartSec=infinity

[Install]
WantedBy=cloud-init.target
EOF
write_unit cloud-config.service force <<'EOF'
[Unit]
Description=Cloud-init config stage
After=cloud-init-main.service
ConditionPathExists=!/etc/cloud/cloud-init.disabled

[Service]
Type=oneshot
ExecStart=/usr/bin/cloud-init modules --mode=config
RemainAfterExit=yes
TimeoutStartSec=infinity

[Install]
WantedBy=cloud-init.target
EOF
write_unit cloud-final.service force <<'EOF'
[Unit]
Description=Cloud-init final stage
After=cloud-config.service
ConditionPathExists=!/etc/cloud/cloud-init.disabled

[Service]
Type=oneshot
ExecStart=/usr/bin/cloud-init modules --mode=final
RemainAfterExit=yes
TimeoutStartSec=infinity

[Install]
WantedBy=cloud-init.target
EOF
write_unit sshd.service <<'EOF'
[Unit]
Description=OpenSSH Daemon
After=network.target

[Service]
ExecStart=/usr/bin/sshd -D
ExecReload=/bin/kill -HUP $MAINPID
KillMode=process
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
write_unit lightdm.service <<'EOF'
[Unit]
Description=Light Display Manager
After=systemd-user-sessions.service

[Service]
ExecStart=/usr/bin/lightdm
Restart=always
BusName=org.freedesktop.DisplayManager

[Install]
WantedBy=graphical.target
EOF
# The vendor unit binds to the virtio port and ships no [Install] section,
# so systemctl enable fails and the connector's first-boot enable fails with it.
write_unit qemu-guest-agent.service force <<'EOF'
[Unit]
Description=QEMU Guest Agent
BindTo=dev-virtio\x2dports-org.qemu.guest_agent.0.device
After=dev-virtio\x2dports-org.qemu.guest_agent.0.device

[Service]
ExecStart=-/usr/bin/qemu-ga
Restart=always
RestartSec=0

[Install]
WantedBy=multi-user.target
EOF
write_unit cloud-init.target force <<'EOF'
[Unit]
Description=Cloud-init
Wants=cloud-init-local.service cloud-init-main.service cloud-config.service cloud-final.service
After=cloud-final.service

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
# The vendor network stage is the socket shim. Do not run it beside the one-shot stages.
sudo systemctl disable cloud-init-network.service 2>/dev/null || true
sudo rm -f /etc/systemd/system/cloud-init.target.wants/cloud-init-network.service
for unit in cloud-init-local.service cloud-init-main.service cloud-config.service cloud-final.service cloud-init.target qemu-guest-agent.service sshd.service lightdm.service; do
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
# A MODC seed brings its own runcmd, which replaces the one above. This unit
# still runs after the account exists and before the login screen.
sudo tee /etc/systemd/system/up-modc-account.service >/dev/null <<'EOF'
[Unit]
Description=Apply Up groups to catalog accounts
After=cloud-final.service
Before=lightdm.service
ConditionPathExists=/usr/local/lib/up/modc-account.sh

[Service]
Type=oneshot
ExecStart=/usr/local/lib/up/modc-account.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl enable up-modc-account.service
sudo tee /etc/systemd/system/lightdm.service.d/wait-cloud-init.conf >/dev/null <<'EOF'
[Unit]
After=cloud-final.service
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
# 40-up-ssh.conf must not set PasswordAuthentication on this image.
# Cloud-init writes 50-cloud-init.conf from the seed, and OpenSSH keeps the first value.
sudo bash /usr/local/share/up/configs/scripts/ssh-harden.sh
sudo bash /usr/local/share/up/configs/scripts/setup-firewall.sh

# A new VM has empty firmware settings, so it only boots EFI/BOOT/BOOTX64.EFI.
# The kernel is on that EFI partition, mounted at /boot, not on the root volume.
if [ -f /boot/EFI/GRUB/grubx64.efi ]; then
	sudo mkdir -p /boot/EFI/BOOT
	sudo cp -f /boot/EFI/GRUB/grubx64.efi /boot/EFI/BOOT/BOOTX64.EFI
fi
boot_uuid=$(findmnt -no UUID /boot 2>/dev/null || true)
if [ -n "$boot_uuid" ] && [ -f /boot/grub/grub.cfg ] && ! grep -q "fs-uuid --set=root ${boot_uuid}" /boot/grub/grub.cfg; then
	sudo sed -i "s|^\\([[:space:]]*linux[[:space:]]\\)|search --no-floppy --fs-uuid --set=root ${boot_uuid}\\n\\1|" /boot/grub/grub.cfg
fi
if [ ! -s /boot/EFI/BOOT/BOOTX64.EFI ]; then
	echo "seal-modc: no EFI fallback boot file" >&2
	exit 1
fi
if [ -z "$boot_uuid" ] || ! grep -q "fs-uuid --set=root ${boot_uuid}" /boot/grub/grub.cfg; then
	echo "seal-modc: grub will not load the kernel from the EFI partition" >&2
	exit 1
fi
payload_ok || {
	echo "seal-modc: cloud-init payload is empty after seal" >&2
	exit 1
}

sudo cloud-init clean --logs --seed || true
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*
# pacman -Scc reads the confirmation from stdin, which is this script when it
# is run under bash -s. Remove the package cache directly.
sudo rm -rf /var/cache/pacman/pkg/* /var/lib/pacman/sync/*
sudo pacman -Scc --noconfirm </dev/null || true
sudo journalctl --vacuum-size=1M || true
# Deleted package files stay allocated until the guest discards them. The seal
# boot opens the disk with discard=unmap so this keeps the published image
# under GitHub's 2 GiB release limit. sync first: fstrim only sees frees that
# have reached the block bitmap, and the package-cache delete is still in the
# journal until then. Do this before dropping sudoers. A failed trim must fail
# the seal.
sync
sudo fstrim -av
sync
sudo fstrim -av
# The SSH session is already open. Drop the build login before the disk is published.
sudo rm -f /etc/sudoers.d/zz-up-vm-test "/home/$BUILD_USER/.ssh/authorized_keys"
# The marker stays until seal is done, because seal refuses to start without it.
# The next boot also removes it, but a published disk must not keep it.
sudo rm -f /var/lib/up/vm-test
for leftover in \
	/etc/ssh/sshd_config.d/50-up-vm-test.conf \
	/etc/lightdm/lightdm.conf.d/60-up-vm-autologin.conf \
	/etc/sudoers.d/zz-up-vm-test \
	/var/lib/up/vm-test; do
	if [ -e "$leftover" ]; then
		echo "seal-modc: vm-test hook still present: $leftover" >&2
		exit 1
	fi
done
echo "SEAL_MODC_OK"

#!/bin/bash
# Opens the guided installer when this ISO boots.
# The Arch live system runs it on tty1 from script= on the kernel command line.
set -euo pipefail

if [ "$(tty)" != /dev/tty1 ]; then
	exit 0
fi

echo "Up Linux"
echo "Waiting for the network..."
# Ethernet DHCP is already requested.
for _ in $(seq 1 30); do
	if ip route show default 2>/dev/null | grep -q .; then
		break
	fi
	sleep 1
done
if ! ip route show default 2>/dev/null | grep -q .; then
	echo "No network yet. Plug in a cable, or connect WiFi with:"
	echo "  iwctl station wlan0 connect YOUR_NETWORK"
	echo "The installer downloads packages after the network is up."
	while ! ip route show default 2>/dev/null | grep -q .; do
		sleep 2
	done
fi

# The keyring must not block the guide. NTP never marks this live clock
# synchronized, and a second gpg-agent deadlocks pacman-key. Clear that,
# start the keyring once, and let bootstrap.sh wait for it after the
# input pane is on screen. Every stop is capped so a stuck agent cannot
# keep the installer closed.
echo "Preparing the package keyring..."
(
	set +e
	timeout 5 systemctl kill --signal=SIGKILL systemd-time-wait-sync.service
	timeout 8 systemctl stop pacman-init.service
	timeout 3 systemctl kill --signal=SIGKILL pacman-init.service
	for unit in \
		gpg-agent@etc-pacman.d-gnupg.socket \
		gpg-agent-browser@etc-pacman.d-gnupg.socket \
		gpg-agent-extra@etc-pacman.d-gnupg.socket \
		gpg-agent-ssh@etc-pacman.d-gnupg.socket \
		dirmngr@etc-pacman.d-gnupg.socket \
		keyboxd@etc-pacman.d-gnupg.socket \
		gpg-agent@etc-pacman.d-gnupg.service \
		dirmngr@etc-pacman.d-gnupg.service \
		keyboxd@etc-pacman.d-gnupg.service
	do
		systemctl mask "$unit"
		timeout 3 systemctl stop "$unit"
	done
	gpgconf --homedir /etc/pacman.d/gnupg --kill all
	mkdir -p /etc/systemd/system/pacman-init.service.d
	cat > /etc/systemd/system/pacman-init.service.d/no-ntp-wait.conf <<'EOF'
[Unit]
After=
After=etc-pacman.d-gnupg.mount
EOF
	systemctl daemon-reload
	systemctl reset-failed pacman-init.service
	# One agent, started by pacman-key itself. Do not wait here.
	systemctl start --no-block pacman-init.service
	true
) >/var/log/up-keyring.log 2>&1 || true

SRC=/run/archiso/bootmnt/up
if [ ! -x "$SRC/install.sh" ]; then
	echo "The Up installer is not on this ISO." >&2
	exit 1
fi
mkdir -p /root/up
if ! mountpoint -q /root/up; then
	mount --bind "$SRC" /root/up
fi
export UP_ROOT=/root/up
cd /root/up
exec ./install.sh

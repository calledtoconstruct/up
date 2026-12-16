#!/bin/bash
# Opens the guided installer when this ISO boots.
# The Arch live system runs it on tty1 from script= on the kernel command line.
set -euo pipefail

if [ "$(tty)" != /dev/tty1 ]; then
	exit 0
fi

echo "Up Linux"
echo "Waiting for the network..."
# pacman-init builds the live keyring. Ethernet DHCP is already requested.
systemctl start --wait pacman-init.service
for _ in $(seq 1 30); do
	if ip route show default 2>/dev/null | grep -q .; then
		break
	fi
	sleep 1
done
if ! ip route show default 2>/dev/null | grep -q .; then
	echo "No network yet. Plug in a cable. The installer downloads Up."
	while ! ip route show default 2>/dev/null | grep -q .; do
		sleep 2
	done
fi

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

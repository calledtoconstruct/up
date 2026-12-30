#!/bin/bash
# Install Up from the downloadable ISO. Run it as root on that live system.
# It partitions the disk you name. It refuses to run anywhere else.
set -euo pipefail

usage() {
	cat <<'EOF'
Usage: install-iso.sh /dev/DISK [--user NAME] [--hostname NAME] [--password PASS] [--timezone ZONE] [--ssh] [--encrypt] [--no-encrypt] [--yes]

Boots from the Up Linux ISO, then erases DISK and installs Up.
Without --yes it asks you to type the disk path again.
EOF
}

if [ ! -d /run/archiso ]; then
	echo "install-iso.sh only runs from the Up Linux ISO." >&2
	exit 1
fi

DISK=""
USER_NAME="up"
HOST_NAME="up"
PASS=""
TIMEZONE="UTC"
SSH_SETUP="no"
ENCRYPT=""
YES=0
while [ $# -gt 0 ]; do
	case "$1" in
		--user) USER_NAME="${2:-}"; shift 2 ;;
		--hostname) HOST_NAME="${2:-}"; shift 2 ;;
		--password) PASS="${2:-}"; shift 2 ;;
		--timezone) TIMEZONE="${2:-}"; shift 2 ;;
		--ssh) SSH_SETUP="yes"; shift ;;
		--encrypt) ENCRYPT="yes"; shift ;;
		--no-encrypt) ENCRYPT="no"; shift ;;
		--yes) YES=1; shift ;;
		-h|--help) usage; exit 0 ;;
		/dev/*) DISK="$1"; shift ;;
		*) echo "Unknown option: $1" >&2; usage; exit 1 ;;
	esac
done

if [ -z "$DISK" ] || [ ! -b "$DISK" ]; then
	echo "Name the disk to erase, for example: install-iso.sh /dev/nvme0n1" >&2
	lsblk -d -o NAME,SIZE,MODEL || true
	exit 1
fi
case "$DISK" in
	/dev/[A-Za-z0-9/_-]*) ;;
	*) echo "Refusing disk path: $DISK" >&2; exit 1 ;;
esac
case "$USER_NAME" in
	[a-z_][a-z0-9_-]*) ;;
	*) echo "User name must be a lowercase account name." >&2; exit 1 ;;
esac
case "$HOST_NAME" in
	[A-Za-z0-9][A-Za-z0-9-]*) ;;
	*) echo "Hostname must be letters, digits, and dashes." >&2; exit 1 ;;
esac
if [ "${#USER_NAME}" -gt 32 ] || [ "${#HOST_NAME}" -gt 63 ]; then
	echo "That name is too long." >&2
	exit 1
fi

echo "This erases $DISK and installs Up Linux."
lsblk -d -o NAME,SIZE,MODEL "$DISK" || true
if [ "$YES" != 1 ]; then
	printf 'Type %s to continue: ' "$DISK"
	read -r confirm
	if [ "$confirm" != "$DISK" ]; then
		echo "Not installing." >&2
		exit 1
	fi
fi
if [ -z "$PASS" ]; then
	printf 'Password for %s: ' "$USER_NAME"
	read -rs PASS
	echo
fi
if [ -z "$PASS" ] || printf '%s' "$PASS" | grep -q '[[:space:]]'; then
	echo "The password must not be empty or contain spaces." >&2
	exit 1
fi
if [ "${#PASS}" -lt 8 ]; then
	echo "The password must be at least 8 characters." >&2
	exit 1
fi
if [ -z "$ENCRYPT" ] && [ "$YES" != 1 ]; then
	printf 'Encrypt the disk? (yes/no): '
	read -r encrypt_answer
	case "$encrypt_answer" in
		[Yy]|[Yy][Ee][Ss]) ENCRYPT="yes" ;;
		*) ENCRYPT="no" ;;
	esac
fi
DISK_PASSPHRASE=""
if [ "$ENCRYPT" = "yes" ]; then
	printf 'Disk passphrase: '
	read -rs DISK_PASSPHRASE
	echo
	if [ "${#DISK_PASSPHRASE}" -lt 8 ]; then
		echo "The disk passphrase must be at least 8 characters." >&2
		exit 1
	fi
fi
if [ "$YES" != 1 ] && [ "$TIMEZONE" = "UTC" ]; then
	printf 'Timezone [UTC]: '
	read -r tz_answer
	if [ -n "$tz_answer" ]; then
		TIMEZONE="$tz_answer"
	fi
fi
if [ ! -f "/usr/share/zoneinfo/$TIMEZONE" ]; then
	echo "Unknown timezone: $TIMEZONE" >&2
	exit 1
fi

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ANSWERS="$(mktemp)"
trap 'rm -f "$ANSWERS"' EXIT
cat >"$ANSWERS" <<EOF
disk=$DISK
boot_mode=uefi
partition_table_type=gpt
partition_choice=1
hostname=$HOST_NAME
timezone=$TIMEZONE
username=$USER_NAME
fullname=$USER_NAME
password=$PASS
disk_passphrase=$DISK_PASSPHRASE
nvidia_drivers=no
ssh_setup=$SSH_SETUP
keymap=us
locale=en_US.UTF-8
ssh_key_type=ed25519
EOF
export UP_ROOT="$ROOT"
"$ROOT/install-unattended.sh" --answers "$ANSWERS" --disk "$DISK"

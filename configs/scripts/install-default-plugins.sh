#!/bin/bash
# Install the plugins marked default in the Up plugin repository.
set -euo pipefail

user="${1:-}"
if [ -z "$user" ] || [ ! -d "/home/$user" ]; then
	echo "usage: install-default-plugins.sh USER" >&2
	exit 1
fi

home="/home/$user"
dest="/usr/local/share/up-plugins"
url="https://github.com/calledtoconstruct/up-plugins.git"

if ! command -v git >/dev/null 2>&1; then
	echo "git is required to install default plugins" >&2
	exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
	pacman -S --noconfirm --needed python
fi

if [ -d "$dest/.git" ]; then
	git -C "$dest" pull --ff-only
else
	rm -rf "$dest"
	git clone --depth 1 "$url" "$dest"
fi

UP_PLUGINS_HOME="$home" \
UPQUICK_PLUGIN_ROOT="/usr/local/share/upquick/plugins" \
	"$dest/install.sh"
chown -R "$user:$user" "$home"

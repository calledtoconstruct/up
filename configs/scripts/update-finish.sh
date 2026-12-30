#!/bin/bash
# After up-update: restart the bar when it is stale, or say that nothing
# needs a restart. Sourced by up-update and by the host test.

update_finish_bin() {
	if [ -n "${UP_FINISH_BIN:-}" ]; then
		printf '%s\n' "$UP_FINISH_BIN"
		return 0
	fi
	command -v upquick 2>/dev/null || true
}

update_finish_pids() {
	if [ -n "${UP_FINISH_PIDS:-}" ]; then
		printf '%s\n' $UP_FINISH_PIDS
		return 0
	fi
	pgrep -x upquick 2>/dev/null || true
}

update_finish_bar_stale() {
	local bin pid exe bin_inode exe_inode
	bin=$(update_finish_bin)
	[ -n "$bin" ] && [ -e "$bin" ] || return 1
	bin_inode=$(stat -L -c '%i' "$bin" 2>/dev/null || true)
	[ -n "$bin_inode" ] || return 1
	for pid in $(update_finish_pids); do
		[ -d "/proc/$pid" ] || continue
		exe=$(readlink "/proc/$pid/exe" 2>/dev/null || true)
		case "$exe" in
			*"(deleted)") return 0 ;;
		esac
		exe_inode=$(stat -L -c '%i' "/proc/$pid/exe" 2>/dev/null || true)
		if [ -n "$exe_inode" ] && [ "$exe_inode" != "$bin_inode" ]; then
			return 0
		fi
	done
	return 1
}

update_finish_reboot_needed() {
	if [ -n "${UP_FINISH_REBOOT:-}" ]; then
		[ "$UP_FINISH_REBOOT" = 1 ]
		return
	fi
	local running
	running=$(uname -r 2>/dev/null || true)
	[ -n "$running" ] || return 1
	[ -d "/usr/lib/modules/$running" ] && return 1
	return 0
}

update_finish_user() {
	if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
		printf '%s\n' "$SUDO_USER"
		return 0
	fi
	local d u
	for d in /home/*; do
		[ -d "$d" ] || continue
		u=$(basename "$d")
		[ "$u" = lost+found ] && continue
		if id "$u" >/dev/null 2>&1; then
			printf '%s\n' "$u"
			return 0
		fi
	done
	return 1
}

update_finish_restart_bar() {
	if [ -n "${UP_FINISH_LAUNCH:-}" ]; then
		"$UP_FINISH_LAUNCH"
		return
	fi
	local user home uid launch
	user=$(update_finish_user) || return 1
	home=$(getent passwd "$user" | cut -d: -f6)
	uid=$(id -u "$user")
	launch="$home/.config/polybar/launch.sh"
	[ -x "$launch" ] || launch="${UP_ROOT:-/usr/local/share/up}/configs/polybar/launch.sh"
	[ -x "$launch" ] || return 1
	if [ "$(id -u)" -eq 0 ]; then
		sudo -u "$user" -- env \
			HOME="$home" \
			USER="$user" \
			DISPLAY="${DISPLAY:-:0}" \
			XDG_RUNTIME_DIR="/run/user/$uid" \
			UP_POLYBAR_FORCE=1 \
			"$launch"
	else
		UP_POLYBAR_FORCE=1 "$launch"
	fi
}

update_finish_reboot() {
	if [ -n "${UP_FINISH_REBOOT_CMD:-}" ]; then
		"$UP_FINISH_REBOOT_CMD"
		return
	fi
	systemctl reboot
}

update_finish_restart_picom() {
	if [ -n "${UP_FINISH_PICOM:-}" ]; then
		"$UP_FINISH_PICOM"
		return
	fi
	local user home uid
	user=$(update_finish_user) || return 0
	home=$(getent passwd "$user" | cut -d: -f6)
	uid=$(id -u "$user")
	[ -n "$home" ] || return 0
	if [ "$(id -u)" -eq 0 ]; then
		sudo -u "$user" -- env HOME="$home" USER="$user" DISPLAY="${DISPLAY:-:0}" \
			XDG_RUNTIME_DIR="/run/user/$uid" \
			bash -c 'pgrep -u "$USER" -x picom >/dev/null || exit 0
			         pkill -u "$USER" -x picom || true
			         sleep 0.2
			         picom --daemon --config "$HOME/.config/picom/config"' || true
	else
		pgrep -u "$(id -u)" -x picom >/dev/null || return 0
		pkill -u "$(id -u)" -x picom || true
		sleep 0.2
		picom --daemon --config "$home/.config/picom/config" || true
	fi
}

update_finish_session_helpers() {
	local user home uid night watch
	user=$(update_finish_user) || return 0
	home=$(getent passwd "$user" | cut -d: -f6)
	uid=$(id -u "$user")
	[ -n "$home" ] || return 0
	# up-update rewrites picom rules, then restores night light. The running
	# compositor keeps the old rules until it is restarted.
	update_finish_restart_picom
	night="${UP_NIGHT_LIGHT:-/usr/local/bin/up-night-light}"
	watch="${UP_CLIPBOARD_WATCH:-/usr/local/bin/up-clipboard-watch}"
	if [ -x "$night" ]; then
		if [ "$(id -u)" -eq 0 ]; then
			sudo -u "$user" -- env HOME="$home" USER="$user" DISPLAY="${DISPLAY:-:0}" \
				XDG_RUNTIME_DIR="/run/user/$uid" "$night" --restore || true
		else
			"$night" --restore || true
		fi
	fi
	if [ -x "$watch" ] && ! pgrep -u "$user" -f "$watch" >/dev/null 2>&1; then
		if [ "$(id -u)" -eq 0 ]; then
			sudo -u "$user" -- env HOME="$home" USER="$user" DISPLAY="${DISPLAY:-:0}" \
				XDG_RUNTIME_DIR="/run/user/$uid" \
				setsid -f "$watch" >/dev/null 2>&1 || true
		else
			setsid -f "$watch" >/dev/null 2>&1 || true
		fi
	fi
}

update_finish() {
	local bar=0 reboot=0 choice recommended
	update_finish_session_helpers
	update_finish_bar_stale && bar=1
	update_finish_reboot_needed && reboot=1

	if [ "$bar" -eq 0 ] && [ "$reboot" -eq 0 ]; then
		echo "No restart is needed."
		return 0
	fi

	echo ""
	if [ "$reboot" -eq 1 ]; then
		echo "A reboot is needed to finish the upgrade."
		echo "  1) Reboot now  [recommended]"
		echo "  2) Restart the bar"
		echo "  3) Restart later"
		recommended=1
	else
		echo "The bar is still running the previous UpQuick."
		echo "  1) Restart the bar now  [recommended]"
		echo "  2) Restart later"
		recommended=1
	fi

	choice=""
	if [ "${AUTO_YES:-false}" = true ] || [ "${UP_FINISH_YES:-}" = 1 ]; then
		if [ "$reboot" -eq 1 ] && [ "${AUTO_REBOOT:-false}" != true ] && [ "${UP_FINISH_REBOOT_YES:-}" != 1 ]; then
			choice=3
			echo "A reboot is needed. Re-run with --reboot, or reboot when you are ready."
		else
			choice="$recommended"
		fi
	elif [ -t 0 ] || [ ! -t 0 ]; then
		read -r -p "Choice [$recommended]: " choice || true
	fi
	[ -n "$choice" ] || choice="$recommended"

	if [ "$reboot" -eq 1 ]; then
		case "$choice" in
			1) update_finish_reboot ;;
			2) update_finish_restart_bar ;;
			*) echo "Restart later. The bar and session stay as they are until you restart them." ;;
		esac
	else
		case "$choice" in
			1) update_finish_restart_bar ;;
			*) echo "Restart later. The bar stays as it is until you restart it." ;;
		esac
	fi
}

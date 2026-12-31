#!/bin/bash
# Prepare an existing install for up-update: restore a missing vendor
# git checkout, and remove unowned files that an incoming package owns.

up_restore_vendor_git() {
	local root="${UP_ROOT:-/usr/local/share/up}"
	local url="${UP_VENDOR_GIT_URL:-https://github.com/calledtoconstruct/up.git}"
	local tmp

	if [ -d "$root/.git" ]; then
		return 0
	fi

	tmp=$(mktemp -d)
	if ! GIT_TERMINAL_PROMPT=0 git clone --quiet "$url" "$tmp/up"; then
		echo "⚠ Could not restore the Up git checkout from $url"
		rm -rf "$tmp"
		return 1
	fi
	if ! mv "$tmp/up/.git" "$root/.git"; then
		echo "⚠ Could not restore the Up git checkout from $url"
		rm -rf "$tmp"
		return 1
	fi
	git -C "$root" config core.fileMode false 2>/dev/null || true
	rm -rf "$tmp"
	if [ ! -d "$root/.git" ]; then
		echo "⚠ Could not restore the Up git checkout from $url"
		return 1
	fi
	echo "→ Restored the vendor git checkout in $root"
}

_up_incoming_pkgfile() {
	local pkg="$1"
	local loc base cache

	loc=$(pacman -Sp --noconfirm "$pkg" 2>/dev/null | awk 'NF { line=$0 } END { print line }')
	[ -n "$loc" ] || return 1
	case "$loc" in
		file://*)
			printf '%s\n' "${loc#file://}"
			return 0
			;;
		/*)
			printf '%s\n' "$loc"
			return 0
			;;
	esac

	base=$(basename "$loc")
	cache="${UP_PACMAN_CACHE:-/var/cache/pacman/pkg}"
	if [ -f "$cache/$base" ]; then
		printf '%s\n' "$cache/$base"
		return 0
	fi
	pacman -Sw --noconfirm "$pkg" >/dev/null || return 1
	if [ -f "$cache/$base" ]; then
		printf '%s\n' "$cache/$base"
		return 0
	fi
	return 1
}

up_clear_unowned_package_files() {
	local pkg pkgfile path line
	local -a existing=()

	[ "$#" -gt 0 ] || return 0
	for pkg in "$@"; do
		[ -n "$pkg" ] || continue
		pkgfile=$(_up_incoming_pkgfile "$pkg") || continue
		[ -f "$pkgfile" ] || continue
		existing=()
		while IFS= read -r path; do
			[ -n "$path" ] || continue
			case "$path" in
				*/) continue ;;
			esac
			if [ -e "$path" ] || [ -L "$path" ]; then
				existing+=("$path")
			fi
		done < <(pacman -Qlp "$pkgfile" | awk '{ $1=""; sub(/^ /, ""); print }')
		[ "${#existing[@]}" -gt 0 ] || continue
		while IFS= read -r line; do
			case "$line" in
				"error: No package owns "*)
					path=${line#error: No package owns }
					rm -f "$path"
					echo "→ Removed unowned $path so $pkg can install it"
					;;
			esac
		done < <(pacman -Qo "${existing[@]}" 2>&1 || true)
	done
}

up_clear_pending_package_conflicts() {
	local -a pkgs=()
	local pkg seen=""

	pacman -Sy --noconfirm >/dev/null || true
	while IFS= read -r pkg; do
		[ -n "$pkg" ] || continue
		case " $seen " in
			*" $pkg "*) continue ;;
		esac
		pkgs+=("$pkg")
		seen="$seen $pkg"
	done < <(pacman -Quq 2>/dev/null || true)
	for pkg in "$@"; do
		[ -n "$pkg" ] || continue
		case " $seen " in
			*" $pkg "*) continue ;;
		esac
		if ! pacman -Q "$pkg" >/dev/null 2>&1; then
			pkgs+=("$pkg")
			seen="$seen $pkg"
		fi
	done
	up_clear_unowned_package_files "${pkgs[@]}"
}

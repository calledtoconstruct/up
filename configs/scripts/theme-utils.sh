#!/bin/bash
# Shared utility functions for theme scripts
# Source this file: source /path/to/theme-utils.sh

set -euo pipefail

# Guard against multiple sourcing
if [ -n "${THEME_UTILS_LOADED:-}" ]; then
    return 0
fi
THEME_UTILS_LOADED=1

# Config file location
CONFIG_FILE="$HOME/.config/up/config"

# Function to read config values
read_config() {
    local key="$1"
    grep "^[^#]*${key} =" "$CONFIG_FILE" 2>/dev/null | sed 's/.*= *//' | tr -d ' ' || echo ""
}

# Function to apply theme changes if needed
# Returns: true if theme was changed, false otherwise
apply_theme_if_changed() {
    local config_theme="$1"
    local state_file="$2"

    # Read current applied state
    local current_theme=""
    if [ -f "$state_file" ]; then
        current_theme=$(cat "$state_file")
    fi

    # Check if theme needs to be applied (files only — desktop agent reloads UI)
    if [ -n "$config_theme" ] && [ "$config_theme" != "$current_theme" ]; then
        echo "Theme change detected: $current_theme -> $config_theme"
        if UP_DESKTOP_INLINE=1 \
            "$UP_ROOT/configs/scripts/switch-theme.sh" --theme "$config_theme" --no-reload >/dev/null 2>&1; then
            echo "Applied theme files: $config_theme"
            return 0  # true
        else
            echo "Failed to apply theme: $config_theme"
            return 1  # false
        fi
    fi
    return 1  # false, no change needed
}

# Get the themes directory
get_themes_dir() {
    echo "$UP_ROOT/configs/themes"
}

# Get nested theme value from TOML
# Usage: get_theme_nested "theme_name" "section" "key"
get_theme_nested() {
    local theme="$1"
    local section="$2"
    local key="$3"
    local themes_dir="${THEMES_DIR:-$(get_themes_dir)}"
    
    # First try app-specific section
    local value=$(sed -n "/^\[$section\]/,/^\[/p" "$themes_dir/${theme}.toml" 2>/dev/null | grep "^${key} = " | sed 's/.*= *"\?\([^"]*\)"\?/\1/' | tr -d ' ')
    
    # If not found and section is not "colors", try standard [colors] section
    if [ -z "$value" ] && [ "$section" != "colors" ]; then
        value=$(sed -n "/^\[colors\]/,/^\[/p" "$themes_dir/${theme}.toml" 2>/dev/null | grep "^${key} = " | sed 's/.*= *"\?\([^"]*\)"\?/\1/' | tr -d ' ')
    fi
    
    echo "$value"
}

# Unique image paths for a theme's current mode (TOML directory, that mode's
# folder, Arch fallbacks). dark/ and light/ are separate modes, so a walk of
# the family folder stays one level deep.
# Usage: list_theme_backgrounds "theme_name"
list_theme_backgrounds() {
    local theme="$1"
    local themes_dir="${THEMES_DIR:-$(get_themes_dir)}"
    local up_root="${UP_ROOT:-/usr/local/share/up}"
    local bg_directory base variant dir
    local found

    found=$(
        {
            bg_directory=$(get_theme_nested "$theme" "background" "directory" 2>/dev/null || true)
            if [ -n "$bg_directory" ]; then
                if [[ "$bg_directory" == ../* ]]; then
                    bg_directory="$(dirname "$themes_dir/${theme}.toml")/$bg_directory"
                fi
                if [ -d "$bg_directory" ]; then
                    find "$bg_directory" -maxdepth 1 \( -name "*.jpg" -o -name "*.jpeg" -o -name "*.png" \) 2>/dev/null || true
                fi
            fi

            base="$theme"
            variant=""
            case "$theme" in
                *-light) base="${theme%-light}"; variant=light ;;
                *-dark)  base="${theme%-dark}";  variant=dark ;;
            esac
            for dir in \
                "$up_root/configs/backgrounds/$theme" \
                "$up_root/configs/backgrounds/$base" \
                ${variant:+"$up_root/configs/backgrounds/$base/$variant"}; do
                [ -d "$dir" ] || continue
                find "$dir" -maxdepth 1 \( -name "*.jpg" -o -name "*.jpeg" -o -name "*.png" \) 2>/dev/null || true
            done
        } | while IFS= read -r f; do
            [ -f "$f" ] || continue
            readlink -f "$f" 2>/dev/null || printf '%s\n' "$f"
        done | awk 'NF && !seen[$0]++'
    )

    if [ -z "$found" ] && [ -d /usr/share/backgrounds/archlinux ]; then
        found=$(find /usr/share/backgrounds/archlinux \( -name "*.jpg" -o -name "*.jpeg" -o -name "*.png" \) 2>/dev/null | sort)
    fi
    printf '%s\n' "$found"
}

# True if path is an existing image under this theme's background tree.
# Matches both the vendor copy and a live overlay (e.g. /tmp/upsrc/...).
wallpaper_is_for_theme() {
    local path="$1"
    local theme="$2"
    [ -n "$path" ] && [ -f "$path" ] || return 1
    local canon base
    canon=$(readlink -f "$path" 2>/dev/null || printf '%s' "$path")
    base="$theme"
    case "$theme" in
        *-light) base="${theme%-light}" ;;
        *-dark)  base="${theme%-dark}" ;;
    esac
    case "$canon" in
        */backgrounds/"$theme"/*|*/backgrounds/"$theme") return 0 ;;
        */backgrounds/"$base"/*|*/backgrounds/"$base") return 0 ;;
    esac
    return 1
}

# Apply a wallpaper path (feh + state file + LightDM when writable).
apply_desktop_image() {
    local path="$1"
    if [ ! -f "$path" ]; then
        echo "Error: background not found: $path" >&2
        return 1
    fi
    if command -v feh >/dev/null 2>&1; then
        feh --bg-fill --no-fehbg "$path"
    fi
    mkdir -p "$(dirname "$HOME/.config/up-background")"
    printf '%s\n' "$path" > "$HOME/.config/up-background"
    set_lightdm_background "$path" || true
    # Pre-render login curtain frames (blur/dim) for the next session
    if [ -x "${UP_ROOT}/configs/scripts/session-curtain.sh" ]; then
        "${UP_ROOT}/configs/scripts/session-curtain.sh" prepare "$path" || true
    fi
}

# Find a background image for a theme
# Usage: find_background "theme_name"
# Returns: path to background image or empty string
find_background() {
    local theme="$1"
    local bg_path=""
    local themes_dir="${THEMES_DIR:-$(get_themes_dir)}"

    # Get background config from theme TOML
    local bg_image=$(get_theme_nested "$theme" "background" "image" 2>/dev/null || true)
    local bg_directory=$(get_theme_nested "$theme" "background" "directory" 2>/dev/null || true)
    local bg_fallback=$(get_theme_nested "$theme" "background" "fallback" 2>/dev/null || true)

    # Priority 1: Explicit image path in theme config
    if [ -n "$bg_image" ] && [ -f "$bg_image" ]; then
        echo "$bg_image"
        return
    # Priority 2: User custom background by theme name
    elif [ -f "$HOME/.config/up/backgrounds/${theme}.jpg" ]; then
        echo "$HOME/.config/up/backgrounds/${theme}.jpg"
        return
    elif [ -f "$HOME/.config/up/backgrounds/${theme}.png" ]; then
        echo "$HOME/.config/up/backgrounds/${theme}.png"
        return
    # Priority 3: System backgrounds directory (installed backgrounds)
    elif [ -f "$UP_ROOT/configs/backgrounds/${theme}.jpg" ]; then
        echo "$UP_ROOT/configs/backgrounds/${theme}.jpg"
        return
    elif [ -f "$UP_ROOT/configs/backgrounds/${theme}.png" ]; then
        echo "$UP_ROOT/configs/backgrounds/${theme}.png"
        return
    # Priority 4: Theme-specific wallpaper package directory (resolve relative paths)
    elif [ -n "$bg_directory" ]; then
        # Resolve relative paths from theme file location
        if [[ "$bg_directory" == ../* ]]; then
            # Relative path - resolve from themes directory
            local theme_dir=$(dirname "$themes_dir/${theme}.toml")
            bg_directory="$theme_dir/$bg_directory"
        fi
        if [ -d "$bg_directory" ]; then
            bg_path=$(find "$bg_directory" -maxdepth 1 \( -name "*.jpg" -o -name "*.jpeg" -o -name "*.png" \) 2>/dev/null | head -1)
            if [ -n "$bg_path" ]; then
                echo "$bg_path"
                return
            fi
        fi
    fi

    # Theme trees live at configs/backgrounds/<family>/{dark,light}/ — not
    # backgrounds/<theme>.jpg. list_theme_backgrounds finds those.
    bg_path=$(list_theme_backgrounds "$theme" | head -1)
    if [ -n "$bg_path" ] && [ -f "$bg_path" ]; then
        echo "$bg_path"
        return
    fi

    if [ -f "$HOME/.config/up/backgrounds/default.jpg" ]; then
        echo "$HOME/.config/up/backgrounds/default.jpg"
        return
    fi
    if [ -f "$HOME/.config/up/backgrounds/default.png" ]; then
        echo "$HOME/.config/up/backgrounds/default.png"
        return
    fi
    if [ -n "$bg_fallback" ] && [ -f "$bg_fallback" ]; then
        echo "$bg_fallback"
        return
    fi
    if [ -f "/usr/share/backgrounds/archlinux/mountain.jpg" ]; then
        echo "/usr/share/backgrounds/archlinux/mountain.jpg"
        return
    fi

    echo ""
}

# The greeter always shows the Up login still. Theme wallpapers stay on the desktop.
GREETER_CONF="${UP_GREETER_CONF:-/etc/lightdm/lightdm-gtk-greeter.conf}"
GREETER_BG_DIR="/usr/share/backgrounds/up"
LOGIN_STILL="/usr/share/backgrounds/up/login.jpg"

login_still_path() {
    if [ -n "${UP_LOGIN_BACKGROUND:-}" ] && [ -f "$UP_LOGIN_BACKGROUND" ]; then
        printf '%s\n' "$UP_LOGIN_BACKGROUND"
        return 0
    fi
    if [ -f "$LOGIN_STILL" ]; then
        printf '%s\n' "$LOGIN_STILL"
        return 0
    fi
    if [ -n "${UP_ROOT:-}" ] && [ -f "$UP_ROOT/configs/backgrounds/login.jpg" ]; then
        printf '%s\n' "$UP_ROOT/configs/backgrounds/login.jpg"
        return 0
    fi
    printf '%s\n' "$LOGIN_STILL"
}

write_background_line() {
    local conf="$1"
    local dest="$2"
    [ -n "$conf" ] && [ -n "$dest" ] || return 0
    local dir
    dir=$(dirname "$conf")
    if [ -e "$conf" ]; then
        [ -w "$conf" ] && [ -w "$dir" ] || return 0
    else
        mkdir -p "$dir" 2>/dev/null || return 0
        [ -w "$dir" ] || return 0
    fi
    if [ -f "$conf" ] && grep -qE '^[[:space:]]*background[[:space:]]*=' "$conf"; then
        sed -i "s|^[[:space:]]*background[[:space:]]*=.*|background = $dest|" "$conf"
    elif [ -f "$conf" ]; then
        printf '\nbackground = %s\n' "$dest" >>"$conf"
    else
        printf '[greeter]\nbackground = %s\n' "$dest" >"$conf"
    fi
}

apply_login_background() {
    local conf="$1"
    local still
    still=$(login_still_path)
    write_background_line "$conf" "$still"
}

# Kept for wallpaper callers. The path argument is ignored: the greeter stays
# on the Up login still.
set_lightdm_background() {
    local still
    still=$(login_still_path)
    write_background_line "${UP_GREETER_CONF:-$GREETER_CONF}" "$still"
    local theme_conf="${UP_GREETER_THEME_CONF:-/etc/lightdm/lightdm-gtk-greeter.conf.d/theme.conf}"
    if [ -n "${UP_GREETER_THEME_CONF:-}" ] || [ -f "$theme_conf" ]; then
        write_background_line "$theme_conf" "$still"
    fi
    return 0
}

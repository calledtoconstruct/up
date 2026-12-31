#!/usr/bin/env bash
# Starts one UpQuick bar on each connected screen. The lock file and the theme
# defer stamp keep the polybar names so i3 reload and theme apply still
# serialize a single start.
# Rollback is the upquick exec at the bottom of this script.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
USER_DIR="${HOME}/.config/polybar"
USER_CONFIG="${USER_DIR}/config.ini"
PACKAGED_CONFIG="${SCRIPT_DIR}/config.ini"
# Also try installed tree if launch.sh is the user copy
if [ ! -f "$PACKAGED_CONFIG" ]; then
    PACKAGED_CONFIG="${UP_ROOT:-/usr/local/share/up}/configs/polybar/config.ini"
fi

BAR_NAME="main"
UID_NUM="${UID:-$(id -u)}"
LOG="${XDG_RUNTIME_DIR:-/tmp}/polybar-${UID_NUM}.log"
LOCK="${XDG_RUNTIME_DIR:-/tmp}/polybar-launch-${UID_NUM}.lock"

log_msg() {
    echo "polybar launch: $*" >>"$LOG" 2>/dev/null || true
}

# Ensure ~/.config/polybar exists and is usable by this user
ensure_user_polybar_dir() {
    mkdir -p "$USER_DIR" 2>/dev/null || true
    # Fix root-owned dirs left by sudo up-update (common "permission denied")
    if [ -d "$USER_DIR" ] && [ ! -w "$USER_DIR" ]; then
        log_msg "WARNING: $USER_DIR not writable (likely root-owned); attempting fix"
        if command -v sudo >/dev/null 2>&1; then
            sudo chown -R "${UID_NUM}:${UID_NUM}" "$USER_DIR" 2>/dev/null || true
            sudo chmod u+rwx "$USER_DIR" 2>/dev/null || true
        fi
    fi
    chmod u+rwx "$USER_DIR" 2>/dev/null || true
}

# Resolve a readable config path for polybar. Prefer user file; seed if needed.
resolve_config() {
    ensure_user_polybar_dir

    # If user config is a broken/unreadable symlink, replace it
    if [ -L "$USER_CONFIG" ] && [ ! -r "$USER_CONFIG" ]; then
        log_msg "removing unreadable symlink $USER_CONFIG"
        rm -f "$USER_CONFIG" 2>/dev/null || true
    fi

    if [ -f "$USER_CONFIG" ] && [ ! -r "$USER_CONFIG" ]; then
        log_msg "WARNING: $USER_CONFIG not readable; attempting chmod/chown"
        chmod u+rw "$USER_CONFIG" 2>/dev/null || true
        if [ ! -r "$USER_CONFIG" ] && command -v sudo >/dev/null 2>&1; then
            sudo chown "${UID_NUM}:${UID_NUM}" "$USER_CONFIG" 2>/dev/null || true
            sudo chmod u+rw "$USER_CONFIG" 2>/dev/null || true
        fi
        if [ ! -r "$USER_CONFIG" ]; then
            log_msg "backing up unreadable config and reseeding"
            mv -f "$USER_CONFIG" "${USER_CONFIG}.unreadable.$$" 2>/dev/null || \
                rm -f "$USER_CONFIG" 2>/dev/null || true
        fi
    fi

    if [ ! -f "$USER_CONFIG" ] || [ ! -r "$USER_CONFIG" ]; then
        if [ -f "$PACKAGED_CONFIG" ] && [ -r "$PACKAGED_CONFIG" ]; then
            # Copy content only (no -p) so we own the file
            cp "$PACKAGED_CONFIG" "$USER_CONFIG" 2>/dev/null || true
            chmod 644 "$USER_CONFIG" 2>/dev/null || true
            log_msg "seeded $USER_CONFIG from package"
        fi
    fi

    if [ -f "$USER_CONFIG" ] && [ -r "$USER_CONFIG" ]; then
        printf '%s\n' "$USER_CONFIG"
        return 0
    fi

    # Root-owned 600 after sudo up-update: copy to a runtime file we can read
    if [ -f "$USER_CONFIG" ] && [ ! -r "$USER_CONFIG" ]; then
        local runtime_cfg="${XDG_RUNTIME_DIR:-/tmp}/polybar-${UID_NUM}-config.ini"
        if cp "$USER_CONFIG" "$runtime_cfg" 2>/dev/null || \
            { command -v sudo >/dev/null 2>&1 && sudo cat "$USER_CONFIG" 2>/dev/null | tee "$runtime_cfg" >/dev/null; }; then
            chmod 644 "$runtime_cfg" 2>/dev/null || true
            log_msg "using runtime copy of unreadable $USER_CONFIG"
            printf '%s\n' "$runtime_cfg"
            return 0
        fi
    fi

    # Absolute last resort: packaged path only if readable by this user
    if [ -f "$PACKAGED_CONFIG" ] && [ -r "$PACKAGED_CONFIG" ]; then
        log_msg "falling back to packaged config $PACKAGED_CONFIG"
        printf '%s\n' "$PACKAGED_CONFIG"
        return 0
    fi

    return 1
}

mkdir -p "$(dirname "$LOCK")" 2>/dev/null || true

exec 9>"$LOCK"
# A live launcher holds this only for the length of the script. If it is
# still busy after a couple of seconds, a previous bar inherited fd 9
# and will keep the lock (and the old colors) until it exits.
bar_running() {
    pgrep -u "$UID_NUM" -x upquick >/dev/null 2>&1 && return 0
    pgrep -u "$UID_NUM" -x polybar >/dev/null 2>&1 && return 0
    return 1
}

stop_bars() {
    pkill -u "$UID_NUM" -x upquick 2>/dev/null || true
    pkill -u "$UID_NUM" -x polybar 2>/dev/null || true
    local attempt=0
    while [ "$attempt" -lt 10 ]; do
        bar_running || return 0
        pkill -u "$UID_NUM" -x upquick 2>/dev/null || true
        pkill -u "$UID_NUM" -x polybar 2>/dev/null || true
        sleep 0.1
        attempt=$((attempt + 1))
    done
    pkill -9 -u "$UID_NUM" -x upquick 2>/dev/null || true
    pkill -9 -u "$UID_NUM" -x polybar 2>/dev/null || true
    sleep 0.15
    return 0
}

if ! flock -w 2 9; then
    log_msg "lock busy; stopping the bar that may still hold it"
    stop_bars
    if ! flock -w 2 9; then
        log_msg "could not acquire lock"
        exit 1
    fi
    log_msg "acquired lock after stopping leftover bar"
fi

# Theme apply sets this, then reloads i3. That reload runs this script via
# exec_always while i3 is still inside the reload. Restarting the bar from
# there either nests i3-msg (and never reaches the kill) or races a second
# launch.sh after the reload returns. The theme script restarts the bar
# once reload has finished, with UP_POLYBAR_FORCE=1.
if [ "${UP_POLYBAR_FORCE:-0}" != 1 ]; then
    _defer="${XDG_RUNTIME_DIR:-/tmp}/polybar-launch-defer-${UID_NUM}"
    if [ -f "$_defer" ]; then
        _until=$(tr -d '[:space:]' <"$_defer" 2>/dev/null || true)
        _now=$(date +%s 2>/dev/null || echo 0)
        if [ -n "${_until}" ] && [ "${_now}" -lt "${_until}" ] 2>/dev/null; then
            log_msg "skip; theme reload owns the single bar restart"
            exit 0
        fi
    fi
    unset _defer _until _now
fi



# Leave the current bar up until i3 answers. Killing first, then waiting,
# is a visible gap, and a second launcher can start another gap on top.
if [ "${UP_POLYBAR_QUICK:-0}" != 1 ] \
    && command -v i3-msg >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ]; then
    _i=0
    while [ "$_i" -lt 30 ]; do
        i3-msg -t get_version >/dev/null 2>&1 && break
        _i=$((_i + 1))
        sleep 0.1
    done
    unset _i
fi

# Each bar exports MONITOR for its own screen. A theme restart inherits that
# value, and keeping it would start only that one bar.
unset MONITOR
if command -v xrandr >/dev/null 2>&1; then
    _xr=$(xrandr --query 2>/dev/null || true)
    _n=$(printf '%s\n' "$_xr" | grep -c ' connected' || true)
    if [ "${_n:-0}" -eq 1 ]; then
        MONITOR=$(printf '%s\n' "$_xr" | awk '/ connected/{print $1; exit}')
        export MONITOR
    fi
    unset _n _xr
fi

CONFIG=""
if ! CONFIG=$(resolve_config); then
    log_msg "ERROR: no readable config.ini (checked $USER_CONFIG and $PACKAGED_CONFIG)"
    log_msg "fix: sudo chown -R \"\$USER:\$USER\" ~/.config/polybar && chmod 755 ~/.config/polybar && chmod 644 ~/.config/polybar/config.ini"
    exit 1
fi

if ! command -v upquick >/dev/null 2>&1; then
    log_msg "upquick binary not in PATH"
    exit 1
fi

{
    echo "---- $(date -Iseconds 2>/dev/null || date) launch bar=$BAR_NAME monitor=${MONITOR:-} config=$CONFIG display=${DISPLAY:-} uid=$UID_NUM ----"
    ls -la "$USER_DIR" 2>/dev/null || true
    ls -la "$CONFIG" 2>/dev/null || true
} >>"$LOG" 2>/dev/null || true

# Final read check — polybar's error is opaque "permission denied"
if [ ! -r "$CONFIG" ]; then
    log_msg "ERROR: config not readable: $CONFIG"
    exit 1
fi

stop_bars

screen_ok() {
    [[ "$1" =~ ^[A-Za-z0-9._+][A-Za-z0-9._+-]{0,63}$ ]] || return 1
    [[ "$1" == *..* ]] && return 1
    return 0
}

# One connected screen is pinned above. Otherwise each connected screen gets one.
collect_screens() {
    if [ -n "${MONITOR:-}" ]; then
        if screen_ok "$MONITOR"; then
            printf '%s\n' "$MONITOR"
        fi
        return 0
    fi
    if [ -z "${DISPLAY:-}" ] || ! command -v xrandr >/dev/null 2>&1; then
        return 0
    fi
    # Mirrored outputs stay connected on the same rectangle. One picture gets one bar.
    xrandr --query 2>/dev/null | awk '
        $2 != "connected" { next }
        {
            name = $1
            geom = ""
            primary = 0
            for (i = 3; i <= NF; i++) {
                if ($i == "primary") primary = 1
                if ($i ~ /^[0-9]+x[0-9]+[+-][0-9]+[+-][0-9]+$/) geom = $i
            }
            n++
            names[n] = name
            geoms[n] = geom
            if (geom != "" && (!(geom in keep) || (primary && !keep_primary[geom]))) {
                keep[geom] = name
                keep_primary[geom] = primary
            }
        }
        END {
            for (i = 1; i <= n; i++) {
                if (geoms[i] == "" || keep[geoms[i]] == names[i]) print names[i]
            }
        }
    '
}

bars_started=""
start_bar() {
    local mon="$1" pid
    # Do not let UpQuick inherit fd 9. Otherwise the flock stays held for the
    # life of the bar and the next theme launch cannot re-exec it.
    if [ -n "$mon" ]; then
        MONITOR="$mon" upquick >>"$LOG" 2>&1 9>&- &
    else
        upquick >>"$LOG" 2>&1 9>&- &
    fi
    pid=$!
    disown "$pid" 2>/dev/null || true
    bars_started="$bars_started $pid"
    log_msg "started upquick pid=$pid monitor=${mon:-}"
}

screens=""
if screens=$(collect_screens) && [ -n "$screens" ]; then
    while IFS= read -r _mon; do
        screen_ok "$_mon" || continue
        start_bar "$_mon"
    done <<EOF
$screens
EOF
fi
unset _mon
if [ -z "${bars_started// /}" ]; then
    start_bar ""
fi

sleep 0.3
_alive=0
for _pid in $bars_started; do
    if kill -0 "$_pid" 2>/dev/null; then
        _alive=1
    fi
done
if [ "$_alive" -eq 0 ] && ! pgrep -u "$UID_NUM" -x upquick >/dev/null 2>&1; then
    log_msg "upquick exited immediately — see log"
    exit 1
fi
unset _alive

# A raced peer can spawn an extra bar after our pkill. Keep the ones we started.
for _pid in $(pgrep -u "$UID_NUM" -x upquick 2>/dev/null || true); do
    case " $bars_started " in
        *" $_pid "*) ;;
        *)
            log_msg "reaping extra upquick pid=$_pid"
            kill "$_pid" 2>/dev/null || true
            ;;
    esac
done
unset _pid

exit 0

#!/bin/bash
# After an upgrade, restart the bar when it is stale. Offer a menu with the
# recommended choice first. If nothing is needed, say so.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'pkill -f "$tmp/upquick" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

finish="$ROOT/configs/scripts/update-finish.sh"
update="$ROOT/bin/up-update"

if grep -q 'update-finish.sh' "$update" && grep -q 'update_finish' "$update"; then
	ok "up-update runs the finish step"
else
	bad "up-update does not run the finish step"
fi

if [ ! -f "$finish" ]; then
	bad "configs/scripts/update-finish.sh is missing"
	echo "update-finish: FAIL"
	exit 1
fi

# shellcheck source=../../configs/scripts/update-finish.sh
source "$finish"

mkdir -p "$tmp/bin" "$tmp/home/.config/polybar" "$tmp/run"
cp /bin/sleep "$tmp/upquick"
chmod +x "$tmp/upquick"
export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"
export XDG_RUNTIME_DIR="$tmp/run"
export UP_FINISH_LAUNCH="$tmp/launch.sh"
export UP_FINISH_LOG="$tmp/finish.log"

cat >"$tmp/launch.sh" <<'EOF'
#!/bin/bash
printf 'restart\n' >>"${UP_FINISH_LOG:?}"
EOF
cat >"$tmp/reboot.sh" <<'EOF'
#!/bin/bash
printf 'reboot\n' >>"${UP_FINISH_LOG:?}"
EOF
chmod +x "$tmp/launch.sh" "$tmp/reboot.sh"

# A live bar whose binary was replaced is stale.
"$tmp/upquick" 30 &
bar_pid=$!
sleep 0.1
rm -f "$tmp/upquick"
cp /bin/sleep "$tmp/upquick"
chmod +x "$tmp/upquick"
export UP_FINISH_PIDS="$bar_pid"
export UP_FINISH_BIN="$tmp/upquick"

if update_finish_bar_stale; then
	ok "a replaced bar binary is treated as stale"
else
	bad "a replaced bar binary was not treated as stale"
fi

: >"$UP_FINISH_LOG"
out=$(printf '2\n' | UP_FINISH_REBOOT=0 update_finish)
if printf '%s\n' "$out" | grep -q 'Restart the bar now' \
	&& printf '%s\n' "$out" | grep -q 'Restart later'; then
	ok "the finish menu offers restart now and restart later"
else
	bad "the finish menu did not offer restart now and later: $out"
fi
if printf '%s\n' "$out" | grep -q '\[recommended\]'; then
	ok "the finish menu marks the recommended choice"
else
	bad "the finish menu did not mark a recommended choice"
fi
if [ ! -s "$UP_FINISH_LOG" ]; then
	ok "choosing restart later leaves the bar running"
else
	bad "restart later still restarted the bar"
fi

: >"$UP_FINISH_LOG"
out=$(printf '\n' | UP_FINISH_REBOOT=0 update_finish)
if grep -q restart "$UP_FINISH_LOG"; then
	ok "Enter takes the recommended bar restart"
else
	bad "Enter did not restart the stale bar"
fi

kill "$bar_pid" >/dev/null 2>&1 || true
wait "$bar_pid" 2>/dev/null || true
unset UP_FINISH_PIDS

# Current binary, matching process: nothing to do.
"$tmp/upquick" 30 &
bar_pid=$!
sleep 0.1
export UP_FINISH_PIDS="$bar_pid"
if update_finish_bar_stale; then
	bad "a current bar was treated as stale"
else
	ok "a current bar does not need a restart"
fi

: >"$UP_FINISH_LOG"
out=$(UP_FINISH_REBOOT=0 update_finish)
if printf '%s\n' "$out" | grep -qi 'no restart'; then
	ok "no action needed is reported"
else
	bad "finish did not say that no restart is needed: $out"
fi
if [ ! -s "$UP_FINISH_LOG" ]; then
	ok "no action needed does not restart the bar"
else
	bad "finish restarted the bar when nothing was needed"
fi

if grep -q 'up-clipboard-watch' "$finish" && grep -q 'up-night-light --restore' "$finish"; then
	ok "finish starts the clipboard watcher and restores night light"
else
	bad "finish leaves night light and clipboard history for the next login"
fi

kill "$bar_pid" >/dev/null 2>&1 || true
wait "$bar_pid" 2>/dev/null || true

: >"$UP_FINISH_LOG"
out=$(printf '3\n' | UP_FINISH_REBOOT=1 UP_FINISH_REBOOT_CMD="$tmp/reboot.sh" update_finish)
if printf '%s\n' "$out" | grep -q 'Reboot now' \
	&& printf '%s\n' "$out" | grep -q 'Restart later'; then
	ok "a needed reboot is offered with restart later"
else
	bad "reboot menu missing: $out"
fi
if [ ! -s "$UP_FINISH_LOG" ]; then
	ok "choosing later after a kernel upgrade does not restart the bar"
else
	bad "later still restarted the bar after a kernel upgrade"
fi

if [ "$fail" -ne 0 ]; then
	echo "update-finish: FAIL"
	exit 1
fi
echo "update-finish: OK"

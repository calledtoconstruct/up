#!/bin/bash
# After an upgrade, restart the bar when it is stale. Offer a menu with the
# recommended choice first. If nothing is needed, say so.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'kill "${bar_pid:-}" >/dev/null 2>&1 || true; pkill -f "$tmp/clipboard-watch" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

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
# A renamed copy of sleep exits on Ubuntu: that coreutils picks the tool from the file name.
cp /bin/bash "$tmp/upquick"
chmod +x "$tmp/upquick"
start_fake_bar() {
	"$tmp/upquick" -c 'while :; do sleep 30; done' &
	bar_pid=$!
}
export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"
export XDG_RUNTIME_DIR="$tmp/run"
export UP_FINISH_LAUNCH="$tmp/launch.sh"
export UP_FINISH_LOG="$tmp/finish.log"
export UP_NIGHT_LIGHT="$tmp/night-light"
export UP_CLIPBOARD_WATCH="$tmp/clipboard-watch"
export UP_FINISH_PICOM="$tmp/picom-restart.sh"
export UP_WATCH_PID="$tmp/watch.pid"
export UP_NIGHT_LOG="$tmp/night.log"
export UP_PICOM_LOG="$tmp/picom.log"
cat >"$tmp/night-light" <<'EOF'
#!/bin/bash
printf 'night %s\n' "$*" >>"${UP_NIGHT_LOG:?}"
EOF
cat >"$tmp/clipboard-watch" <<'EOF'
#!/bin/bash
printf '%s\n' "$$" >"${UP_WATCH_PID:?}"
sleep 30
EOF
cat >"$tmp/picom-restart.sh" <<'EOF'
#!/bin/bash
printf 'picom\n' >>"${UP_PICOM_LOG:?}"
EOF
chmod +x "$tmp/night-light" "$tmp/clipboard-watch" "$tmp/picom-restart.sh"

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
start_fake_bar
sleep 0.1
rm -f "$tmp/upquick"
cp /bin/bash "$tmp/upquick"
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
if grep -q 'Restart the bar now' <<<"$out" \
	&& grep -q 'Restart later' <<<"$out"; then
	ok "the finish menu offers restart now and restart later"
else
	bad "the finish menu did not offer restart now and later: $out"
fi
if grep -q '\[recommended\]' <<<"$out"; then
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
start_fake_bar
sleep 0.1
export UP_FINISH_PIDS="$bar_pid"
if update_finish_bar_stale; then
	bad "a current bar was treated as stale"
else
	ok "a current bar does not need a restart"
fi

: >"$UP_FINISH_LOG"
out=$(UP_FINISH_REBOOT=0 update_finish)
if grep -qi 'no restart' <<<"$out"; then
	ok "no action needed is reported"
else
	bad "finish did not say that no restart is needed: $out"
fi
if [ ! -s "$UP_FINISH_LOG" ]; then
	ok "no action needed does not restart the bar"
else
	bad "finish restarted the bar when nothing was needed"
fi

pkill -f "$tmp/clipboard-watch" >/dev/null 2>&1 || true
: >"$UP_NIGHT_LOG"
: >"$UP_PICOM_LOG"
rm -f "$UP_WATCH_PID"
bash -c 'source "$1"; update_finish_session_helpers' _ "$finish"
if grep -q picom "$UP_PICOM_LOG"; then
	ok "finish restarts picom so a refreshed night-light rule is live"
else
	bad "finish left the running picom on the previous rules"
fi
if grep -q 'night --restore' "$UP_NIGHT_LOG"; then
	ok "finish restores night light"
else
	bad "finish did not restore night light"
fi
if [ -f "$UP_WATCH_PID" ] && kill -0 "$(cat "$UP_WATCH_PID")" 2>/dev/null; then
	ok "finish starts the clipboard watcher"
else
	bad "finish did not start the clipboard watcher"
fi
watch_pid=$(cat "$UP_WATCH_PID" 2>/dev/null || true)
sleep 0.2
if [ -n "$watch_pid" ] && kill -0 "$watch_pid" 2>/dev/null; then
	ok "the clipboard watcher survives the update process exiting"
else
	bad "the clipboard watcher died with the update process"
fi
if [ -n "$watch_pid" ]; then
	kill "$watch_pid" >/dev/null 2>&1 || true
fi

kill "$bar_pid" >/dev/null 2>&1 || true
wait "$bar_pid" 2>/dev/null || true

: >"$UP_FINISH_LOG"
out=$(printf '3\n' | UP_FINISH_REBOOT=1 UP_FINISH_REBOOT_CMD="$tmp/reboot.sh" update_finish)
if grep -q 'Reboot now' <<<"$out" \
	&& grep -q 'Restart later' <<<"$out"; then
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

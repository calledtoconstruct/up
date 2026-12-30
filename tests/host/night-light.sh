#!/bin/bash
# Night light is a saved display setting. redshift is installed, and the
# command turns the filter on or off without opening a picker.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

# shellcheck source=../../configs/scripts/package-groups.sh
source "$ROOT/configs/scripts/package-groups.sh"

in_list() {
	local needle="$1"
	local list="$2"
	# shellcheck disable=SC2086
	for p in $list; do
		[ "$p" = "$needle" ] && return 0
	done
	return 1
}

if in_list redshift "$SYSTEM_PACKAGES"; then
	ok "redshift is a system package"
else
	bad "redshift missing from SYSTEM_PACKAGES"
fi
if in_list redshift "$AUR_PACKAGES"; then
	bad "redshift is listed from the AUR"
else
	ok "redshift is not an AUR package"
fi

helper="$ROOT/bin/up-night-light"
if [ -x "$helper" ]; then
	ok "up-night-light is executable"
else
	bad "up-night-light is missing"
fi

if grep -q 'rofi' "$helper"; then
	bad "up-night-light still opens rofi"
else
	ok "up-night-light does not open rofi"
fi

mkdir -p "$tmp/bin" "$tmp/home/.config/up"
cat >"$tmp/bin/redshift" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${REDSHIFT_LOG:?}"
exit 0
EOF
cat >"$tmp/bin/notify-send" <<'EOF'
#!/bin/bash
exit 0
EOF
cat >"$tmp/bin/rofi" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${ROFI_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/redshift" "$tmp/bin/notify-send" "$tmp/bin/rofi"

export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"
unset XDG_CONFIG_HOME
export REDSHIFT_LOG="$tmp/redshift.log"
export ROFI_LOG="$tmp/rofi.log"
: >"$REDSHIFT_LOG"
: >"$ROFI_LOG"

bash "$helper" --on
if grep -F -- '-O 3500' "$REDSHIFT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "on" ]; then
	ok "night light on applies a warm temperature and saves the setting"
else
	bad "night light on did not apply and save: $(tr '\n' ' ' <"$REDSHIFT_LOG") state=$(cat "$HOME/.config/up/night-light" 2>/dev/null || true)"
fi
if [ -s "$ROFI_LOG" ]; then
	bad "night light on opened rofi"
fi

: >"$REDSHIFT_LOG"
bash "$helper" --on
if grep -F -- '-O 3500' "$REDSHIFT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "on" ]; then
	ok "night light on stays on"
else
	bad "a second on turned night light off"
fi

status=$(bash "$helper" --status)
if [ "$status" = "on" ]; then
	ok "status reports on"
else
	bad "status was $status"
fi

: >"$REDSHIFT_LOG"
bash "$helper" --off
if grep -E -- '(^| )-x( |$)' "$REDSHIFT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "off" ]; then
	ok "night light off resets the display and saves the setting"
else
	bad "night light off did not reset: $(tr '\n' ' ' <"$REDSHIFT_LOG")"
fi

: >"$REDSHIFT_LOG"
printf 'on\n' >"$HOME/.config/up/night-light"
bash "$helper" --restore
if grep -F -- '-O 3500' "$REDSHIFT_LOG" >/dev/null; then
	ok "restore reapplies a saved on setting"
else
	bad "restore did not reapply night light"
fi

if grep -F 'up-night-light --restore' "$ROOT/configs/i3/config" >/dev/null; then
	ok "the session restores night light at login"
else
	bad "i3 does not restore night light"
fi

if grep -F 'redshift' "$ROOT/migrations/007-night-light-clipboard.sh" >/dev/null \
	&& grep -F 'clipnotify' "$ROOT/migrations/007-night-light-clipboard.sh" >/dev/null; then
	ok "migration 007 installs redshift and clipnotify"
else
	bad "migration 007 does not install redshift and clipnotify"
fi

panel="$ROOT/../upquick/plugins/monitors/main.js"
if [ -f "$panel" ] && grep -F 'Night Light' "$panel" >/dev/null && grep -F 'night-light' "$panel" >/dev/null; then
	ok "the display panel has a night light setting"
else
	bad "the display panel has no night light setting"
fi

# Virtio ignores RandR gamma, so night light also paints a warm tint there.
# A display whose gamma is applied keeps the redshift path alone.
mkdir -p "$tmp/bin" "$tmp/sys/bus/pci/devices/0000:00:01.0"
cat >"$tmp/bin/up-night-light-tint" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${TINT_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/up-night-light-tint"
export TINT_LOG="$tmp/tint.log"
: >"$TINT_LOG"
printf '0x1af4\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/vendor"
printf '0x030000\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/class"
: >"$REDSHIFT_LOG"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --on
if grep -F -- '--on' "$TINT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "on" ]; then
	ok "night light on a virtio display also starts the visible tint"
else
	bad "virtio night light did not start the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
: >"$TINT_LOG"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --off
if grep -F -- '--off' "$TINT_LOG" >/dev/null && [ "$(cat "$HOME/.config/up/night-light")" = "off" ]; then
	ok "night light off stops the visible tint"
else
	bad "virtio night light off did not stop the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
: >"$TINT_LOG"
printf '0x8086\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/vendor"
printf '0x030000\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/class"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --on
if [ ! -s "$TINT_LOG" ]; then
	ok "night light on a gamma display does not start the virtio tint"
else
	bad "a non-virtio display started the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
bash "$helper" --off >/dev/null

# A passed-through GPU guest still has virtio disk and network devices.
# Those are vendor 0x1af4, but they are not the display.
: >"$TINT_LOG"
mkdir -p "$tmp/sys/bus/pci/devices/0000:00:01.0" "$tmp/sys/bus/pci/devices/0000:01:00.0"
printf '0x10de\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/vendor"
printf '0x030000\n' >"$tmp/sys/bus/pci/devices/0000:00:01.0/class"
printf '0x1af4\n' >"$tmp/sys/bus/pci/devices/0000:01:00.0/vendor"
printf '0x020000\n' >"$tmp/sys/bus/pci/devices/0000:01:00.0/class"
UP_NIGHT_LIGHT_SYSFS="$tmp/sys" bash "$helper" --on
if [ ! -s "$TINT_LOG" ]; then
	ok "a virtio network device does not start the display tint"
else
	bad "a virtio network device started the tint: $(tr '\n' ' ' <"$TINT_LOG")"
fi
bash "$helper" --off >/dev/null

tint="$ROOT/bin/up-night-light-tint"
if [ -x "$tint" ]; then
	ok "up-night-light-tint is executable"
else
	bad "up-night-light-tint is missing"
fi

if ! python3 -c 'import cairo' >/dev/null 2>&1; then
	echo "night-light: SKIP (python cairo not available)"
	if [ "$fail" -ne 0 ]; then
		echo "night-light: FAIL"
		exit 1
	fi
	exit 0
fi

# A night light multiplies the desktop: black stays black, white loses blue,
# and the same source pixel gets the same result on every part of the screen.
# The old wash lifted black 13,20,36 to about 63,39,31.
self=$("$tint" --self-test 2>/dev/null || true)
black=$(printf '%s\n' "$self" | awk '/^black / {print $2, $3, $4}')
white=$(printf '%s\n' "$self" | awk '/^white / {print $2, $3, $4}')
left=$(printf '%s\n' "$self" | awk '/^left / {print $2, $3, $4}')
right=$(printf '%s\n' "$self" | awk '/^right / {print $2, $3, $4}')
if [ "$black" = "0 0 0" ]; then
	ok "night light multiply leaves black black"
else
	bad "night light multiply lifted black: ${black:-missing}"
fi
white_r=$(printf '%s\n' "$white" | awk '{print $1}')
white_g=$(printf '%s\n' "$white" | awk '{print $2}')
white_b=$(printf '%s\n' "$white" | awk '{print $3}')
if [ -n "$white_r" ] && [ "$white_r" -ge 240 ] && [ "$white_b" -lt 140 ] && [ "$white_b" -lt "$white_g" ]; then
	ok "night light multiply warms white by cutting blue"
else
	bad "night light multiply did not warm white: ${white:-missing}"
fi
if [ -n "$left" ] && [ "$left" = "$right" ]; then
	ok "night light multiply is even across the screen"
else
	bad "night light multiply differed across the screen: left=${left:-missing} right=${right:-missing}"
fi
bar=$(printf '%s\n' "$self" | awk '/^bar / {print $2, $3, $4}')
bar_r=$(printf '%s\n' "$bar" | awk '{print $1}')
if [ -n "$bar_r" ] && [ "$bar_r" -le 20 ]; then
	ok "night light multiply keeps a dark bar dark"
else
	bad "night light multiply lifted the dark bar: ${bar:-missing}"
fi

# An opaque pixmap snapshot hid unfocused transparency. A focused
# translucent window over wallpaper must stay a blend, and an unfocused
# window must stay lighter than the focused one.
focused=$(printf '%s\n' "$self" | awk '/^focused / {print $2, $3, $4}')
unfocused=$(printf '%s\n' "$self" | awk '/^unfocused / {print $2, $3, $4}')
focused_r=$(printf '%s\n' "$focused" | awk '{print $1}')
unfocused_r=$(printf '%s\n' "$unfocused" | awk '{print $1}')
if [ -n "$focused_r" ] && [ "$focused" != "14 22 40" ] && [ "$focused_r" -gt 14 ]; then
	ok "night light keeps a translucent window blended with the wallpaper"
else
	bad "night light painted a translucent window opaque: ${focused:-missing}"
fi
if [ -n "$unfocused_r" ] && [ -n "$focused_r" ] && [ "$unfocused_r" -gt "$focused_r" ]; then
	ok "night light keeps an unfocused window lighter than a focused one"
else
	bad "night light lost unfocused transparency: focused=${focused:-missing} unfocused=${unfocused:-missing}"
fi

# Picom keeps fullscreen windows, menus, and a disabled dim solid. The
# snapshot has to follow those same rules, fade a composed window once,
# and not treat a single matching center pixel as a covered child.
effects=$(python3 - "$tint" <<'PY'
import importlib.machinery
import sys

path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("up_night_light_tint", path)
mod = loader.load_module()
need = ("window_effects", "read_inactive_dim", "coverage_matches", "child_effects")
missing = [name for name in need if not hasattr(mod, name)]
if missing:
    print("missing", ",".join(missing))
    raise SystemExit(0)
full = mod.window_effects(False, fullscreen=True)
menu = mod.window_effects(False, menu=True)
dim_off = mod.window_effects(False, dim=0.0)
dim_on = mod.window_effects(False, dim=0.15)
child = mod.child_effects(True, False)
center_only = mod.coverage_matches([(10, 10, 10, 10, 10, 10), (10, 10, 10, 40, 40, 40)])
all_match = mod.coverage_matches([(10, 10, 10, 11, 10, 10), (20, 20, 20, 20, 21, 20)])
print("full", *full)
print("menu", *menu)
print("dim_off", *dim_off)
print("dim_on", *dim_on)
print("child", *child)
print("center_only", int(bool(center_only)))
print("all_match", int(bool(all_match)))
print("rules_off", mod.read_inactive_dim("    dim = 0.0;  # up-inactive-dim\n"))
print("rules_on", mod.read_inactive_dim("    dim = 0.15;  # up-inactive-dim\n"))
PY
)
full=$(printf '%s\n' "$effects" | awk '/^full / {print $2, $3}')
menu=$(printf '%s\n' "$effects" | awk '/^menu / {print $2, $3}')
dim_off=$(printf '%s\n' "$effects" | awk '/^dim_off / {print $2, $3}')
dim_on=$(printf '%s\n' "$effects" | awk '/^dim_on / {print $2, $3}')
child=$(printf '%s\n' "$effects" | awk '/^child / {print $2, $3}')
center_only=$(printf '%s\n' "$effects" | awk '/^center_only / {print $2}')
all_match=$(printf '%s\n' "$effects" | awk '/^all_match / {print $2}')
rules_off=$(printf '%s\n' "$effects" | awk '/^rules_off / {print $2}')
rules_on=$(printf '%s\n' "$effects" | awk '/^rules_on / {print $2}')
if [ "$full" = "1.0 0.0" ]; then
	ok "night light keeps an unfocused fullscreen window solid"
else
	bad "night light faded an unfocused fullscreen window: ${full:-missing}"
fi
if [ "$menu" = "1.0 0.0" ]; then
	ok "night light keeps an unfocused menu solid"
else
	bad "night light faded an unfocused menu: ${menu:-missing}"
fi
if [ "$dim_off" = "0.85 0.0" ] && [ "$rules_off" = "0.0" ]; then
	ok "night light leaves unfocused windows undimmed when picom dim is off"
else
	bad "night light still dims windows after picom dim is off: effects=${dim_off:-missing} rules=${rules_off:-missing}"
fi
if [ "$dim_on" = "0.85 0.15" ] && [ "$rules_on" = "0.15" ]; then
	ok "night light dims unfocused windows when picom dim is on"
else
	bad "night light lost the picom unfocused dim: effects=${dim_on:-missing} rules=${rules_on:-missing}"
fi
if [ "$child" = "1.0 0.0" ]; then
	ok "night light fades a composed child window only once"
else
	bad "night light faded a child window twice: ${child:-missing}"
fi
if [ "$center_only" = "0" ] && [ "$all_match" = "1" ]; then
	ok "night light skips a child only when the parent image contains it"
else
	bad "night light hid a child from a center-pixel match: center=${center_only:-missing} all=${all_match:-missing}"
fi

# i3 paints the frame, while the menu or utility type stays on the client.
# A composed child must also be faded with its parent, not once as a child
# and again as part of the parent.
compose=$(python3 - "$tint" <<'PY'
import importlib.machinery
import sys

path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("up_night_light_tint", path)
mod = loader.load_module()
need = ("frame_or_child_is_menu", "composed_child_rgb")
missing = [name for name in need if not hasattr(mod, name)]
if missing:
    print("missing", ",".join(missing))
    raise SystemExit(0)
print("frame_menu", int(bool(mod.frame_or_child_is_menu([], [["_NET_WM_WINDOW_TYPE_UTILITY"]]))))
print("frame_normal", int(bool(mod.frame_or_child_is_menu([], [["_NET_WM_WINDOW_TYPE_NORMAL"]]))))
print("child_once", *mod.composed_child_rgb((200, 40, 40), False, 0.15))
print("child_focus", *mod.composed_child_rgb((200, 40, 40), True, 0.15))
print("child_menu", *mod.composed_child_rgb((200, 40, 40), False, 0.15, menu=True))
PY
)
frame_menu=$(printf '%s\n' "$compose" | awk '/^frame_menu / {print $2}')
frame_normal=$(printf '%s\n' "$compose" | awk '/^frame_normal / {print $2}')
child_once=$(printf '%s\n' "$compose" | awk '/^child_once / {print $2, $3, $4}')
child_focus=$(printf '%s\n' "$compose" | awk '/^child_focus / {print $2, $3, $4}')
child_menu=$(printf '%s\n' "$compose" | awk '/^child_menu / {print $2, $3, $4}')
if [ "$frame_menu" = "1" ] && [ "$frame_normal" = "0" ]; then
	ok "night light treats a reparented utility window as a menu"
else
	bad "night light missed a reparented utility window: menu=${frame_menu:-missing} normal=${frame_normal:-missing}"
fi
if [ "$child_once" = "144 28 28" ] && [ "$child_focus" = "200 40 40" ] && [ "$child_menu" = "200 40 40" ]; then
	ok "night light fades a composed child window only once"
else
	bad "night light faded a composed child twice: once=${child_once:-missing} focus=${child_focus:-missing} menu=${child_menu:-missing}"
fi

# A failed first grab must not map empty overlay windows.
ready=$(python3 - "$tint" <<'PY'
import importlib.machinery
import sys

path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("up_night_light_tint", path)
mod = loader.load_module()
if not hasattr(mod, "overlay_ready"):
    print("missing")
elif mod.overlay_ready([]) or mod.overlay_ready([None, None, None]):
    print("blank-ready")
elif not mod.overlay_ready(["crop", "crop", "crop"]):
    print("crop-blocked")
else:
    print("ok")
PY
)
if [ "$ready" = "ok" ]; then
	ok "a failed desktop grab does not map blank overlays"
else
	bad "a failed desktop grab still maps blank overlays: $ready"
fi

# The opaque overlay hides live windows, so the next capture cannot wait
# half a second after the previous one finishes.
delay=$(python3 - "$tint" <<'PY'
import importlib.machinery
import sys

path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("up_night_light_tint", path)
mod = loader.load_module()
if not hasattr(mod, "next_refresh_delay_ms"):
    print("missing")
else:
    print(mod.next_refresh_delay_ms())
PY
)
if [ -n "$delay" ] && [ "$delay" != "missing" ] && [ "$delay" -lt 100 ]; then
	ok "night light recaptures the desktop without a half-second wait"
else
	bad "night light still waits to refresh the covered desktop: ${delay:-missing}"
fi

# Hiding the overlay to recapture leaves the screen cool, and a grab that
# still contains the overlay multiplies the tint again. Refresh from the
# wallpaper pixmap and the windows under the overlay, and keep it mapped.
if grep -F '_XROOTPMAP_ID' "$tint" >/dev/null && ! grep -F 'win.hide()' "$tint" >/dev/null; then
	ok "night light refresh keeps the overlay mapped"
else
	bad "night light refresh still hides the overlay"
fi

# blur method none plus a rule that turns blur back on crashes picom.
rules="$ROOT/configs/picom/rules.conf"
if grep -F 'blur-background = true' "$rules" >/dev/null; then
	bad "picom rules turn blur back on"
else
	ok "picom rules leave blur to the compositor profile"
fi

# The overlay covers the whole screen. Picom then unredirects, window
# pixmaps fail, and the next refresh paints those windows black.
overlay_unredir=$(python3 - "$rules" <<'PY'
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()
match = re.search(
    r"match = \"class_g = 'Up-night-light-tint' \|\| name = 'up-night-light-tint'\";(.*?)\n\},",
    text,
    re.S,
)
if not match:
    print("missing-rule")
    raise SystemExit(0)
found = re.search(r"^\s*unredir\s*=\s*(\w+)\s*;", match.group(1), re.M)
print(found.group(1) if found else "unset")
PY
)
if [ "$overlay_unredir" = "false" ]; then
	ok "the night light overlay keeps windows redirected"
else
	bad "the night light overlay still lets picom unredirect the screen: ${overlay_unredir:-missing}"
fi

hostcc="$ROOT/../upquick/src/menu/host.cc"
stamp="$ROOT/../upquick/src/bar/controller.cc"
if grep -F 'action == "night-light"' "$hostcc" >/dev/null; then
	ok "the display panel reloads after night light"
else
	bad "the display panel does not reload after night light"
fi
if python3 - "$stamp" <<'PY'
import pathlib
import sys

text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
if 'desk_file("night-light")' in text:
    raise SystemExit(0)
start = text.find("std::string saved_desk_stamp()")
if start < 0:
    raise SystemExit(1)
end = text.find("\n}\n", start)
body = text[start:end] if end > start else ""
if '"night-light"' in body and "cached_file_text" in body:
    raise SystemExit(0)
raise SystemExit(1)
PY
then
	ok "a night light change refreshes the screens snapshot"
else
	bad "the screens snapshot ignores the night light file"
fi

# Tint start and stop have to own the pid file. A later off must still
# find the overlay after a quick off and on, and two starts must not stack.
export XDG_RUNTIME_DIR="$tmp/run"
mkdir -p "$XDG_RUNTIME_DIR" "$tmp/live"
export TINT_LIVE="$tmp/live"
export DISPLAY="${DISPLAY:-:0}"

run_tint() {
	python3 - "$tint" "$@" <<'PY'
import importlib.machinery
import os
import signal
import sys
import time

path = sys.argv[1]
arg = sys.argv[2]
loader = importlib.machinery.SourceFileLoader("up_night_light_tint", path)
mod = loader.load_module()
mod.wait_for_compositor = lambda: True

def hold_overlay():
    live = os.environ["TINT_LIVE"]
    marker = os.path.join(live, str(os.getpid()))
    with open(marker, "w", encoding="utf-8") as fh:
        fh.write("1")

    def stop(*_args):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    try:
        while True:
            time.sleep(0.05)
    finally:
        try:
            os.unlink(marker)
        except OSError:
            pass

mod.run_overlay = hold_overlay
sys.argv = [path, arg]
mod.main()
PY
}

live_count() {
	local n=0 marker pid
	for marker in "$TINT_LIVE"/*; do
		[ -e "$marker" ] || continue
		pid=$(basename "$marker")
		if kill -0 "$pid" 2>/dev/null; then
			n=$((n + 1))
		else
			rm -f "$marker"
		fi
	done
	printf '%s\n' "$n"
}

wait_live() {
	local want="$1"
	local attempt=0
	while [ "$attempt" -lt 40 ]; do
		if [ "$(live_count)" -eq "$want" ]; then
			return 0
		fi
		sleep 0.05
		attempt=$((attempt + 1))
	done
	return 1
}

stop_live() {
	run_tint --off >/dev/null 2>&1 || true
	local marker pid
	for marker in "$TINT_LIVE"/*; do
		[ -e "$marker" ] || continue
		pid=$(basename "$marker")
		kill "$pid" 2>/dev/null || true
	done
	wait_live 0 || true
	rm -f "$XDG_RUNTIME_DIR/up-night-light-tint.pid"
}

stop_live
run_tint --on
if [ -f "$XDG_RUNTIME_DIR/up-night-light-tint.pid" ] && wait_live 1; then
	ok "turning the tint on records the overlay before returning"
else
	bad "tint on returned before the overlay pid was recorded"
fi

run_tint --off
if wait_live 0; then
	ok "turning the tint off stops the overlay"
else
	bad "tint off left $(live_count) overlay processes"
fi

run_tint --on
wait_live 1 || true
run_tint --off
run_tint --on
wait_live 1 || true
sleep 0.3
run_tint --off
if wait_live 0; then
	ok "a quick off and on still lets a later off stop the overlay"
else
	bad "a quick off and on left the overlay running"
fi

stop_live
run_tint --on &
run_tint --on &
wait
sleep 0.3
if [ "$(live_count)" -eq 1 ]; then
	ok "overlapping tint starts leave one overlay"
else
	bad "overlapping tint starts left $(live_count) overlays"
fi
stop_live

# A later resolution or monitor change has to move the overlay with the screen.
layout=$(python3 - "$tint" <<'PY'
import importlib.machinery
import sys

path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("up_night_light_tint", path)
mod = loader.load_module()
old = ((0, 0, 1280, 800), (1280, 0, 1280, 800), (2560, 0, 1280, 800))
resized = ((0, 0, 1920, 1080), (1920, 0, 1280, 800), (3200, 0, 1280, 800))
added = old + ((3840, 0, 1280, 800),)
if not hasattr(mod, "layout_changed"):
    print("missing")
elif mod.layout_changed(old, old):
    print("same-changed")
elif not mod.layout_changed(old, resized):
    print("resize-missed")
elif not mod.layout_changed(old, added):
    print("monitor-missed")
else:
    print("ok")
PY
)
if [ "$layout" = "ok" ]; then
	ok "the tint layout follows a resize or a new monitor"
else
	bad "the tint layout ignores display changes: $layout"
fi

if [ "$fail" -ne 0 ]; then
	echo "night-light: FAIL"
	exit 1
fi
echo "night-light: OK"

#!/bin/bash
# Clipboard history is kept by a watcher and shown by an UpQuick plugin.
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

for pkg in clipnotify xclip; do
	if in_list "$pkg" "$SYSTEM_PACKAGES"; then
		ok "$pkg is a system package"
	else
		bad "$pkg missing from SYSTEM_PACKAGES"
	fi
	if in_list "$pkg" "$AUR_PACKAGES"; then
		bad "$pkg is listed from the AUR"
	fi
done

helper="$ROOT/bin/up-clipboard"
watch="$ROOT/bin/up-clipboard-watch"
if [ -x "$helper" ] && [ -x "$watch" ]; then
	ok "clipboard helpers are executable"
else
	bad "clipboard helpers are missing"
fi

mkdir -p "$tmp/bin" "$tmp/home/.local/state/up"
cat >"$tmp/bin/xclip" <<'EOF'
#!/bin/bash
store="${XCLIP_STORE:?}"
if printf '%s\n' "$*" | grep -q -- '-o'; then
	cat "$store"
	exit 0
fi
cat >"$store"
EOF
cat >"$tmp/bin/clipnotify" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$tmp/bin/xclip" "$tmp/bin/clipnotify"

export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"
unset XDG_STATE_HOME
export XCLIP_STORE="$tmp/clip"
export UP_CLIPBOARD="$helper"
printf 'first clip\n' >"$XCLIP_STORE"

bash "$helper" record
hist="$HOME/.local/state/up/clipboard.jsonl"
if [ -f "$hist" ] && grep -F 'first clip' "$hist" >/dev/null; then
	ok "record stores the current clipboard"
else
	bad "record did not store the clipboard"
fi

bash "$helper" record
count=$(grep -c 'first clip' "$hist" || true)
if [ "$count" = 1 ]; then
	ok "record skips a duplicate of the latest clip"
else
	bad "record stored the same clip twice"
fi

printf 'race clip\n' >"$XCLIP_STORE"
bash "$helper" record &
bash "$helper" record &
wait
count=$(grep -c 'race clip' "$hist" || true)
if [ "$count" = 1 ]; then
	ok "two records of the same clip store it once"
else
	bad "concurrent record stored the same clip $count times"
fi

printf 'second clip\n' >"$XCLIP_STORE"
bash "$helper" record
if grep -F 'second clip' "$hist" >/dev/null; then
	ok "record stores a new clip"
else
	bad "record missed a new clip"
fi

printf 'other\n' >"$XCLIP_STORE"
bash "$helper" copy 0
if grep -F 'second clip' "$XCLIP_STORE" >/dev/null; then
	ok "copy restores the newest clip"
else
	bad "copy did not restore the newest clip: $(cat "$XCLIP_STORE")"
fi

UP_CLIPBOARD_ONCE=1 bash "$watch"
if grep -F 'second clip' "$hist" >/dev/null; then
	ok "the watcher records after a clipboard notice"
else
	bad "the watcher did not record"
fi

if grep -F 'up-clipboard-watch' "$ROOT/configs/i3/config" >/dev/null; then
	ok "the session starts the clipboard watcher"
else
	bad "i3 does not start the clipboard watcher"
fi

plugin="$ROOT/../upquick/plugins/clipboard/main.js"
if [ -f "$plugin" ] && grep -F 'clipboard-copy' "$plugin" >/dev/null; then
	ok "the clipboard plugin can copy a saved clip"
else
	bad "the clipboard UpQuick plugin is missing"
fi

if grep -F 'Clipboard' "$ROOT/../upquick/plugins/menu/main.js" >/dev/null; then
	ok "Setup lists Clipboard"
else
	bad "Setup does not list Clipboard"
fi

printf 'kept newline\n' >"$XCLIP_STORE"
bash "$helper" record
if python3 - "$hist" <<'PY'
import json, sys
last = ""
with open(sys.argv[1], encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        if line:
            last = json.loads(line).get("text", "")
raise SystemExit(0 if last == "kept newline\n" else 1)
PY
then
	ok "record keeps a trailing newline"
else
	bad "record dropped a trailing newline"
fi

printf 'other\n' >"$XCLIP_STORE"
bash "$helper" copy 0
if python3 - "$XCLIP_STORE" <<'PY'
import sys
raise SystemExit(0 if open(sys.argv[1], encoding="utf-8").read() == "kept newline\n" else 1)
PY
then
	ok "copy restores a trailing newline"
else
	bad "copy dropped a trailing newline: $(od -An -tx1 "$XCLIP_STORE")"
fi

mode_dir=$(stat -c '%a' "$HOME/.local/state/up")
mode_hist=$(stat -c '%a' "$hist")
if [ "$mode_dir" = 700 ] && [ "$mode_hist" = 600 ]; then
	ok "clipboard history is private to the user"
else
	bad "clipboard history modes are dir=$mode_dir file=$mode_hist"
fi

if [ "$fail" -ne 0 ]; then
	echo "clipboard: FAIL"
	exit 1
fi
echo "clipboard: OK"

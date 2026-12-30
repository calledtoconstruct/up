#!/bin/bash
# The desktop can show the installed Up Linux version.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail() {
    echo "FAIL $*" >&2
    exit 1
}

want=$(tr -d '[:space:]' < "$ROOT/version")
[ -n "$want" ] || fail "version file is empty"

got=$(UP_ROOT="$ROOT" bash "$ROOT/bin/up-version")
[ "$got" = "$want" ] || fail "up-version printed '$got', expected '$want'"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

help=$(UP_ROOT="$ROOT" bash "$ROOT/bin/up-version" --help) \
    || fail "up-version --help failed"
printf '%s\n' "$help" | grep -F 'Usage: up-version' >/dev/null \
    || fail "up-version --help did not print usage: $help"
printf '%s\n' "$help" | grep -F -- '--notify' >/dev/null \
    || fail "up-version --help did not mention --notify: $help"

if UP_ROOT="$ROOT" bash "$ROOT/bin/up-version" --nope >"$tmp/unknown.out" 2>"$tmp/unknown.err"; then
    fail "up-version accepted an unknown argument"
fi
grep -F 'Unknown option: --nope' "$tmp/unknown.err" >/dev/null \
    || fail "up-version unknown argument did not print a usage error: $(cat "$tmp/unknown.err")"
grep -F 'Usage: up-version' "$tmp/unknown.err" >/dev/null \
    || fail "up-version unknown argument did not print usage: $(cat "$tmp/unknown.err")"

missing_root="$tmp/missing-root"
mkdir -p "$missing_root"
if UP_ROOT="$missing_root" bash "$ROOT/bin/up-version" >"$tmp/missing.out" 2>"$tmp/missing.err"; then
    fail "up-version succeeded with a missing version file"
fi
missing_err=$(cat "$tmp/missing.err")
printf '%s\n' "$missing_err" | grep -F "version file not found at $missing_root/version" >/dev/null \
    || fail "up-version missing file message was unclear: $missing_err"
if printf '%s\n' "$missing_err" | grep -F 'No such file or directory' >/dev/null; then
    fail "up-version missing file printed a raw bash error: $missing_err"
fi

grep -F 'Version' "$ROOT/configs/scripts/system-menu.sh" >/dev/null \
    || fail "Setup menu does not list Version"

shown=$(UP_ROOT="$ROOT" UP_MENU_SYNC=1 bash "$ROOT/configs/scripts/system-menu.sh" --invoke setup/Version)
printf '%s\n' "$shown" | grep -F "$want" >/dev/null \
    || fail "Setup Version did not show $want: $shown"

upquick_root="${UPQUICK_ROOT:-$ROOT/../upquick}"
menu_js="$upquick_root/plugins/menu/main.js"
[ -f "$menu_js" ] || fail "UpQuick menu plugin not found at $menu_js"
grep -F 'action: "version"' "$menu_js" >/dev/null \
    || fail "UpQuick Setup list has no Version row"

cat >"$tmp/notify-send" <<'EOF'
#!/bin/bash
exit 1
EOF
chmod +x "$tmp/notify-send"
notified=$(PATH="$tmp:$PATH" UP_ROOT="$ROOT" bash "$ROOT/bin/up-version" --notify) \
    || fail "up-version --notify failed when the notification could not be shown"
[ "$notified" = "$want" ] || fail "up-version --notify printed '$notified', expected '$want'"

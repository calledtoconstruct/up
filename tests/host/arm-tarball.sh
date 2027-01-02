#!/bin/bash
# The aarch64 builder only uses an Arch Linux ARM tarball signed by the
# pinned build key, and replaces a cached tarball that is out of date.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 "$GNUPGHOME"
trap 'gpgconf --homedir "$tmp/pacman" --kill all >/dev/null 2>&1 || true; gpgconf --kill all >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

for who in good other; do
	gpg --batch --faked-system-time 20240101T000000 --passphrase '' --quick-gen-key "$who <$who@example.invalid>" ed25519 sign never >/dev/null 2>&1
done
gpg --batch --armor --export good@example.invalid >"$tmp/good.asc"
mkdir -m 700 "$tmp/pacman"
gpg --batch --export good@example.invalid | gpg --homedir "$tmp/pacman" --batch --import >/dev/null 2>&1
fpr=$(gpg --batch --with-colons --list-keys good@example.invalid | awk -F: '/^fpr/ {print $10; exit}')
echo "$fpr:6:" | gpg --homedir "$tmp/pacman" --batch --import-ownertrust >/dev/null 2>&1
gpg --batch --export other@example.invalid | gpg --homedir "$tmp/pacman" --batch --import >/dev/null 2>&1
for body in old new forged; do
	printf '%s' "$body" >"$tmp/$body"
	when=20260101T000000
	[ "$body" = old ] && when=20250101T000000
	who=good
	[ "$body" = forged ] && who=other
	gpg --batch --quiet --faked-system-time "$when" -u "$who@example.invalid" --detach-sign -o "$tmp/$body.sig" "$tmp/$body" 2>/dev/null
done

python3 -B - "$ROOT" "$tmp" <<'PY'
import importlib.util
import shutil
import subprocess
import sys
from pathlib import Path

root, tmp = Path(sys.argv[1]), Path(sys.argv[2])
spec = importlib.util.spec_from_file_location("up_vm_run_arm", root / "tests/vm/run-arm.py")
arm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(arm)
failed = []


def check(name, cond):
    print(("OK  " if cond else "FAIL ") + name)
    if not cond:
        failed.append(name)


mirrors = getattr(arm, "TARBALL_MIRRORS", ())
check("every tarball mirror uses HTTPS", bool(mirrors) and all(m.startswith("https://") for m in mirrors)
      and "http://" not in (root / "tests/vm/run-arm.py").read_text())
if failed:
    sys.exit(1)

key = arm.TARBALL_KEY
shown = subprocess.run(["gpg", "--batch", "--with-colons", "--show-keys", str(key)],
                       capture_output=True, text=True).stdout
fprs = [line.split(":")[9] for line in shown.splitlines() if line.startswith("fpr:")]
pubs = [line for line in shown.splitlines() if line.startswith("pub:")]
check("the pinned key is the Arch Linux ARM build key",
      len(pubs) == 1 and fprs[:1] == ["68B3537F39A313B3E574D06777193F152BDBE6A6"])
check("a tarball signed by another key is refused", not arm.tarball_signed(tmp / "new", tmp / "new.sig"))

arm.TARBALL_KEY = tmp / "good.asc"
cache = tmp / "cache"
cache.mkdir()
arm.cache_root = lambda: cache
cached = cache / arm.TARBALL_NAME
calls = []
served = {}
down = set()


def fetch(url, dest):
    calls.append(url)
    if any(url.startswith(m) for m in down):
        raise subprocess.CalledProcessError(22, "curl")
    body = next((b for m, b in served.items() if url.startswith(m)), served["body"])
    shutil.copyfile(tmp / (body + ".sig" if url.endswith(".sig") else body), dest)


arm.fetch = fetch


def ensure():
    calls.clear()
    try:
        return arm.ensure_tarball().read_text()
    except SystemExit:
        return None


served["body"] = "new"
check("a signed tarball downloads", ensure() == "new")
check("a current cached tarball is reused",
      ensure() == "new" and all(c.endswith(".sig") for c in calls))
cached.write_text("old")
check("a stale cached tarball is replaced", ensure() == "new")
down.add(mirrors[0])
check("the next mirror is used when one is down", len(mirrors) > 1 and ensure() == "new")
down.clear()
served[mirrors[0]] = "old"
check("a mirror that is behind does not replace a newer cache",
      ensure() == "new" and cached.read_text() == "new" and all(c.endswith(".sig") for c in calls))
served["body"] = "old"
check("mirrors that are all behind do not replace a newer cache",
      ensure() == "new" and cached.read_text() == "new")
served.clear()
served["body"] = "new"
served[mirrors[0]] = "old"
cached.write_text("broken")
check("the newest signed tarball is downloaded", ensure() == "new")
served.clear()
served["body"] = "forged"
check("a forged download does not replace the cache", ensure() == "new" and cached.read_text() == "new")
down.update(mirrors)
check("no reachable mirror stops the build", ensure() is None)
down.clear()
cached.unlink()
check("a forged tarball stops the build", ensure() is None and not cached.exists())

# Host tool packages come from pacman mirrors and must be signed too.
if not hasattr(arm, "package_signed"):
    check("host tool packages are verified", False)
    sys.exit(1)
arm.PACMAN_KEYRING = tmp / "pacman"
check("a package signed by a trusted key is accepted", arm.package_signed(tmp / "new", tmp / "new.sig"))
check("a changed package is refused", not arm.package_signed(tmp / "old", tmp / "new.sig"))

import io, tarfile
served_files = tmp / "pkgsrv"
served_files.mkdir()


def package(name, body, who="good"):
    path = served_files / name
    with tarfile.open(path, "w") as tar:
        info = tarfile.TarInfo("usr/bin/tool")
        info.size = len(body)
        tar.addfile(info, io.BytesIO(body))
    subprocess.run(["gpg", "--batch", "--yes", "-u", f"{who}@example.invalid", "--detach-sign",
                    "-o", str(path) + ".sig", str(path)], check=True)
    return path


def pkg_fetch(url, dest):
    calls.append(url)
    src = served_files / url.rsplit("/", 1)[-1]
    if not src.exists():
        raise subprocess.CalledProcessError(22, "curl")
    shutil.copyfile(src, dest)


arm.fetch = pkg_fetch
urls = []
arm.package_urls = lambda names: list(urls)


def extract():
    try:
        arm.extract_packages(["tool"])
        return (arm.tools_root() / "usr/bin/tool").read_bytes()
    except SystemExit:
        return None


package("tool-1.pkg.tar", b"one")
urls[:] = ["https://mirror.invalid/tool-1.pkg.tar"]
check("a signed tool package is extracted", extract() == b"one")
(arm.tools_root() / "usr/bin/tool").write_bytes(b"tampered")
check("extracted tools are rebuilt from verified packages", extract() == b"one")
(cache / "aarch64-tools/pkgs/tool-1.pkg.tar").write_bytes(b"corrupt")
check("a corrupt cached package is downloaded again", extract() == b"one")
package("tool-2.pkg.tar", b"two", "other")
urls[:] = ["https://mirror.invalid/tool-2.pkg.tar"]
check("a package from an untrusted key is refused", extract() is None)
urls[:] = ["http://mirror.invalid/tool-1.pkg.tar"]
check("a plain HTTP package mirror is refused", extract() is None)
urls[:] = ["file://" + str(served_files / "tool-1.pkg.tar")]
check("a signed package in the local pacman cache is accepted", extract() == b"one")

sys.exit(1 if failed else 0)
PY

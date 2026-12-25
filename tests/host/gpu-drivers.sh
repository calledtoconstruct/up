#!/bin/bash
# GPU drivers are chosen from the detected hardware and installed without a prompt.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail=0
ok() { printf 'OK  %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

helper="$ROOT/configs/scripts/gpu-drivers.sh"
if [ -x "$helper" ]; then
	ok "gpu-drivers.sh is executable"
else
	bad "gpu-drivers.sh is missing"
fi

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
if in_list nvidia-utils "$SYSTEM_PACKAGES" || in_list nvidia-utils "$ESSENTIAL_PACKAGES"; then
	bad "nvidia-utils is a default package"
else
	ok "nvidia-utils is not a default package"
fi

mkdir -p "$tmp/bin"
cat >"$tmp/bin/lspci" <<'EOF'
#!/bin/bash
cat "${FAKE_LSPCI:?}"
EOF
cat >"$tmp/bin/pacman" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${PACMAN_LOG:?}"
exit 0
EOF
chmod +x "$tmp/bin/lspci" "$tmp/bin/pacman"

write_pci() {
	printf '%s\n' "$2" >"$tmp/$1.pci"
}

write_pci intel '00:02.0 VGA compatible controller [0300]: Intel Corporation UHD Graphics 620 [8086:5917] (rev 07)'
write_pci amd '06:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Picasso [1002:15d8] (rev c2)'
write_pci virtio '00:01.0 VGA compatible controller [0300]: Red Hat, Inc. Virtio 1.0 GPU [1af4:1050] (rev 01)'
write_pci gtx1080 '01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP104 [GeForce GTX 1080] [10de:1b80] (rev a1)'
write_pci rtx3060 '01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GA106 [GeForce RTX 3060 Lite Hash Rate] [10de:2504] (rev a1)'
write_pci hybrid '00:02.0 VGA compatible controller [0300]: Intel Corporation UHD Graphics 620 [8086:5917] (rev 07)
01:00.0 3D controller [0302]: NVIDIA Corporation GA106 [GeForce RTX 3060] [10de:2520] (rev a1)'
write_pci hybrid1080 '00:02.0 VGA compatible controller [0300]: Intel Corporation UHD Graphics 620 [8086:5917] (rev 07)
01:00.0 3D controller [0302]: NVIDIA Corporation GP104 [GeForce GTX 1080] [10de:1b80] (rev a1)'

packages_for() {
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/$1.pci" "$helper" --packages
}

expect_has() {
	local name="$1"
	local pkgs="$2"
	shift 2
	local pkg
	for pkg in "$@"; do
		if printf '%s\n' "$pkgs" | grep -qw "$pkg"; then
			ok "$name includes $pkg"
		else
			bad "$name missing $pkg: $pkgs"
		fi
	done
}

expect_lacks() {
	local name="$1"
	local pkgs="$2"
	shift 2
	local pkg
	for pkg in "$@"; do
		if printf '%s\n' "$pkgs" | grep -qw "$pkg"; then
			bad "$name includes $pkg: $pkgs"
		else
			ok "$name does not include $pkg"
		fi
	done
}

if [ -x "$helper" ]; then
	intel=$(packages_for intel)
	expect_has intel "$intel" mesa vulkan-intel
	expect_lacks intel "$intel" nvidia-utils nvidia-open vulkan-radeon vulkan-virtio

	amd=$(packages_for amd)
	expect_has amd "$amd" mesa vulkan-radeon
	expect_lacks amd "$amd" nvidia-utils vulkan-intel

	virtio=$(packages_for virtio)
	expect_has virtio "$virtio" mesa vulkan-virtio
	expect_lacks virtio "$virtio" nvidia-utils nvidia-open nvidia-settings vulkan-intel vulkan-radeon

	gtx=$(packages_for gtx1080)
	expect_has gtx1080 "$gtx" mesa
	expect_lacks gtx1080 "$gtx" nvidia-utils nvidia-open nvidia-settings

	rtx=$(packages_for rtx3060)
	expect_has rtx3060 "$rtx" mesa nvidia-open nvidia-utils nvidia-settings
	expect_lacks rtx3060 "$rtx" vulkan-intel vulkan-radeon

	hybrid=$(packages_for hybrid)
	expect_has hybrid "$hybrid" mesa vulkan-intel nvidia-open nvidia-utils nvidia-settings

	: >"$tmp/pacman.log"
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/virtio.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot" "$helper" --install
	if grep -q 'vulkan-virtio' "$tmp/pacman.log" && ! grep -q 'nvidia-utils' "$tmp/pacman.log"; then
		ok "virtio install asks pacman for vulkan-virtio and not nvidia-utils"
	else
		bad "virtio install pacman log: $(cat "$tmp/pacman.log")"
	fi
	if [ -f "$tmp/sysroot/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		bad "virtio install wrote an NVIDIA Xorg file"
	else
		ok "virtio install leaves NVIDIA Xorg files out"
	fi

	: >"$tmp/pacman.log"
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/rtx3060.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-nvidia" "$helper" --install
	if grep -q 'nvidia-open' "$tmp/pacman.log" && grep -q 'nvidia-utils' "$tmp/pacman.log"; then
		ok "Turing install asks pacman for nvidia-open and nvidia-utils"
	else
		bad "Turing install pacman log: $(cat "$tmp/pacman.log")"
	fi
	if [ -f "$tmp/sysroot-nvidia/etc/modprobe.d/blacklist-nouveau.conf" ] \
		&& [ -f "$tmp/sysroot-nvidia/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		ok "Turing install writes nouveau blacklist and NVIDIA Xorg config"
	else
		bad "Turing install did not write NVIDIA config"
	fi

	: >"$tmp/pacman.log"
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/hybrid.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-hybrid" "$helper" --install
	if grep -q 'nvidia-open' "$tmp/pacman.log" && grep -q 'vulkan-intel' "$tmp/pacman.log"; then
		ok "hybrid install asks for Intel and NVIDIA packages"
	else
		bad "hybrid install pacman log: $(cat "$tmp/pacman.log")"
	fi
	if [ -f "$tmp/sysroot-hybrid/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		bad "hybrid install forced the NVIDIA Xorg driver"
	else
		ok "hybrid install leaves the Intel display driver in place"
	fi

	mkdir -p "$tmp/sysroot-hybrid-upgrade/etc/X11/xorg.conf.d"
	cp "$ROOT/configs/X11/xorg.conf.d/20-nvidia.conf" \
		"$tmp/sysroot-hybrid-upgrade/etc/X11/xorg.conf.d/20-nvidia.conf"
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/hybrid.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-hybrid-upgrade" "$helper" --configure
	if [ -f "$tmp/sysroot-hybrid-upgrade/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		bad "hybrid upgrade kept the stock NVIDIA Xorg file"
	else
		ok "hybrid upgrade removes the stock NVIDIA Xorg file"
	fi

	mkdir -p "$tmp/sysroot-hybrid1080/etc/X11/xorg.conf.d"
	cp "$ROOT/configs/X11/xorg.conf.d/20-nvidia.conf" \
		"$tmp/sysroot-hybrid1080/etc/X11/xorg.conf.d/20-nvidia.conf"
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/hybrid1080.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-hybrid1080" "$helper" --configure
	if [ -f "$tmp/sysroot-hybrid1080/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		bad "older hybrid upgrade kept the stock NVIDIA Xorg file"
	else
		ok "older hybrid upgrade removes the stock NVIDIA Xorg file"
	fi

	cat >"$tmp/bin/pacman" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${PACMAN_LOG:?}"
exit 1
EOF
	chmod +x "$tmp/bin/pacman"
	mkdir -p "$tmp/sysroot-hybrid-fail/etc/X11/xorg.conf.d"
	cp "$ROOT/configs/X11/xorg.conf.d/20-nvidia.conf" \
		"$tmp/sysroot-hybrid-fail/etc/X11/xorg.conf.d/20-nvidia.conf"
	if PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/hybrid.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-hybrid-fail" "$helper" --install; then
		bad "a failed GPU package install was treated as success"
	else
		ok "a failed GPU package install is reported"
	fi
	if [ -f "$tmp/sysroot-hybrid-fail/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		bad "a failed GPU package install left the stock NVIDIA Xorg file"
	else
		ok "a failed GPU package install still removes the stock NVIDIA Xorg file"
	fi
	mkdir -p "$tmp/sysroot-nvidia-fail"
	if PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/rtx3060.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-nvidia-fail" "$helper" --install; then
		bad "a failed NVIDIA package install was treated as success"
	else
		ok "a failed NVIDIA package install is reported"
	fi
	if [ -f "$tmp/sysroot-nvidia-fail/etc/modprobe.d/blacklist-nouveau.conf" ] \
		|| [ -f "$tmp/sysroot-nvidia-fail/etc/X11/xorg.conf.d/20-nvidia.conf" ]; then
		bad "a failed NVIDIA package install still configured the NVIDIA display driver"
	else
		ok "a failed NVIDIA package install leaves nouveau and the display driver alone"
	fi
	cat >"$tmp/bin/pacman" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"${PACMAN_LOG:?}"
exit 0
EOF
	chmod +x "$tmp/bin/pacman"

	mkdir -p "$tmp/sysroot-keep/etc/X11/xorg.conf.d"
	printf 'local nvidia edit\n' >"$tmp/sysroot-keep/etc/X11/xorg.conf.d/20-nvidia.conf"
	PATH="$tmp/bin:$PATH" FAKE_LSPCI="$tmp/rtx3060.pci" PACMAN_LOG="$tmp/pacman.log" \
		UP_GPU_SYSROOT="$tmp/sysroot-keep" "$helper" --configure
	if grep -q 'local nvidia edit' "$tmp/sysroot-keep/etc/X11/xorg.conf.d/20-nvidia.conf"; then
		ok "an existing NVIDIA Xorg file is left in place"
	else
		bad "configure overwrote a local NVIDIA Xorg file"
	fi
else
	bad "cannot check GPU package choice without gpu-drivers.sh"
fi

if grep -q 'gpu-drivers.sh' "$ROOT/setup.sh" && ! grep -q 'nvidia_drivers' "$ROOT/setup.sh"; then
	ok "setup installs detected GPU drivers without an NVIDIA question"
else
	bad "setup still uses the NVIDIA question"
fi

if grep -q 'Install proprietary NVIDIA drivers' "$ROOT/configs/scripts/input-watcher.sh"; then
	bad "guided install still asks about NVIDIA drivers"
else
	ok "guided install does not ask about NVIDIA drivers"
fi

mig="$ROOT/migrations/008-gpu-drivers.sh"
if [ -x "$mig" ] && grep -q 'gpu-drivers.sh' "$mig"; then
	ok "migration 008 installs detected GPU drivers"
else
	bad "migration 008 does not install detected GPU drivers"
fi

if grep -q 'gpu-drivers.sh' "$ROOT/bin/up-update"; then
	ok "up-update installs detected GPU drivers"
else
	bad "up-update does not install detected GPU drivers"
fi

if [ "$fail" -ne 0 ]; then
	echo "gpu-drivers: FAIL"
	exit 1
fi
echo "gpu-drivers: OK"

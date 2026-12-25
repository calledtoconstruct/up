#!/bin/bash
# Existing installs get drivers for the GPUs they actually have.
set -euo pipefail

echo "=== Migration 008: automatic GPU drivers ==="

UP_ROOT="${UP_ROOT:-/usr/local/share/up}"
bash "$UP_ROOT/configs/scripts/gpu-drivers.sh" --install

echo "GPU drivers installed"

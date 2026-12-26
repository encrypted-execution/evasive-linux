#!/usr/bin/env bash
#
# scripts/run-qemu.sh — boot the evasive-linux demo image. The init
# script inside the initramfs runs the demo and powers off.
#
# License: Apache-2.0

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

TIMEOUT="${TIMEOUT:-90}"
MEM="${MEM:-2G}"
SMP="${SMP:-4}"
KERNEL="${KERNEL:-build/bzImage}"
INITRD="${INITRD:-build/rootfs.cpio.gz}"
# no_hash_pointers makes %px and %p print raw kernel addresses, which
# we need for demo 02 (proving two patches land at distinct addresses).
APPEND="${APPEND:-console=ttyS0 panic=5 loglevel=7 no_hash_pointers}"

# Resolve one executable path, never an unquoted command string.
if command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT_BIN="$(command -v gtimeout)"
elif command -v timeout >/dev/null 2>&1; then
    TIMEOUT_BIN="$(command -v timeout)"
else
    echo "Neither gtimeout nor timeout found. Install coreutils." >&2
    exit 1
fi

exec "${TIMEOUT_BIN}" "${TIMEOUT}" qemu-system-x86_64 \
    -m "${MEM}" \
    -smp "${SMP}" \
    -kernel "${KERNEL}" \
    -initrd "${INITRD}" \
    -append "${APPEND}" \
    -nographic -no-reboot -accel tcg

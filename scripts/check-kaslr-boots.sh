#!/usr/bin/env bash
#
# scripts/check-kaslr-boots.sh — prove KASLR re-randomizes the kernel
# base across boots, without chance failures.
#
#   check-kaslr-boots.sh FIRST_LOG [MAX_BOOTS]
#
# FIRST_LOG is the log of a boot that already happened (CI's protected
# demo-03 boot). We boot again (same KERNEL/INITRD/APPEND env as
# run-qemu.sh) until some boot's kernel _text differs from an earlier
# one, up to MAX_BOOTS total boots (default 3). With ~9 bits of KASLR
# entropy two boots collide ~1/500 of the time; three all-equal boots
# by chance is ~1/250,000. Fails only if EVERY boot has the same base
# (or a boot's _text can't be read), e.g. when booted with nokaslr.
# RUN_QEMU overrides the boot command (used to unit-test the retry).
#
# License: Apache-2.0

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIRST_LOG="${1:?first boot log}"
MAX_BOOTS="${2:-3}"

text_of() {
    { grep -aoE "_text this boot: [0-9a-f]{16}" "$1" || true; } | awk '{print $NF}' | tail -1
}

T=$(text_of "${FIRST_LOG}")
if [ -z "${T}" ]; then
    echo "FAIL: no '_text this boot' line in ${FIRST_LOG}"; exit 1
fi
echo "boot 1 _text=${T} (${FIRST_LOG})"
SEEN="${T}"

for n in $(seq 2 "${MAX_BOOTS}"); do
    LOG="${REPO_ROOT}/build/qemu-03-boot${n}.log"
    bash "${RUN_QEMU:-${REPO_ROOT}/scripts/run-qemu.sh}" > "${LOG}" 2>&1 || true
    T=$(text_of "${LOG}")
    if [ -z "${T}" ]; then
        echo "FAIL: boot ${n} printed no '_text this boot' line (${LOG})"
        tail -20 "${LOG}"; exit 1
    fi
    echo "boot ${n} _text=${T} (${LOG})"
    for prev in ${SEEN}; do
        if [ "${T}" != "${prev}" ]; then
            echo "KASLR across boots: PASS (bases differ after ${n} boots)"
            exit 0
        fi
    done
    SEEN="${SEEN} ${T}"
done

echo "FAIL: kernel base identical across all ${MAX_BOOTS} boots (${SEEN}) -- KASLR not re-randomizing"
exit 1

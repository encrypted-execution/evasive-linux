#!/usr/bin/env bash
# Require an exact, fully completed demo-01 patch/revert/unload cycle.

set -euo pipefail
LOG="${1:?demo-01 log file}"
FAILS=0

need()
{
    if grep -Eq -- "$2" "${LOG}"; then
        echo "  ok    $1"
    else
        echo "  FAIL  $1 (missing: $2)"
        FAILS=$((FAILS + 1))
    fi
}

need "real baseline captured" "\[1\] Capture real baseline"
need "patched output observed" "\[3\] Patched output: this has been live patched"
need "exact baseline/final equality and absent patched output" "\[DEMO01\] baseline_final=exact patched_after_revert=absent transition=complete unload=complete"
need "module unloaded" "\[6\] Unload completed patch module"
need "demo reached shutdown" "Demo complete"
if grep -Eq "\[DEMO01\] FAIL:|checks failed|BUG: |Oops:|KASAN:" "${LOG}"; then
    echo "  FAIL  demo log contains a failure/fault"
    FAILS=$((FAILS + 1))
fi

if [ "${FAILS}" -ne 0 ]; then
    echo "demo-01: FAIL (${FAILS} checks)"
    exit 1
fi
echo "demo-01: PASS"

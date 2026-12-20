#!/usr/bin/env bash
#
# scripts/assert-demo-03.sh — CI assertions for demo 03, usable locally.
#
#   assert-demo-03.sh success  LOG   protected system works as expected
#   assert-demo-03.sh negative LOG   protected system stops both injections
#   assert-demo-03.sh control  LOG   unprotected control boot: both
#                                    injections must SUCCEED (proves the
#                                    negative test is able to fail)
#
# License: Apache-2.0

set -euo pipefail
MODE="${1:?mode: success|negative|control}"
LOG="${2:?log file}"
FAILS=0

need() {  # need "<description>" <grep -E pattern>
    if grep -Eq -- "$2" "${LOG}"; then
        echo "  ok    $1"
    else
        echo "  FAIL  $1   (no match for: $2)"; FAILS=$((FAILS + 1))
    fi
}
forbid() {  # forbid "<description>" <grep -E pattern>
    if grep -Eq -- "$2" "${LOG}"; then
        echo "  FAIL  $1   (found: $(grep -E -m1 -- "$2" "${LOG}"))"; FAILS=$((FAILS + 1))
    else
        echo "  ok    $1"
    fi
}

case "${MODE}" in
success)
    echo "SUCCESS test (protected system works): ${LOG}"
    need "booted in protected mode" "\[MODE\] protected"
    for nn in 01 02 03 04 05; do
        need "lp_${nn} loaded and announced placement" "evasive-linux lp_${nn}: new_func at"
    done
    for nn in 02 03 04 05; do
        need "lp_${nn} armed its honey-trap" "evasive-linux lp_${nn}: HONEY-TRAP armed at"
    done
    N=$(grep -o "evasive-linux lp_0[1-5]: new_func at [0-9a-f]*" "${LOG}" \
          | awk '{print $NF}' | sort -u | wc -l | tr -d ' ')
    if [ "${N}" -eq 5 ]; then echo "  ok    5 pairwise-distinct placements"
    else echo "  FAIL  expected 5 distinct placements, got ${N}"; FAILS=$((FAILS + 1)); fi
    need "legit caller reaches the current generation (lp_05)" "\[SUCCESS\] legit caller reaches current generation: OK"
    need "userland workload correct" "\[SUCCESS\] userland workload: OK"
    need "demo ran to completion" "Demo complete"
    forbid "no kernel oops" "BUG: |Oops:"
    ;;
negative)
    echo "NEGATIVE test (protected system stops injection): ${LOG}"
    need "KASLR in effect at runtime" "KASLR: ACTIVE"
    need "honey-trap fired on stale pointer" "HONEY-TRAP: superseded patch 02 hit at .*caller=attacker_thread"
    need "stale call returned -EACCES with no stale output" "attacker: call to [0-9a-f]+ returned -13, stale code output: ''"
    need "verdict: stale-pointer injection BLOCKED" "\[NEGATIVE\] stale-pointer injection: BLOCKED"
    forbid "superseded code did not run" "stale code output: 'evasive-linux"
    need "verdict: hardcoded-layout read DEFEATED" "\[NEGATIVE\] hardcoded-layout read: DEFEATED"
    forbid "kernel memory not readable at published address" "layout-attacker: read at .* OK: 'Linux version"
    forbid "no kernel oops" "BUG: |Oops:"
    ;;
control)
    echo "CONTROL (unprotected boot; injections must succeed): ${LOG}"
    need "booted in unprotected control mode" "\[MODE\] UNPROTECTED"
    need "KASLR off in control" "KASLR: NOT IN EFFECT"
    need "stale call executed superseded code" "attacker: call to [0-9a-f]+ returned 0, stale code output: 'evasive-linux lp_01"
    need "verdict: stale-pointer injection SUCCEEDED" "\[NEGATIVE\] stale-pointer injection: SUCCEEDED"
    need "hardcoded-address read hit linux_banner" "layout-attacker: read at .* OK: 'Linux version"
    need "verdict: hardcoded-layout read SUCCEEDED" "\[NEGATIVE\] hardcoded-layout read: SUCCEEDED"
    # And the negative test itself must reject this log.
    if bash "$0" negative "${LOG}" >/dev/null 2>&1; then
        echo "  FAIL  negative test PASSED on the unprotected boot (it cannot fail)"; FAILS=$((FAILS + 1))
    else
        echo "  ok    negative test correctly FAILS on the unprotected boot"
    fi
    ;;
*) echo "unknown mode ${MODE}" >&2; exit 2 ;;
esac

if [ "${FAILS}" -ne 0 ]; then
    echo "${MODE}: FAIL (${FAILS} check(s))"; exit 1
fi
echo "${MODE}: PASS"

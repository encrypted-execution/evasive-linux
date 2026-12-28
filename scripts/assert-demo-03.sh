#!/usr/bin/env bash
# CI assertions for protected, control, and failure-injection demo-03 logs.

set -euo pipefail
MODE="${1:?mode: success|negative|control|fault}"
LOG="${2:?log file}"
FAILS=0
GENERATIONS="${3:-8}"
case "${GENERATIONS}" in
    ''|*[!0-9]*) echo "generation count must be a positive integer" >&2; exit 2 ;;
esac
if [ "${GENERATIONS}" -lt 2 ]; then
    echo "generation count must be at least 2" >&2
    exit 2
fi
LAST_GEN=$(printf '%02d' "${GENERATIONS}")
PREV_GEN=$(printf '%02d' "$((GENERATIONS - 1))")

need()
{
    if grep -Eq -- "$2" "${LOG}"; then
        echo "  ok    $1"
    else
        echo "  FAIL  $1   (no match for: $2)"
        FAILS=$((FAILS + 1))
    fi
}

forbid()
{
    if grep -Eq -- "$2" "${LOG}"; then
        echo "  FAIL  $1   (found: $(grep -E -m1 -- "$2" "${LOG}"))"
        FAILS=$((FAILS + 1))
    else
        echo "  ok    $1"
    fi
}

case "${MODE}" in
success)
    echo "SUCCESS test (protected system works): ${LOG}"
    need "protected boot" "\[MODE\] protected"
    need "all four vCPUs online" "\[ENV\] online CPUs: 0-3"
    for nn in $(seq -f '%02g' 1 "${GENERATIONS}"); do
        need "lp_${nn} announces its placement" "evasive-linux lp_${nn}: new_func at"
        need "lp_${nn} converged and healthy" "\[Gen ${nn}\] health .*state=ready.*transition_complete=1.*timed_out=0.*optimized=0"
    done
    for nn in $(seq -f '%02g' 2 "${GENERATIONS}"); do
        need "lp_${nn} trap armed" "evasive-linux lp_${nn}: HONEY-TRAP armed at"
    done
    for nn in $(seq -f '%02g' 1 "$((GENERATIONS - 2))"); do
        need "lp_${nn} reclaimed after later convergence" "\[RETIRE\] lp_${nn} unloaded after lp_"
    done
    LP_PREV=$(grep "evasive-linux lp_${PREV_GEN}: new_func at" "${LOG}" | awk '{print $NF}' | tail -1)
    LP_LAST=$(grep "evasive-linux lp_${LAST_GEN}: new_func at" "${LOG}" | awk '{print $NF}' | tail -1)
    if [ -n "${LP_PREV}" ] && [ -n "${LP_LAST}" ] && [ "${LP_PREV}" != "${LP_LAST}" ]; then
        echo "  ok    ${PREV_GEN}/${LAST_GEN} have distinct adjacent placements"
    else
        echo "  FAIL  adjacent ${PREV_GEN}/${LAST_GEN} placements are missing or identical"
        FAILS=$((FAILS + 1))
    fi
    need "unbounded mode is available" "\[SCHEDULER\] evasive_cycles=[0-9]+ interval_ms="
    need "only current and predecessor remain after reclamation" "\[RESIDENT\] live_generation_modules=2 current=lp_${LAST_GEN} trapped_predecessor=lp_${PREV_GEN}"
    need "optimized mock rejected/unoptimized accepted" "probe-health controls optimized=reject unoptimized=accept"
    need "SMP readers spanned live transitions without rejection" "\[STRESS\] multi-vCPU legitimate in-transition calls: OK calls=[1-9][0-9]* transition_observations=[1-9][0-9]* rejected=0"
    need "legitimate reader reaches lp_${LAST_GEN}" "\[SUCCESS\] legit caller reaches current generation: OK"
    need "userland workload correct" "\[SUCCESS\] userland workload: OK"
    need "unload only after completed disable" "\[CLEANUP\] lp_${LAST_GEN} transition=complete"
    need "all module unloads complete" "\[CLEANUP\] unload=complete"
    need "all in-guest controls passed" "\[DEMO03\] all in-guest assertions: PASS"
    need "demo ran to completion" "Demo complete"
    forbid "no optimized-probe health failure" "state=optimized-probe"
    forbid "no kernel fault" "BUG: |Oops:|KASAN:|KCSAN:"
    ;;
negative)
    echo "NEGATIVE test (protected system stops injections): ${LOG}"
    need "KASLR in effect" "KASLR: ACTIVE"
    for phase in single immediate-unload delayed-unload repeated; do
        need "${phase} ran with an exact persistent hit delta" "\[ATTACKER_TEST\] phase=${phase} .*hit_delta="
    done
    need "single stale call returned -EACCES with no stale output" "attacker: call to [0-9a-f]+ returned -13, stale code output: ''"
    need "64 repeated stale calls all blocked" "\[ATTACKER_TEST\] phase=repeated calls=64 rejected=64 succeeded=0 other=0 done=1 .*hit_delta=64"
    need "four delayed-unload calls all blocked" "\[ATTACKER_TEST\] phase=delayed-unload calls=4 rejected=4 succeeded=0 other=0 done=1 .*hit_delta=4"
    need "hit counter survived every repeated hit" "\[TRAP_STATUS\].*state=ready.*hits=70.*unexpected_post_hits=0.*sequence=70 caller=0x[0-9a-f]+"
    need "stale-call verdict is blocked" "\[NEGATIVE\] stale-pointer injection: BLOCKED"
    need "hardcoded-layout read defeated" "\[NEGATIVE\] hardcoded-layout read: DEFEATED"
    forbid "no stale body output in protected mode" "stale code output: 'evasive-linux"
    forbid "no published-address banner leak" "layout-attacker: read at .* OK: 'Linux version"
    forbid "no synchronous symbolizing hit logs" "HONEY-TRAP: superseded"
    forbid "no health failure" "HEALTH FAILED|state=arm-failed|state=transition-timeout"
    forbid "no kernel fault" "BUG: |Oops:|KASAN:|KCSAN:"
    ;;
continuous)
    echo "CONTINUOUS stream (default unlimited scheduler continues beyond 12): ${LOG}"
    need "default has no generation limit" "\[SCHEDULER\] evasive_cycles=0 interval_ms=[0-9]+"
    need "unbounded stream entered" "\[CONTINUOUS\] no generation limit"
    need "generation 12 is active and healthy" "\[Gen 12\] health .*state=ready.*transition_complete=1.*timed_out=0.*optimized=0"
    need "generation 11 retired after generation 12 converged" "\[RETIRE\] lp_10 unloaded after lp_12 convergence"
    need "generation 10 retired after generation 11 converged" "\[RETIRE\] lp_09 unloaded after lp_11 convergence"
    need "residency measured beyond generation 12" "\[RESIDENT\] live_generation_modules=2 current=lp_1[2-9] trapped_predecessor=lp_[0-9]+"
    if grep "\[RESIDENT\]" "${LOG}" | grep -Ev "live_generation_modules=(1 current=lp_01|2 current=lp_[0-9]+)" >/dev/null; then
        echo "  FAIL  a resident-set observation held more than current+predecessor"
        FAILS=$((FAILS + 1))
    fi
    LP11=$(grep "evasive-linux lp_11: new_func at" "${LOG}" | awk '{print $NF}' | tail -1)
    LP12=$(grep "evasive-linux lp_12: new_func at" "${LOG}" | awk '{print $NF}' | tail -1)
    if [ -n "${LP11}" ] && [ -n "${LP12}" ] && [ "${LP11}" != "${LP12}" ]; then
        echo "  ok    unbounded adjacent placements differ"
    else
        echo "  FAIL  lp_11/lp_12 placement evidence is missing or repeated"
        FAILS=$((FAILS + 1))
    fi
    forbid "stream did not self-terminate" "Demo complete"
    forbid "no scheduler failure" "\[FAIL\]|HEALTH FAILED|state=arm-failed|state=transition-timeout"
    forbid "no kernel fault" "BUG: |Oops:|KASAN:|KCSAN:"
    ;;
spacer-fault)
    echo "SPACER PREPARATION FAILURE (already loaded spacers must drain): ${LOG}"
    need "one spacer really loaded before injection" "\[SPACER_FAULT\] sp01 present before injected cleanup=1"
    need "second spacer load interrupted" "\[SPACER_FAULT\] injected load failure at sp02"
    need "prior spacer reclaimed" "\[RECLAIM\] sp01 references-drained attempts="
    need "spacer identities removed" "\[SPACER_FAULT\] both generation-independent spacer identities absent"
    need "spacer files removed" "\[SPACER_FAULT\] spacer carrier files removed"
    need "no-leak verdict passes" "\[SPACER_FAULT\] injected batch cleanup and no-leak control: PASS"
    forbid "no spacer or lifecycle failure" "\[FAIL\]|HEALTH FAILED|Oops:|BUG:"
    ;;
control)
    echo "CONTROL (unprotected; both injections must succeed): ${LOG}"
    need "unprotected control boot" "\[MODE\] UNPROTECTED"
    need "all four control vCPUs online" "\[ENV\] online CPUs: 0-3"
    need "KASLR off" "KASLR: NOT IN EFFECT"
    need "SMP control readers also succeed" "\[STRESS\].*rejected=0"
    need "stale body executes in control" "attacker: call to [0-9a-f]+ returned 0, stale code output: 'evasive-linux lp_07"
    need "64 repeated stale-body calls succeed" "\[ATTACKER_TEST\] phase=repeated calls=64 rejected=0 succeeded=64 other=0 done=1 .*hit_delta=0"
    need "no trap hits accumulated in control" "\[TRAP_STATUS\].*hits=0.*sequence=0 caller=0x(\(nil\)|0{16})"
    need "hardcoded read sees Linux banner" "layout-attacker: read at .* OK: 'Linux version"
    need "both control verdicts are positive" "\[NEGATIVE\] hardcoded-layout read: SUCCEEDED"
    forbid "no protected trap arm in control" "HONEY-TRAP armed at"
    if bash "$0" negative "${LOG}" >/dev/null 2>&1; then
        echo "  FAIL  negative test PASSED on the unprotected control"
        FAILS=$((FAILS + 1))
    else
        echo "  ok    protected negative assertions correctly FAIL on control"
    fi
    ;;
fault)
    echo "REGISTRATION/ARM FAILURE controls: ${LOG}"
    need "real invalid registration rejected" "\[FAULT\] invalid registration rejected before livepatch commit"
    need "failed prevalidation left no new patch" "\[FAULT\] registration failure left no lp_02 livepatch/module"
    need "previous generation preserved before commit" "\[FAULT\] previous generation preserved after registration failure"
    need "post-convergence arm failure is terminal" "\[FAULT\] post-convergence arm failure is terminal and not GENERATION_READY"
    need "unhealthy replacement is not apparently operational" "\[FAULT\] unhealthy committed replacement refuses legitimate output"
    need "disable completed before fault cleanup" "\[CLEANUP\] lp_02 transition=complete"
    need "both fault-injection controls passed" "\[FAULT\] registration-failure and arm-health controls: PASS"
    forbid "no injected arm false readiness" "evasive-linux lp_02: transition complete; GENERATION_READY"
    forbid "no unexpected in-guest fault failure" "\[FAIL\]|\[FAULT\].*: FAIL"
    forbid "no kernel fault" "BUG: |Oops:|KASAN:|KCSAN:"
    ;;
*)
    echo "unknown mode ${MODE}" >&2
    exit 2
    ;;
esac

if [ "${FAILS}" -ne 0 ]; then
    echo "${MODE}: FAIL (${FAILS} check(s))"
    exit 1
fi
echo "${MODE}: PASS"

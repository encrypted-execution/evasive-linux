#!/usr/bin/env bash
# Feasible host validation only; QEMU jobs provide runtime proof.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
TEST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/evasive-static.XXXXXX")
trap 'rm -rf "${TEST_TMP}"' EXIT

bash -n scripts/*.sh
CC_BIN="${CC:-cc}"
"${CC_BIN}" -std=c99 -Wall -Wextra -Werror -Ilivepatches \
    tests/lifecycle_policy_test.c -o "${TEST_TMP}/lifecycle-policy"
"${TEST_TMP}/lifecycle-policy"
"${CC_BIN}" -std=c99 -Wall -Wextra -Werror \
    scripts/instantiate-lp.c -o "${TEST_TMP}/instantiate-lp"
python3 tests/instantiator_policy_test.py "${TEST_TMP}"
python3 tests/offset_analysis_test.py "${TEST_TMP}" "${REPO_ROOT}"
python3 tests/repository_checks.py "${REPO_ROOT}"
python3 tests/paper_evidence_test.py "${TEST_TMP}" "${REPO_ROOT}"

SUCCESS_LOG="${TEST_TMP}/demo-03-success-08.log"
printf '[MODE] protected\n[ENV] online CPUs: 0-3\n[SCHEDULER] evasive_cycles=8 interval_ms=25\n' > "${SUCCESS_LOG}"
for nn in $(seq -f '%02g' 1 8); do
    printf 'evasive-linux lp_%s: new_func at ffffffffc1%s000\n' "${nn}" "${nn}" >> "${SUCCESS_LOG}"
    printf '[Gen %s] health name=lp_%s state=ready transition_complete=1 timed_out=0 optimized=0\n' "${nn}" "${nn}" >> "${SUCCESS_LOG}"
done
for nn in $(seq -f '%02g' 2 8); do
    printf 'evasive-linux lp_%s: HONEY-TRAP armed at ffffffffc0%s000\n' "${nn}" "$((10#${nn} - 1))" >> "${SUCCESS_LOG}"
done
for nn in $(seq -f '%02g' 1 6); do
    printf '[RETIRE] lp_%s unloaded after lp_08 convergence\n' "${nn}" >> "${SUCCESS_LOG}"
done
cat >> "${SUCCESS_LOG}" <<'EOF'
[RESIDENT] live_generation_modules=2 current=lp_08 trapped_predecessor=lp_07
probe-health controls optimized=reject unoptimized=accept
[STRESS] multi-vCPU legitimate in-transition calls: OK calls=80 transition_observations=20 rejected=0
[SUCCESS] legit caller reaches current generation: OK
[SUCCESS] userland workload: OK
[CLEANUP] lp_08 transition=complete
[CLEANUP] unload=complete
[DEMO03] all in-guest assertions: PASS
Demo complete
EOF
bash scripts/assert-demo-03.sh success "${SUCCESS_LOG}"
sed 's/lp_01/lp_1/g; s/\[Gen 01\]/[Gen 1]/' "${SUCCESS_LOG}" \
    > "${TEST_TMP}/demo-03-success-missing-zero.log"
if bash scripts/assert-demo-03.sh success "${TEST_TMP}/demo-03-success-missing-zero.log" >/dev/null 2>&1; then
    echo "FAIL: demo-03 success accepted missing lp_01 evidence" >&2
    exit 1
fi
echo "demo-03 padded generation and missing-zero negative control: PASS"

cat > "${TEST_TMP}/demo-01-good.log" <<'EOF'
[1] Capture real baseline
[3] Patched output: this has been live patched
[6] Unload completed patch module
[DEMO01] baseline_final=exact patched_after_revert=absent transition=complete unload=complete
Demo complete
EOF
bash scripts/assert-demo-01.sh "${TEST_TMP}/demo-01-good.log"
sed 's/baseline_final=exact/baseline_final=different/' \
    "${TEST_TMP}/demo-01-good.log" > "${TEST_TMP}/demo-01-reverted-bad.log"
if bash scripts/assert-demo-01.sh "${TEST_TMP}/demo-01-reverted-bad.log" >/dev/null 2>&1; then
    echo "FAIL: demo-01 assertions accepted a missing exact-equality proof" >&2
    exit 1
fi
echo "demo-01 corrupted-revert negative control: PASS"

cat > "${TEST_TMP}/fault-good.log" <<'EOF'
[FAULT] invalid registration rejected before livepatch commit
[FAULT] registration failure left no lp_02 livepatch/module
[FAULT] previous generation preserved after registration failure
[FAULT] post-convergence arm failure is terminal and not GENERATION_READY
[FAULT] unhealthy committed replacement refuses legitimate output
[CLEANUP] lp_02 transition=complete
[FAULT] registration-failure and arm-health controls: PASS
EOF
bash scripts/assert-demo-03.sh fault "${TEST_TMP}/fault-good.log"
sed 's/previous generation preserved/previous generation changed/' \
    "${TEST_TMP}/fault-good.log" > "${TEST_TMP}/fault-bad.log"
if bash scripts/assert-demo-03.sh fault "${TEST_TMP}/fault-bad.log" >/dev/null 2>&1; then
    echo "FAIL: fault assertions accepted a lost previous-generation control" >&2
    exit 1
fi
echo "registration/arm corrupted-evidence negative control: PASS"
cat > "${TEST_TMP}/continuous-good.log" <<'EOF'
[SCHEDULER] evasive_cycles=0 interval_ms=1 (0 means no generation limit)
[CONTINUOUS] no generation limit; lp_NN instances continue until stopped
[RETIRE] lp_09 unloaded after lp_11 convergence
[RETIRE] lp_10 unloaded after lp_12 convergence
evasive-linux lp_11: new_func at ffffffffc0028176
evasive-linux lp_12: new_func at ffffffffc0030176
[Gen 12] health name=lp_12 state=ready transition_complete=1 timed_out=0 registered=1 armed=1 optimized=0 error=0 hits=0 unexpected_post_hits=0
[RESIDENT] live_generation_modules=2 current=lp_12 trapped_predecessor=lp_11
EOF
bash scripts/assert-demo-03.sh continuous "${TEST_TMP}/continuous-good.log"
sed 's/state=ready/state=failed/' "${TEST_TMP}/continuous-good.log" > "${TEST_TMP}/continuous-bad.log"
if bash scripts/assert-demo-03.sh continuous "${TEST_TMP}/continuous-bad.log" >/dev/null 2>&1; then
    echo "FAIL: unbounded assertions accepted an unhealthy generation" >&2
    exit 1
fi
echo "continuous corrupted-health negative control: PASS"
cat > "${TEST_TMP}/spacer-fault-good.log" <<'EOF'
[SPACER_FAULT] sp01 present before injected cleanup=1
[SPACER_FAULT] injected load failure at sp02
[RECLAIM] sp01 references-drained attempts=1
[SPACER_FAULT] both generation-independent spacer identities absent
[SPACER_FAULT] spacer carrier files removed
[SPACER_FAULT] injected batch cleanup and no-leak control: PASS
EOF
bash scripts/assert-demo-03.sh spacer-fault "${TEST_TMP}/spacer-fault-good.log"
sed 's/carrier files removed/carrier files retained/' \
    "${TEST_TMP}/spacer-fault-good.log" > "${TEST_TMP}/spacer-fault-bad.log"
if bash scripts/assert-demo-03.sh spacer-fault "${TEST_TMP}/spacer-fault-bad.log" >/dev/null 2>&1; then
    echo "FAIL: spacer assertions accepted a leaked carrier file" >&2
    exit 1
fi
echo "spacer leaked-carrier negative control: PASS"
bash tests/artifact-manifest-policy-test.sh
echo "Static/unit validation: PASS (no SMP or runtime-fault coverage claimed)"

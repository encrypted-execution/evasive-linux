#!/usr/bin/env bash
# Verify module-facing assumptions against byte-pinned Linux 6.6.30 sources.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
API_ROOT="${1:-${REPO_ROOT}/build/kernel-api/linux-6.6.30}"
FILES=(
    include/linux/livepatch.h
    include/linux/kprobes.h
    kernel/livepatch/core.c
    kernel/livepatch/transition.c
    kernel/kprobes.c
    arch/x86/kernel/kprobes/ftrace.c
)

if [ ! -f "${API_ROOT}/Makefile" ]; then
    mkdir -p "${API_ROOT}"
    for file in "${FILES[@]}"; do
        mkdir -p "${API_ROOT}/$(dirname "${file}")"
        curl --fail --location --silent --show-error --retry 3 \
            "https://raw.githubusercontent.com/gregkh/linux/v6.6.30/${file}" \
            --output "${API_ROOT}/${file}"
    done
fi
(
    cd "${API_ROOT}"
    sha256sum -c "${REPO_ROOT}/provenance/linux-6.6.30-api.sha256"
)

need()
{
    local description="$1"
    local file="$2"
    local text="$3"
    if ! grep -Fq -- "${text}" "${API_ROOT}/${file}"; then
        echo "FAIL: ${description}" >&2
        exit 1
    fi
    echo "ok: ${description}"
}

# Upstream convergence and generation exclusion, not polling/sleep guesses.
need "klp_enable_patch is the public registration/enable API" include/linux/livepatch.h 'int klp_enable_patch(struct klp_patch *);'
need "enable rejects an overlapping transition" kernel/livepatch/core.c 'if (klp_transition_patch)'
need "post_patch executes from completed patching" kernel/livepatch/transition.c 'klp_post_patch_callback(obj);'
need "the replace work happens at completion" kernel/livepatch/transition.c 'klp_unpatch_replaced_patches(klp_transition_patch);'

# IP-changing pre handlers require the unoptimized path on this exact kernel.
need "non-NULL post handlers prevent jump optimization" kernel/kprobes.c '/* kprobes with '\''post_handler'\'' can not be optimized */'
need "ftrace kprobes honor a nonzero IP-changing pre-handler return" arch/x86/kernel/kprobes/ftrace.c 'if (!p->pre_handler || !p->pre_handler(p, regs))'
need "optimized handler discards pre-handler return values" kernel/kprobes.c 'kp->pre_handler(kp, regs);'
need "optimization state is available for health checks" include/linux/kprobes.h 'static inline bool kprobe_optimized(struct kprobe *p)'
need "registration accepts initially-disabled probes" kernel/kprobes.c '/* User can pass only KPROBE_FLAG_DISABLED to register_kprobe */'
need "initially-disabled registration skips arming" kernel/kprobes.c 'if (!kprobes_all_disarmed && !kprobe_disabled(p))'
need "disable/enable operations use public kprobes" include/linux/kprobes.h 'int disable_kprobe(struct kprobe *kp);'
need "enable_kprobe is exported to GPL modules" kernel/kprobes.c 'EXPORT_SYMBOL_GPL(enable_kprobe);'
need "disable_kprobe is exported to GPL modules" kernel/kprobes.c 'EXPORT_SYMBOL_GPL(disable_kprobe);'

# Guard against accidentally using a declared but non-exported optimizer wait.
if grep -Fq 'EXPORT_SYMBOL_GPL(wait_for_kprobe_optimizer);' "${API_ROOT}/kernel/kprobes.c"; then
    echo "FAIL: API baseline changed: optimizer wait unexpectedly exported" >&2
    exit 1
fi
if grep -Fq 'wait_for_kprobe_optimizer' "${REPO_ROOT}/livepatches/lp_template.c"; then
    echo "FAIL: module references non-exported optimizer wait" >&2
    exit 1
fi

echo "Linux 6.6.30 API semantics: PASS"

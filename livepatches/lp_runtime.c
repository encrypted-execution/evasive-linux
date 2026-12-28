// SPDX-License-Identifier: GPL-2.0
/*
 * lp_runtime.c — continuously loadable livepatch generation.
 *
 * The build emits one lp_runtime.ko. A checked ELF instantiator copies it
 * under a unique lp_NN.ko filename, changes only __this_module.name in
 * .gnu.linkonce.this_module, and supplies generation=N on every cycle.
 * Each loader instance therefore has a distinct module/livepatch identity
 * and replacement-text allocation.
 * Only the current replacement and its trapped predecessor stay resident
 * between cycles (plus a third transiently while loading). Older probes are
 * retired after convergence, their targets wait for asynchronous release,
 * and only then are their carriers unloaded.
 * No in-guest compiler is required, and these are allocator placements
 * rather than PRNG shuffles.
 *
 * A previous-generation kprobe is registered and DISABLED before the new
 * livepatch is committed. The upstream post_patch callback signals actual
 * consistency-model convergence; only then is the probe enabled. Hits never
 * call printk. They update a persistent counter and a bounded caller ring,
 * exposed as read-only module parameters for safe, deferred reporting.
 */
#include <linux/atomic.h>
#include <linux/completion.h>
#include <linux/jiffies.h>
#include <linux/kernel.h>
#include <linux/kprobes.h>
#include <linux/livepatch.h>
#include <linux/module.h>
#include <linux/printk.h>
#include <linux/seq_file.h>
#include <linux/slab.h>
#include <linux/spinlock.h>

#include "evasive_lifecycle.h"

#define EVASIVE_HIT_RING_SIZE 32

struct evasive_hit {
	unsigned long long sequence;
	unsigned long caller;
	unsigned int cpu;
};

static unsigned int generation = 1;
module_param(generation, uint, 0444);
MODULE_PARM_DESC(generation,
		 "Monotonic generation number supplied by the continuous scheduler");

static unsigned long poison_addr;
module_param(poison_addr, ulong, 0444);
MODULE_PARM_DESC(poison_addr,
		 "Previous generation's replacement-function entry; zero on lp_01");

static unsigned int transition_timeout_ms = 60000;
module_param(transition_timeout_ms, uint, 0444);
MODULE_PARM_DESC(transition_timeout_ms,
		 "Upstream post_patch completion timeout in milliseconds");

static bool inject_arm_error;
module_param(inject_arm_error, bool, 0444);
MODULE_PARM_DESC(inject_arm_error,
		 "Development only: force a terminal post-convergence arm failure");

static DECLARE_COMPLETION(evasive_transition_done);
static atomic64_t evasive_hits = ATOMIC64_INIT(0);
static atomic64_t evasive_unexpected_post_hits = ATOMIC64_INIT(0);
static DEFINE_RAW_SPINLOCK(evasive_hit_lock);
static struct evasive_hit evasive_hit_ring[EVASIVE_HIT_RING_SIZE];
static unsigned long long evasive_hit_sequence;
static enum evasive_lifecycle_state evasive_state = EVASIVE_STATE_NEW;
static bool evasive_probe_registered;
static bool evasive_probe_armed;
static bool evasive_transition_complete;
static bool evasive_transition_timed_out;
static int evasive_error;

static noinline notrace int evasive_trap_reject(struct seq_file *m, void *v)
{
	return -EACCES;
}

/* No printk, symbol lookup, allocation, or sleeping in the probe handler. */
static int evasive_trap_pre_handler(struct kprobe *p, struct pt_regs *regs)
{
	unsigned long long sequence;
	unsigned long caller = *(unsigned long *)kernel_stack_pointer(regs);
	struct evasive_hit *hit;

	atomic64_inc(&evasive_hits);
	raw_spin_lock(&evasive_hit_lock);
	sequence = ++evasive_hit_sequence;
	hit = &evasive_hit_ring[sequence % EVASIVE_HIT_RING_SIZE];
	hit->sequence = sequence;
	hit->caller = caller;
	hit->cpu = raw_smp_processor_id();
	raw_spin_unlock(&evasive_hit_lock);

	regs->ip = (unsigned long)evasive_trap_reject;
	return 1;
}

/*
 * A non-NULL, non-empty post_handler is intentional. Linux 6.6.30's
 * optimize_kprobe() refuses every probe with a post_handler. This prevents
 * opt_pre_handler() from discarding pre_handler's IP rewrite/return value.
 * It executes only if the normal pre-handler path unexpectedly returns zero.
 */
static void evasive_trap_post_handler(struct kprobe *p, struct pt_regs *regs,
				      unsigned long flags)
{
	atomic64_inc(&evasive_unexpected_post_hits);
}

static struct kprobe evasive_trap_kp = {
	.pre_handler = evasive_trap_pre_handler,
	.post_handler = evasive_trap_post_handler,
	/* 6.6.30 register_kprobe() preserves this flag and never arms it. */
	.flags = KPROBE_FLAG_DISABLED,
};

/*
 * Retire only the predecessor trap owned by this instance, not its already
 * committed replacement text. The scheduler calls this after a newer
 * generation converges, then unloads that older trapped text. Bounded
 * reclamation never unregisters the current generation's predecessor trap.
 */
static bool evasive_retire_previous;
static int evasive_retire_previous_set(const char *value,
				       const struct kernel_param *kp)
{
	int ret = param_set_bool(value, kp);

	if (ret || !evasive_retire_previous || !evasive_probe_registered)
		return ret;
	unregister_kprobe(&evasive_trap_kp);
	evasive_probe_armed = false;
	evasive_probe_registered = false;
	pr_info("evasive-linux lp_%02u: predecessor trap safely retired\n",
		generation);
	return 0;
}

static const struct kernel_param_ops evasive_retire_previous_ops = {
	.set = evasive_retire_previous_set,
	.get = param_get_bool,
};
module_param_cb(retire, &evasive_retire_previous_ops,
		 &evasive_retire_previous, 0644);
MODULE_PARM_DESC(retire, "Disarm this module's old predecessor trap before reclamation");

static int evasive_lp_runtime_cmdline_show(struct seq_file *m, void *v)
{
	/* A committed but unhealthy generation must not look operational. */
	if (unlikely(READ_ONCE(evasive_state) == EVASIVE_ERROR_ARM ||
		     READ_ONCE(evasive_state) == EVASIVE_ERROR_TRANSITION_TIMEOUT))
		return -EACCES;

	seq_printf(m, "evasive-linux lp_%02u — generation %02u\n",
		   generation, generation);
	return 0;
}

static void evasive_lp_runtime_post_patch(struct klp_object *obj)
{
	WRITE_ONCE(evasive_transition_complete, true);
	complete(&evasive_transition_done);
}

static struct klp_func funcs[] = {
	{
		.old_name = "cmdline_proc_show",
		.new_func = evasive_lp_runtime_cmdline_show,
	}, { }
};

static struct klp_object objs[] = {
	{
		.funcs = funcs,
		.callbacks = {
			.post_patch = evasive_lp_runtime_post_patch,
		},
	}, { }
};

static struct klp_patch patch = {
	.mod = THIS_MODULE,
	.objs = objs,
	.replace = true,
};

static bool evasive_probe_optimized(void)
{
	return evasive_probe_registered && kprobe_optimized(&evasive_trap_kp);
}

static int evasive_health_param_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE,
		"name=lp_%02u state=%s transition_complete=%u timed_out=%u "
		"registered=%u armed=%u optimized=%d error=%d hits=%lld "
		"unexpected_post_hits=%lld\n",
		generation, evasive_lifecycle_state_name(evasive_state),
		READ_ONCE(evasive_transition_complete),
		READ_ONCE(evasive_transition_timed_out),
		evasive_probe_registered, evasive_probe_armed,
		evasive_probe_optimized(), READ_ONCE(evasive_error),
		(long long)atomic64_read(&evasive_hits),
		(long long)atomic64_read(&evasive_unexpected_post_hits));
}

static const struct kernel_param_ops evasive_health_param_ops = {
	.get = evasive_health_param_get,
};
module_param_cb(health, &evasive_health_param_ops, NULL, 0444);
MODULE_PARM_DESC(health, "Read-only lifecycle and development-health status");

static int evasive_hit_count_param_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%lld\n",
			 (long long)atomic64_read(&evasive_hits));
}

static const struct kernel_param_ops evasive_hit_count_param_ops = {
	.get = evasive_hit_count_param_get,
};
module_param_cb(hit_count, &evasive_hit_count_param_ops, NULL, 0444);
MODULE_PARM_DESC(hit_count, "Monotonic number of blocked stale calls");

static int evasive_last_hit_param_get(char *buf, const struct kernel_param *kp)
{
	struct evasive_hit hit = { };
	unsigned long flags;

	raw_spin_lock_irqsave(&evasive_hit_lock, flags);
	if (evasive_hit_sequence)
		hit = evasive_hit_ring[evasive_hit_sequence %
				       EVASIVE_HIT_RING_SIZE];
	raw_spin_unlock_irqrestore(&evasive_hit_lock, flags);

	return scnprintf(buf, PAGE_SIZE,
			 "sequence=%llu caller=0x%px cpu=%u\n",
			 hit.sequence, (void *)hit.caller, hit.cpu);
}

static const struct kernel_param_ops evasive_last_hit_param_ops = {
	.get = evasive_last_hit_param_get,
};
module_param_cb(last_hit, &evasive_last_hit_param_ops, NULL, 0444);
MODULE_PARM_DESC(last_hit, "Latest bounded-ring hit, formatted outside the handler");

static int evasive_probe_decision_selftest(void)
{
	int optimized = evasive_lifecycle_validate(true, true, true, true);
	int unoptimized = evasive_lifecycle_validate(true, true, true, false);

	if (optimized != EVASIVE_ERROR_OPTIMIZED ||
	    unoptimized != EVASIVE_STATE_READY)
		return -EINVAL;

	pr_info("evasive-linux lp_%02u: probe-health controls optimized=reject unoptimized=accept\n",
		generation);
	return 0;
}

static int evasive_set_failed(enum evasive_lifecycle_state state, int error)
{
	WRITE_ONCE(evasive_error, error);
	evasive_state = state;
	pr_err("evasive-linux lp_%02u: HEALTH FAILED state=%s error=%d\n",
	       generation, evasive_lifecycle_state_name(state), error);
	return error;
}

static int evasive_validate_armed_probe(void)
{
	int decision;

	/* post_handler excludes this probe from optimization in 6.6.30. */
	decision = evasive_lifecycle_validate(
		READ_ONCE(evasive_transition_complete),
		evasive_probe_registered, evasive_probe_armed,
		kprobe_optimized(&evasive_trap_kp));
	if (decision != EVASIVE_STATE_READY) {
		evasive_set_failed(decision, -EUCLEAN);
		return -EUCLEAN;
	}
	if (atomic64_read(&evasive_unexpected_post_hits)) {
		evasive_set_failed(EVASIVE_ERROR_ARM, -EUCLEAN);
		return -EUCLEAN;
	}
	return 0;
}

static int __init lp_runtime_init(void)
{
	int ret;

	if (!generation)
		return -EINVAL;
	evasive_state = EVASIVE_STATE_PREVALIDATING;
	ret = evasive_probe_decision_selftest();
	if (ret)
		return ret;

	pr_info("evasive-linux lp_%02u: new_func at %px\n",
		generation, evasive_lp_runtime_cmdline_show);
	pr_info("evasive-linux lp_%02u: entry_offset=0x%lx\n", generation,
		(unsigned long)evasive_lp_runtime_cmdline_show -
		(unsigned long)THIS_MODULE->mem[MOD_TEXT].base);

	if (poison_addr) {
		evasive_trap_kp.addr = (kprobe_opcode_t *)poison_addr;
		ret = register_kprobe(&evasive_trap_kp);
		if (ret) {
			evasive_set_failed(EVASIVE_ERROR_REGISTRATION, ret);
			/* No klp_enable_patch(): the previous patch is untouched. */
			return ret;
		}
		evasive_probe_registered = true;
		if (kprobe_optimized(&evasive_trap_kp)) {
			ret = -EUCLEAN;
			goto err_unregister;
		}

		/* Registered initially disabled: no armed-registration interval. */
		if (!kprobe_disabled(&evasive_trap_kp) ||
		    kprobe_optimized(&evasive_trap_kp)) {
			ret = -EUCLEAN;
			goto err_unregister;
		}
		pr_info("evasive-linux lp_%02u: previous-generation probe prevalidated and DISABLED at %px\n",
			generation, (void *)poison_addr);
	}

	reinit_completion(&evasive_transition_done);
	WRITE_ONCE(evasive_transition_complete, false);
	evasive_state = EVASIVE_STATE_TRANSITIONING;
	ret = klp_enable_patch(&patch);
	if (ret) {
		evasive_set_failed(EVASIVE_ERROR_ENABLE, ret);
		goto err_unregister;
	}

	/*
	 * klp_enable_patch() may return with a transition pending. post_patch
	 * runs from klp_complete_transition() only after every task converged.
	 * Waiting on its completion, not a delay, is the lifecycle boundary.
	 * klp_mutex also rejects overlapping generations with -EBUSY.
	 */
	if (!wait_for_completion_timeout(&evasive_transition_done,
			msecs_to_jiffies(transition_timeout_ms))) {
		WRITE_ONCE(evasive_transition_timed_out, true);
		evasive_set_failed(EVASIVE_ERROR_TRANSITION_TIMEOUT, -ETIMEDOUT);
		/*
		 * A timed-out livepatch cannot be unloaded safely. Remain resident,
		 * wait for the real upstream callback, and leave a hard health
		 * failure rather than arming early or reporting readiness.
		 */
		wait_for_completion(&evasive_transition_done);
		return 0;
	}

	if (poison_addr) {
		if (inject_arm_error) {
			/* Same terminal-health path as a real enable_kprobe error. */
			evasive_error = -EIO;
			evasive_state = EVASIVE_ERROR_ARM;
			pr_err("evasive-linux lp_%02u: HEALTH FAILED state=arm-failed error=-5 (injected)\n",
			       generation);
			return 0;
		}
		ret = enable_kprobe(&evasive_trap_kp);
		if (ret) {
			/*
			 * The new livepatch is already committed. Never return an
			 * init error here: that would unload live replacement text.
			 * Keep the module/patch resident and expose terminal health;
			 * the initramfs refuses to declare or continue a good demo.
			 */
			evasive_set_failed(EVASIVE_ERROR_ARM, ret);
			return 0;
		}
		evasive_probe_armed = true;
		if (evasive_validate_armed_probe())
			return 0;
		pr_info("evasive-linux lp_%02u: HONEY-TRAP armed at %px; health ready\n",
			generation, (void *)poison_addr);
	} else {
		evasive_state = EVASIVE_STATE_READY;
	}

	evasive_state = EVASIVE_STATE_READY;
	pr_info("evasive-linux lp_%02u: transition complete; GENERATION_READY\n",
		generation);
	return 0;

err_unregister:
	evasive_set_failed(EVASIVE_ERROR_PREVALIDATION, ret);
	unregister_kprobe(&evasive_trap_kp);
	evasive_probe_registered = false;
	return ret;
}

static void __exit lp_runtime_exit(void)
{
	if (evasive_probe_registered) {
		unregister_kprobe(&evasive_trap_kp);
		evasive_probe_armed = false;
		evasive_probe_registered = false;
		pr_info("evasive-linux lp_%02u: HONEY-TRAP at %px disarmed; hits=%lld\n",
			generation, (void *)poison_addr,
			(long long)atomic64_read(&evasive_hits));
	}
}

module_init(lp_runtime_init);
module_exit(lp_runtime_exit);

MODULE_LICENSE("GPL");
MODULE_INFO(livepatch, "Y");
MODULE_DESCRIPTION("evasive-linux reusable continuous livepatch generation");

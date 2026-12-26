// SPDX-License-Identifier: GPL-2.0
/*
 * attacker.c — bounded, joinable stale-pointer test dispatcher.
 *
 * Every invocation completes in a kthread before its result is reported.
 * insmod can wait for that completion (wait=1, the default), or userspace can
 * poll the read-only done parameter. Module exit always kthread_stop()s and
 * joins the task, so no text/data access survives unload.
 */
#include <linux/completion.h>
#include <linux/delay.h>
#include <linux/kernel.h>
#include <linux/kthread.h>
#include <linux/module.h>
#include <linux/sched/task.h>
#include <linux/printk.h>
#include <linux/seq_file.h>

static unsigned long addr;
module_param(addr, ulong, 0444);
MODULE_PARM_DESC(addr, "Stale kernel-text address to invoke");

static unsigned int calls = 1;
module_param(calls, uint, 0444);
MODULE_PARM_DESC(calls, "Number of stale calls (1..4096)");

static unsigned int delay_ms;
module_param(delay_ms, uint, 0444);
MODULE_PARM_DESC(delay_ms, "Optional delay between calls, not a lifecycle sync");

static bool wait_result = true;
module_param_named(wait, wait_result, bool, 0444);
MODULE_PARM_DESC(wait, "Wait for result completion before insmod returns");

static DECLARE_COMPLETION(attacker_result_done);
static DECLARE_COMPLETION(attacker_release_thread);
static struct task_struct *attacker_task;
static char attacker_output[128];
static int attacker_last_ret = -EINPROGRESS;
static unsigned int attacker_rejected;
static unsigned int attacker_succeeded;
static unsigned int attacker_other;

static int attacker_done_param_get(char *buf, const struct kernel_param *kp)
{
	return scnprintf(buf, PAGE_SIZE, "%u\n",
			 completion_done(&attacker_result_done) ? 1 : 0);
}

static const struct kernel_param_ops attacker_done_param_ops = {
	.get = attacker_done_param_get,
};
module_param_cb(done, &attacker_done_param_ops, NULL, 0444);
MODULE_PARM_DESC(done, "Read-only attacker result completion flag");

static int attacker_thread(void *data)
{
	int (*fn)(struct seq_file *, void *);
	struct seq_file m = {
		.buf = attacker_output,
		.size = sizeof(attacker_output),
	};
	unsigned int iteration;

	fn = (int (*)(struct seq_file *, void *))addr;
	pr_info("attacker: dispatching %u call(s) to %px ...\n",
		calls, (void *)addr);

	for (iteration = 0; iteration < calls; iteration++) {
		memset(attacker_output, 0, sizeof(attacker_output));
		memset(&m, 0, sizeof(m));
		m.buf = attacker_output;
		m.size = sizeof(attacker_output);
		attacker_last_ret = fn(&m, NULL);
		if (attacker_last_ret == -EACCES)
			attacker_rejected++;
		else if (attacker_last_ret == 0)
			attacker_succeeded++;
		else
			attacker_other++;

		if (delay_ms && iteration + 1 < calls)
			msleep(delay_ms);
	}

	if (m.count >= sizeof(attacker_output))
		m.count = sizeof(attacker_output) - 1;
	attacker_output[m.count] = '\0';
	while (m.count && attacker_output[m.count - 1] == '\n')
		attacker_output[--m.count] = '\0';

	pr_info("attacker: call to %px returned %d, stale code output: '%s'\n",
		(void *)addr, attacker_last_ret, attacker_output);
	pr_info("attacker: summary calls=%u rejected=%u succeeded=%u other=%u done=1\n",
		calls, attacker_rejected, attacker_succeeded, attacker_other);
	/* Init, status readers, and exit may all wait for this result. */
	complete_all(&attacker_result_done);
	/* Stay in loaded module text until exit is ready to join this thread. */
	wait_for_completion(&attacker_release_thread);
	return 0;
}

static int __init attacker_init(void)
{
	if (!addr) {
		pr_err("attacker: addr= parameter is required\n");
		return -EINVAL;
	}
	if (!calls || calls > 4096) {
		pr_err("attacker: calls must be in 1..4096\n");
		return -EINVAL;
	}

	reinit_completion(&attacker_result_done);
	reinit_completion(&attacker_release_thread);
	attacker_task = kthread_create(attacker_thread, NULL, "evasive-attacker");
	if (IS_ERR(attacker_task)) {
		int ret = PTR_ERR(attacker_task);

		attacker_task = NULL;
		return ret;
	}
	/* The thread cannot exit and free task metadata before this reference. */
	get_task_struct(attacker_task);
	wake_up_process(attacker_task);
	if (wait_result)
		wait_for_completion(&attacker_result_done);
	return 0;
}

static void __exit attacker_exit(void)
{
	if (attacker_task) {
		pr_info("attacker: exit waiting for result completion\n");
		/* Preserve worker_private/task metadata until kthread_stop returns. */
		wait_for_completion(&attacker_result_done);
		pr_info("attacker: exit releasing and stopping joined task\n");
		complete(&attacker_release_thread);
		kthread_stop(attacker_task);
		pr_info("attacker: exit joined task; dropping reference\n");
		put_task_struct(attacker_task);
		attacker_task = NULL;
	}
}

module_init(attacker_init);
module_exit(attacker_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("evasive-linux: bounded joinable stale-pointer tester");

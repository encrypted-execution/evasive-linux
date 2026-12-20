// SPDX-License-Identifier: GPL-2.0
/*
 * attacker.c — minimal "kernel attacker" module for demo 03b.
 *
 * Simulates an attacker who held a code pointer to a function before
 * it was superseded by an atomic-replace livepatch transition. The
 * attacker reaches for that stale pointer — and if evasive-linux has
 * armed a kprobe-based honey-trap there, the trap fires and the
 * intrusion is logged.
 *
 * Loaded as:   insmod attacker.ko addr=0xffffffffXXXXXXXX
 *
 * The call is dispatched from a kthread so a fault inside the stale
 * function doesn't kill init. The result line ("returned N, stale code
 * output: '...'") is what CI uses to decide whether the injection was
 * blocked (-13, empty) or succeeded (0, old generation's text).
 *
 * License: GPL-2.0
 */
#include <linux/module.h>
#include <linux/printk.h>
#include <linux/kthread.h>
#include <linux/seq_file.h>

static unsigned long addr;
module_param(addr, ulong, 0444);
MODULE_PARM_DESC(addr, "Stale kernel-text address to invoke");

static struct task_struct *attacker_task;

static int attacker_thread(void *data)
{
	int (*fn)(struct seq_file *, void *);
	static char out[128];
	struct seq_file m = { .buf = out, .size = sizeof(out) };
	int ret;

	fn = (int (*)(struct seq_file *, void *))addr;
	pr_info("attacker: dispatching call to %px ...\n", (void *)addr);
	/*
	 * Call the stale (superseded) function with a valid seq_file, so
	 * that if nothing stops us the old body runs cleanly and we can
	 * show exactly what it produced. On a protected system the
	 * honey-trap diverts the call: ret == -EACCES and out stays empty.
	 * On an unprotected system (no trap armed) the stale code executes:
	 * ret == 0 and out holds the superseded generation's output.
	 */
	ret = fn(&m, NULL);
	if (m.count >= sizeof(out))
		m.count = sizeof(out) - 1;
	out[m.count] = '\0';
	while (m.count && out[m.count - 1] == '\n')
		out[--m.count] = '\0';
	pr_info("attacker: call to %px returned %d, stale code output: '%s'\n",
		(void *)addr, ret, out);
	return 0;
}

static int __init attacker_init(void)
{
	if (!addr) {
		pr_err("attacker: addr= parameter is required\n");
		return -EINVAL;
	}
	attacker_task = kthread_run(attacker_thread, NULL,
				    "evasive-attacker");
	if (IS_ERR(attacker_task))
		return PTR_ERR(attacker_task);
	return 0;
}

static void __exit attacker_exit(void) { }

module_init(attacker_init);
module_exit(attacker_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("evasive-linux: simulated stale-pointer attacker for demo 03b");

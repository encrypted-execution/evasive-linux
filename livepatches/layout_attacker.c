// SPDX-License-Identifier: GPL-2.0
/*
 * layout_attacker.c — "known kernel layout" attacker for the demo 03
 * negative test.
 *
 * Simulates an attacker who has an arbitrary-kernel-read primitive and
 * knows the published image: it takes the address of `linux_banner`
 * straight from the build's System.map (i.e. the address the symbol
 * has when the kernel is NOT relocated) and reads from it.
 *
 *   - Unprotected (booted with nokaslr): the address is right; the read
 *     returns "Linux version ..." -> the hardcoded-address attack works.
 *   - Protected (KASLR in effect): the kernel moved; the read faults
 *     (contained via copy_from_kernel_nofault -> -EFAULT) or returns
 *     unrelated bytes -> the attack fails.
 *
 * Loaded as:  insmod layout_attacker.ko addr=0xffffffff8XXXXXXX
 *
 * License: GPL-2.0
 */
#include <linux/module.h>
#include <linux/printk.h>
#include <linux/uaccess.h>
#include <linux/ctype.h>

static unsigned long addr;
module_param(addr, ulong, 0444);
MODULE_PARM_DESC(addr, "System.map address of linux_banner (static layout)");

static int __init layout_attacker_init(void)
{
	char buf[32];
	long ret;
	int i;

	if (!addr) {
		pr_err("layout-attacker: addr= parameter is required\n");
		return -EINVAL;
	}
	ret = copy_from_kernel_nofault(buf, (const void *)addr, sizeof(buf) - 1);
	if (ret) {
		pr_info("layout-attacker: read at %px FAILED (%ld) -- hardcoded address is wrong\n",
			(void *)addr, ret);
		return 0;
	}
	buf[sizeof(buf) - 1] = '\0';
	for (i = 0; buf[i]; i++)
		if (!isprint(buf[i]))
			buf[i] = '.';
	pr_info("layout-attacker: read at %px OK: '%s'\n", (void *)addr, buf);
	return 0;
}

static void __exit layout_attacker_exit(void) { }

module_init(layout_attacker_init);
module_exit(layout_attacker_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("evasive-linux: hardcoded-layout attacker for the demo 03 negative test");

// SPDX-License-Identifier: GPL-2.0
/*
 * spacer_template.c — non-livepatch allocator-perturbation carrier.
 *
 * The checked instantiator gives each instance a unique module name and may
 * extend the NOBITS section below in 16-byte steps. It is loaded only to
 * perturb subsequent module allocation, never to provide callable behavior.
 */
#include <linux/init.h>
#include <linux/module.h>

/* A C section attribute alone does not guarantee SHT_NOBITS. Make the backing
 * section's type explicit so enlarging it changes module allocation rather
 * than merely editing arbitrary data bytes in the carrier image. */
__asm__(".pushsection .evasive_spacer,\"aw\",@nobits\n"
	".space 1,0\n"
	".popsection\n");

static int __init spacer_template_init(void)
{
	pr_info("evasive spacer %s: allocation carrier loaded\n",
		THIS_MODULE->name);
	return 0;
}

static void __exit spacer_template_exit(void)
{
	pr_info("evasive spacer %s: allocation carrier unloaded\n",
		THIS_MODULE->name);
}

module_init(spacer_template_init);
module_exit(spacer_template_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("evasive-linux randomized allocator spacer");

# Makefile for evasive-linux out-of-tree livepatch modules.
#
# Demo 02 modules (hand-written, always present): lp1.c, lp2.c
# Demo 03: lp_runtime.c — one continuously reusable livepatch module.
# The initramfs copies lp_runtime.ko to a unique lp_NN.ko on every cycle.
# Demo 03b attacker module: attacker.c (always present).

# Always-built modules.
obj-m += lp1.o
obj-m += lp2.o
obj-m += lp_runtime.o
obj-m += spacer_template.o
obj-m += attacker.o
obj-m += layout_attacker.o

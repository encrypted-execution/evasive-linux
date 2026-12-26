#!/bin/busybox sh
# shellcheck disable=SC2016 # Single quotes intentionally delimit awk programs.
# Demo 02: two atomic-replace placements with sysfs convergence checks.

/bin/busybox mount -t proc none /proc
/bin/busybox mount -t sysfs none /sys
/bin/busybox mount -t devtmpfs none /dev 2>/dev/null
FAILURES=0

fail()
{
	echo "[DEMO02] FAIL: $*"
	FAILURES=$((FAILURES + 1))
}

wait_patch()
{
	name="$1"
	expected="$2"
	iteration=0
	while [ ! -d "/sys/kernel/livepatch/${name}" ]; do
		iteration=$((iteration + 1))
		if [ "${iteration}" -gt 1200 ]; then
			fail "timeout creating ${name}"
			return 1
		fi
		/bin/busybox usleep 50000
	done
	iteration=0
	while :; do
		transition=$(/bin/busybox cat "/sys/kernel/livepatch/${name}/transition" 2>/dev/null)
		enabled=$(/bin/busybox cat "/sys/kernel/livepatch/${name}/enabled" 2>/dev/null)
		if [ "${transition}" = "0" ] && [ "${enabled}" = "${expected}" ]; then
			return 0
		fi
		iteration=$((iteration + 1))
		if [ "${iteration}" -gt 1200 ]; then
			fail "transition timeout for ${name}"
			return 1
		fi
		/bin/busybox usleep 50000
	done
}

BASELINE=$(/bin/busybox cat /proc/cmdline)
echo "[1] Baseline: ${BASELINE}"
/bin/busybox insmod /lib/modules/lp1.ko || fail "lp1 insmod"
wait_patch lp1 1
LP1_ADDR=$(/bin/busybox dmesg | /bin/busybox grep "evasive-linux lp1: new_func at" | \
	   /bin/busybox tail -1 | /bin/busybox awk '{print $NF}')
echo "[2] lp1 placement: ${LP1_ADDR}; output: $(/bin/busybox cat /proc/cmdline)"

/bin/busybox insmod /lib/modules/lp2.ko || fail "lp2 insmod"
wait_patch lp2 1
LP2_ADDR=$(/bin/busybox dmesg | /bin/busybox grep "evasive-linux lp2: new_func at" | \
	   /bin/busybox tail -1 | /bin/busybox awk '{print $NF}')
echo "[3] lp2 placement: ${LP2_ADDR}; output: $(/bin/busybox cat /proc/cmdline)"
if [ -n "${LP1_ADDR}" ] && [ -n "${LP2_ADDR}" ] && [ "${LP1_ADDR}" != "${LP2_ADDR}" ]; then
	echo "    -> DISTINCT addresses"
else
	fail "placements missing or equal: ${LP1_ADDR} ${LP2_ADDR}"
fi

/bin/busybox rmmod lp1 || fail "rmmod replaced lp1"
echo 0 > /sys/kernel/livepatch/lp2/enabled || fail "disable lp2"
iteration=0
while [ -d /sys/kernel/livepatch/lp2 ]; do
	iteration=$((iteration + 1))
	if [ "${iteration}" -gt 1200 ]; then
		fail "lp2 disable timeout"
		break
	fi
	/bin/busybox usleep 50000
done
/bin/busybox rmmod lp2 || fail "rmmod lp2"
if [ "${BASELINE}" = "$(/bin/busybox cat /proc/cmdline)" ] && [ "${FAILURES}" -eq 0 ]; then
	echo "[DEMO02] transition=complete unload=complete baseline_restored=exact"
else
	echo "[DEMO02] checks failed (${FAILURES})"
fi
echo "Demo complete"
echo 1 > /proc/sys/kernel/sysrq 2>/dev/null
echo b > /proc/sysrq-trigger
/bin/busybox poweroff -f

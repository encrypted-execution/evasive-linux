#!/bin/busybox sh
# Demo 01: exact baseline/revert equality with a completed unload.

/bin/busybox mount -t proc none /proc
/bin/busybox mount -t sysfs none /sys
/bin/busybox mount -t devtmpfs none /dev 2>/dev/null
FAILURES=0

fail()
{
	echo "[DEMO01] FAIL: $*"
	FAILURES=$((FAILURES + 1))
}

wait_enable()
{
	iteration=0
	while :; do
		transition=$(/bin/busybox cat /sys/kernel/livepatch/livepatch_sample/transition 2>/dev/null)
		enabled=$(/bin/busybox cat /sys/kernel/livepatch/livepatch_sample/enabled 2>/dev/null)
		if [ "${transition}" = "0" ] && [ "${enabled}" = "1" ]; then
			return 0
		fi
		iteration=$((iteration + 1))
		if [ "${iteration}" -gt 1200 ]; then
			fail "enable transition timeout"
			return 1
		fi
		/bin/busybox usleep 50000
	done
}

wait_disable_free()
{
	iteration=0
	while [ -d /sys/kernel/livepatch/livepatch_sample ]; do
		enabled=$(/bin/busybox cat /sys/kernel/livepatch/livepatch_sample/enabled 2>/dev/null)
		if [ -n "${enabled}" ] && [ "${enabled}" != "0" ]; then
			fail "patch re-enabled during revert"
			return 1
		fi
		iteration=$((iteration + 1))
		if [ "${iteration}" -gt 1200 ]; then
			fail "disable/free transition timeout"
			return 1
		fi
		/bin/busybox usleep 50000
	done
	return 0
}

echo "[1] Capture real baseline"
BASELINE=$(/bin/busybox cat /proc/cmdline)
if [ -z "${BASELINE}" ]; then
	fail "empty baseline"
fi
echo "    ${BASELINE}"

echo "[2] Load livepatch sample"
/bin/busybox insmod /lib/modules/livepatch-sample.ko || fail "insmod"
wait_enable
PATCHED=$(/bin/busybox cat /proc/cmdline)
echo "[3] Patched output: ${PATCHED}"
if [ "${PATCHED}" != "this has been live patched" ]; then
	fail "patched output did not converge to expected text"
fi

echo "[4] Disable and wait for upstream transition/free completion"
echo 0 > /sys/kernel/livepatch/livepatch_sample/enabled || fail "disable write"
wait_disable_free
FINAL=$(/bin/busybox cat /proc/cmdline)
echo "[5] Reverted output: ${FINAL}"
if [ "${FINAL}" != "${BASELINE}" ]; then
	fail "baseline/final mismatch"
fi
case "${FINAL}" in
*"this has been live patched"*) fail "patched output remained after revert" ;;
esac

# Only unload after the livepatch sysfs object has completed its free path.
echo "[6] Unload completed patch module"
/bin/busybox rmmod livepatch_sample || fail "rmmod"
if [ -d /sys/module/livepatch_sample ]; then
	fail "module still present after rmmod"
fi

if [ "${FINAL}" = "${BASELINE}" ] && [ "${PATCHED}" = "this has been live patched" ] &&
   [ ! -d /sys/module/livepatch_sample ] && [ "${FAILURES}" -eq 0 ]; then
	echo "[DEMO01] baseline_final=exact patched_after_revert=absent transition=complete unload=complete"
else
	echo "[DEMO01] checks failed (${FAILURES})"
fi

echo "Demo complete"
echo 1 > /proc/sys/kernel/sysrq 2>/dev/null
echo b > /proc/sysrq-trigger
/bin/busybox poweroff -f

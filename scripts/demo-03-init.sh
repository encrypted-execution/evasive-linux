#!/bin/busybox sh
# shellcheck disable=SC2016 # Single quotes intentionally delimit awk programs.
# Demo 03 init: finite five-generation demonstration and negative controls.

/bin/busybox mount -t proc none /proc
/bin/busybox mount -t sysfs none /sys
/bin/busybox mount -t devtmpfs none /dev 2>/dev/null

BOOTCMD=$(/bin/busybox cat /proc/cmdline)
export EVASIVE_BOOTCMD="${BOOTCMD}"
case " ${BOOTCMD} " in
*" evasive_unprotected "*) PROTECTED=0 ;;
*) PROTECTED=1 ;;
esac
FAILURES=0
FIRST_ADDR=""

fail()
{
	echo "[FAIL] $*"
	FAILURES=$((FAILURES + 1))
}

shutdown_demo()
{
	echo "==============================================================="
	echo "  Demo complete. Triggering emergency reboot (sysrq b)."
	echo "==============================================================="
	echo 1 > /proc/sys/kernel/sysrq 2>/dev/null
	echo b > /proc/sysrq-trigger
	/bin/busybox poweroff -f
	exit 0
}

health()
{
	/bin/busybox cat "/sys/module/${1}/parameters/health" 2>/dev/null
}

hit_count()
{
	value=$(/bin/busybox cat /sys/module/lp_02/parameters/hit_count 2>/dev/null)
	echo "${value:-0}"
}

wait_param()
{
	path="$1"
	expected="$2"
	label="$3"
	iteration=0
	while [ "$(/bin/busybox cat "${path}" 2>/dev/null)" != "${expected}" ]; do
		iteration=$((iteration + 1))
		if [ "${iteration}" -gt 1200 ]; then
			fail "timeout waiting for ${label}"
			return 1
		fi
		/bin/busybox usleep 50000
	done
	return 0
}

wait_disabled_gone()
{
	name="$1"
	iteration=0
	while [ -d "/sys/kernel/livepatch/${name}" ]; do
		if [ -f "/sys/kernel/livepatch/${name}/transition" ] &&
		   [ "$(/bin/busybox cat "/sys/kernel/livepatch/${name}/transition")" = "1" ]; then
			:
		elif [ "$(/bin/busybox cat "/sys/kernel/livepatch/${name}/enabled" 2>/dev/null)" != "0" ]; then
			fail "${name} did not enter disabled state"
			return 1
		fi
		iteration=$((iteration + 1))
		if [ "${iteration}" -gt 1200 ]; then
			fail "timeout waiting for ${name} disable/free transition"
			return 1
		fi
		/bin/busybox usleep 50000
	done
	echo "[CLEANUP] ${name} transition=complete"
}

cleanup_generation_modules()
{
	if [ -f /sys/kernel/livepatch/lp_05/enabled ]; then
		echo 0 > /sys/kernel/livepatch/lp_05/enabled
		wait_disabled_gone lp_05
	fi
	for nn in 05 04 03 02 01; do
		if [ -d "/sys/module/lp_${nn}" ]; then
			/bin/busybox rmmod "lp_${nn}" || fail "rmmod lp_${nn}"
		fi
	done
	if [ -d /sys/module/layout_attacker ]; then
		/bin/busybox rmmod layout_attacker || fail "rmmod layout_attacker"
	fi
	echo "[CLEANUP] unload=complete"
}

# Actual register- and arm-failure injections are a separate executable boot.
# Invalid poison_addr exercises register_kprobe itself, not a log-only mock.
case " ${BOOTCMD} " in
*" evasive_fault "*)
	echo "[FAULT] registration and post-convergence arm failure controls"
	/bin/busybox insmod /lib/modules/lp_01.ko || fail "lp_01 load in fault boot"
	if /bin/busybox insmod /lib/modules/lp_02.ko poison_addr=0x1 2>/dev/null; then
		fail "invalid poison_addr unexpectedly loaded lp_02"
	else
		echo "[FAULT] invalid registration rejected before livepatch commit"
	fi
	if [ -d /sys/kernel/livepatch/lp_02 ] || [ -d /sys/module/lp_02 ]; then
		fail "failed registration left lp_02 committed"
	else
		echo "[FAULT] registration failure left no lp_02 livepatch/module"
	fi
	if [ "$(/bin/busybox cat /proc/cmdline)" = "evasive-linux lp_01 — generation 01" ]; then
		echo "[FAULT] previous generation preserved after registration failure"
	else
		fail "previous generation changed after registration failure"
	fi

	PREV=$(/bin/busybox dmesg | /bin/busybox grep "evasive-linux lp_01: new_func" | \
	       /bin/busybox tail -1 | /bin/busybox awk '{print $NF}')
	/bin/busybox insmod /lib/modules/lp_02.ko "poison_addr=0x${PREV}" inject_arm_error=1 || \
		fail "arm-failure injection could not load test carrier"
	ARM_HEALTH=$(health lp_02)
	echo "[FAULT] arm-health ${ARM_HEALTH}"
	case "${ARM_HEALTH}" in
	*"state=arm-failed"*"transition_complete=1"*"error=-5"*)
		echo "[FAULT] post-convergence arm failure is terminal and not GENERATION_READY"
		;;
	*) fail "arm failure did not produce terminal health" ;;
	esac
	if /bin/busybox dmesg | /bin/busybox grep -q "evasive-linux lp_02: transition complete; GENERATION_READY"; then
		fail "arm failure printed GENERATION_READY"
	fi
	if /bin/busybox cat /proc/cmdline >/dev/null 2>&1; then
		fail "arm failure still produced apparently operational output"
	else
		echo "[FAULT] unhealthy committed replacement refuses legitimate output"
	fi

	echo 0 > /sys/kernel/livepatch/lp_02/enabled
	wait_disabled_gone lp_02
	for nn in 02 01; do
		/bin/busybox rmmod "lp_${nn}" || fail "fault cleanup lp_${nn}"
	done
	if [ "${FAILURES}" -eq 0 ]; then
		echo "[FAULT] registration-failure and arm-health controls: PASS"
	else
		echo "[FAULT] registration-failure and arm-health controls: FAIL (${FAILURES})"
	fi
	shutdown_demo
	;;
esac

echo "==============================================================="
echo "  evasive-linux demo 03: five deterministic placements + traps"
echo "==============================================================="
KTEXT=$(/bin/busybox grep " _text$" /proc/kallsyms | /bin/busybox cut -d" " -f1)
echo "[ENV] kernel _text this boot: ${KTEXT}"
ONLINE_CPUS=$(/bin/busybox cat /sys/devices/system/cpu/online)
echo "[ENV] online CPUs: ${ONLINE_CPUS}"
if [ "${ONLINE_CPUS}" != "0-3" ]; then
	fail "expected four online vCPUs, got ${ONLINE_CPUS}"
fi
if [ -z "${KTEXT}" ] || [ "${KTEXT}" = "ffffffff81000000" ] ||
   [ "${KTEXT}" = "0000000000000000" ]; then
	echo "      KASLR: NOT IN EFFECT"
else
	echo "      KASLR: ACTIVE (kernel base randomized at boot)"
fi
if [ "${PROTECTED}" = "1" ]; then
	echo "[MODE] protected"
else
	echo "[MODE] UNPROTECTED control run (honey-traps disabled)"
fi

rm -f /tmp/evasive-legit.*
LEGIT_PIDS=""
for worker in 1 2 3 4; do
	/bin/busybox taskset -c $((worker - 1)) /bin/legit-worker "${worker}" &
	LEGIT_PIDS="${LEGIT_PIDS} $!"
done

PREV=0
for nn in 01 02 03 04 05; do
	if [ "${PREV}" = "0" ] || [ "${PROTECTED}" = "0" ]; then
		PARAM_ARG=""
	else
		PARAM_ARG="poison_addr=0x${PREV}"
	fi
	echo "[Gen ${nn}] insmod lp_${nn}.ko ${PARAM_ARG}"
	# PARAM_ARG is either empty or one trusted poison_addr assignment.
	# shellcheck disable=SC2086
	/bin/busybox insmod "/lib/modules/lp_${nn}.ko" ${PARAM_ARG} || fail "insmod lp_${nn}"
	GEN_HEALTH=$(health "lp_${nn}")
	echo "[Gen ${nn}] health ${GEN_HEALTH}"
	case "${GEN_HEALTH}" in
	*"state=ready"*"transition_complete=1"*"timed_out=0"*"optimized=0"*) ;;
	*) fail "lp_${nn} did not reach converged ready health" ;;
	esac
	if [ "${nn}" != "01" ] && [ "${PROTECTED}" = "1" ]; then
		case "${GEN_HEALTH}" in
		*"registered=1"*"armed=1"*) ;;
		*) fail "lp_${nn} issued no armed trap" ;;
		esac
	fi
	/bin/busybox cat /proc/cmdline
	CUR=$(/bin/busybox dmesg | /bin/busybox grep "evasive-linux lp_${nn}: new_func" | \
	      /bin/busybox tail -1 | /bin/busybox awk '{print $NF}')
	echo "[Gen ${nn}] placement: ${CUR}"
	if [ -z "${FIRST_ADDR}" ]; then
		FIRST_ADDR=${CUR}
	fi
	if [ "${PREV}" != "0" ] && [ "${CUR}" = "${PREV}" ]; then
		fail "lp_${nn} placement repeats predecessor"
	fi
	PREV=${CUR}
done

# Stop and join all four vCPU-affined readers; no fixed workload delay.
touch /tmp/evasive-legit.stop
for pid in ${LEGIT_PIDS}; do
	wait "${pid}" || fail "legitimate worker ${pid} failed"
done
if ls /tmp/evasive-legit.*.failure >/dev/null 2>&1; then
	/bin/busybox cat /tmp/evasive-legit.*.failure
	fail "a concurrent legitimate caller was rejected"
fi
/bin/busybox cat /tmp/evasive-legit.*.stats
LEGIT_CALLS=$(/bin/busybox awk -F'[ =]' '/^worker=/{sum += $4} END {print sum+0}' /tmp/evasive-legit.*.stats)
TRANSITION_CALLS=$(/bin/busybox awk -F'[ =]' '/^worker=/{sum += $6} END {print sum+0}' /tmp/evasive-legit.*.stats)
if [ "${LEGIT_CALLS}" -gt 0 ] && [ "${TRANSITION_CALLS}" -gt 0 ]; then
	echo "[STRESS] multi-vCPU legitimate in-transition calls: OK calls=${LEGIT_CALLS} transition_observations=${TRANSITION_CALLS} rejected=0"
else
	fail "SMP stress did not observe an in-transition legitimate call (calls=${LEGIT_CALLS}, transitions=${TRANSITION_CALLS})"
fi

run_attack()
{
	phase="$1"
	call_total="$2"
	wait_for_result="$3"
	inter_call_delay="$4"
	before=$(hit_count)
	/bin/busybox insmod /lib/modules/attacker.ko "addr=0x${FIRST_ADDR}" \
		"calls=${call_total}" "wait=${wait_for_result}" "delay_ms=${inter_call_delay}" || \
		fail "attacker ${phase} insmod"

	case "${phase}" in
	immediate-unload)
		# No result wait: exit must join the kthread before text/data unload.
		/bin/busybox rmmod attacker || fail "attacker immediate unload"
		;;
	delayed-unload)
		wait_param /sys/module/attacker/parameters/done 1 "attacker delayed result"
		/bin/busybox rmmod attacker || fail "attacker delayed unload"
		;;
	*)
		/bin/busybox rmmod attacker || fail "attacker ${phase} synchronous unload"
		;;
	esac
	after=$(hit_count)
	delta=$((after - before))
	summary=$(/bin/busybox dmesg | /bin/busybox grep "attacker: summary" | \
		  /bin/busybox tail -1 | /bin/busybox sed 's/^.*attacker: summary //')
	echo "[ATTACKER_TEST] phase=${phase} ${summary} hits_before=${before} hits_after=${after} hit_delta=${delta}"
	if [ "${PROTECTED}" = "1" ]; then
		if [ "${delta}" -ne "${call_total}" ]; then
			fail "${phase}: expected ${call_total} persistent hits, got ${delta}"
		fi
		case "${summary}" in
		*"calls=${call_total} rejected=${call_total} succeeded=0 other=0 done=1"*) ;;
		*) fail "${phase}: not every protected stale call was blocked" ;;
		esac
	elif [ "${delta}" -ne 0 ]; then
		fail "${phase}: unprotected control unexpectedly recorded trap hits"
	else
		case "${summary}" in
		*"calls=${call_total} rejected=0 succeeded=${call_total} other=0 done=1"*) ;;
		*) fail "${phase}: unprotected stale body did not execute" ;;
		esac
	fi
}

run_attack single 1 1 0
run_attack immediate-unload 1 0 0
run_attack delayed-unload 4 0 5
run_attack repeated 64 1 0
echo "[TRAP_STATUS] $(health lp_02) $(/bin/busybox cat /sys/module/lp_02/parameters/last_hit 2>/dev/null)"

LB=$(/bin/busybox cat /etc/linux_banner.static)
/bin/busybox insmod /lib/modules/layout_attacker.ko "addr=0x${LB}" || fail "layout attacker insmod"
LEGIT=$(/bin/busybox cat /proc/cmdline)
WORK=$(/bin/busybox printf "3\n1\n2\n" | /bin/busybox sort | /bin/busybox awk '{s=s $1} END {print s}')

ATT=$(/bin/busybox dmesg | /bin/busybox grep "attacker: call to" | /bin/busybox tail -1)
case "${ATT}" in
*"returned -13, stale code output: ''"*) echo "[NEGATIVE] stale-pointer injection: BLOCKED" ;;
*"returned 0, stale code output: 'evasive-linux lp_01"*) echo "[NEGATIVE] stale-pointer injection: SUCCEEDED (stale code ran)" ;;
*) fail "unknown stale-call result ${ATT}" ;;
esac
if /bin/busybox dmesg | /bin/busybox grep -q "layout-attacker: read at .* OK: 'Linux version"; then
	echo "[NEGATIVE] hardcoded-layout read: SUCCEEDED (kernel at published address)"
elif /bin/busybox dmesg | /bin/busybox grep -q "layout-attacker: read at"; then
	echo "[NEGATIVE] hardcoded-layout read: DEFEATED"
else
	fail "layout attacker result missing"
fi
if [ "${LEGIT}" = "evasive-linux lp_05 — generation 05" ]; then
	echo "[SUCCESS] legit caller reaches current generation: OK"
else
	fail "legit current-generation caller failed: ${LEGIT}"
fi
if [ "${WORK}" = "123" ] && [ "$((6 * 7))" = "42" ]; then
	echo "[SUCCESS] userland workload: OK"
else
	fail "userland workload failed"
fi

cleanup_generation_modules
if [ "${FAILURES}" -eq 0 ]; then
	echo "[DEMO03] all in-guest assertions: PASS"
else
	echo "[DEMO03] all in-guest assertions: FAIL (${FAILURES})"
fi
shutdown_demo

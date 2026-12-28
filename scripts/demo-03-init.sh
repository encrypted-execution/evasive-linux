#!/bin/busybox sh
# shellcheck disable=SC2016 # Single quotes intentionally delimit awk programs.
# Demo 03 init: continuously instantiated livepatch generations, with
# bounded-memory retirement and protected/unprotected/failure controls.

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
MAX_CYCLES=0
INTERVAL_MS=1000
NEXT_NN=1
LAST_NN=""
TRAP_OWNER_NN=""
ATTACK_NN=""
PREV=0
ATTACK_ADDR=0
ACTIVE_SPACERS=""
SEED_ARG=""
SPACER_FAIL_AT=0
for option in ${BOOTCMD}; do
	case "${option}" in
	evasive_cycles=*) MAX_CYCLES=${option#evasive_cycles=} ;;
	evasive_interval_ms=*) INTERVAL_MS=${option#evasive_interval_ms=} ;;
	evasive_seed=*) SEED_ARG=${option#evasive_seed=} ;;
	evasive_spacer_fail_at=*) SPACER_FAIL_AT=${option#evasive_spacer_fail_at=} ;;
	esac
done
case "${SPACER_FAIL_AT}" in
''|*[!0-9]*) echo "[FAIL] evasive_spacer_fail_at must be in 0..8"; exit 1 ;;
esac
if [ "${SPACER_FAIL_AT}" -gt 8 ]; then
	echo "[FAIL] evasive_spacer_fail_at must be in 0..8"
	exit 1
fi
if [ -n "${SEED_ARG}" ]; then
	seed_value=${SEED_ARG#0x}
	case "${SEED_ARG}" in
	0x????????) ;;
	*) echo "[FAIL] evasive_seed must have the form 0x followed by eight hex digits"; exit 1 ;;
	esac
else
	seed_value=$(/bin/busybox od -An -N4 -tx4 /dev/urandom 2>/dev/null | /bin/busybox awk '{print $1}')
fi
case "${seed_value}" in ''|*[!0-9a-fA-F]*) echo "[FAIL] could not obtain /dev/urandom seed"; exit 1 ;; esac
RUN_SEED=$((0x${seed_value}))
if [ "${RUN_SEED}" -eq 0 ]; then
	# xorshift32 has a fixed point at zero. Substitute a documented fallback
	# without hiding the logged input seed.
	SEED_STATE=1831565813
else
	SEED_STATE=${RUN_SEED}
fi
echo "[ENTROPY] input_seed=0x${seed_value} source=$( [ -n "${SEED_ARG}" ] && echo evasive_seed || echo /dev/urandom )"
echo "[ENTROPY] reproduce=evasive_seed=0x${seed_value}"
case "${MAX_CYCLES}" in ''|*[!0-9]*) echo "[FAIL] evasive_cycles must be a nonnegative integer"; exit 1 ;; esac
case "${INTERVAL_MS}" in ''|*[!0-9]*) echo "[FAIL] evasive_interval_ms must be a nonnegative integer"; exit 1 ;; esac
if [ "${MAX_CYCLES}" = "1" ]; then
	echo "[FAIL] evasive_cycles=1 leaves no trapped predecessor for stale-call controls; use 0 or at least 2"
	exit 1
fi
if [ "${INTERVAL_MS}" -gt 60000 ]; then
	echo "[FAIL] evasive_interval_ms must not exceed 60000"
	exit 1
fi
echo "[SCHEDULER] evasive_cycles=${MAX_CYCLES} interval_ms=${INTERVAL_MS} (0 means no generation limit)"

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

rng_next()
{
	SEED_STATE=$((SEED_STATE ^ ((SEED_STATE << 13) & 4294967295)))
	SEED_STATE=$((SEED_STATE ^ (SEED_STATE >> 17)))
	SEED_STATE=$((SEED_STATE ^ ((SEED_STATE << 5) & 4294967295)))
	SEED_STATE=$((SEED_STATE & 4294967295))
}

health()
{
	/bin/busybox cat "/sys/module/${1}/parameters/health" 2>/dev/null
}

hit_count()
{
	value=$(/bin/busybox cat "/sys/module/${TRAP_OWNER_NN}/parameters/hit_count" 2>/dev/null)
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
		if [ -f "/sys/kernel/livepatch/${name}/transition" ]; then
			transition=$(/bin/busybox cat "/sys/kernel/livepatch/${name}/transition" 2>/dev/null)
			if [ "${transition}" = "1" ]; then
				:
			else
				# Disappearance is completion, not instability. Files can
				# vanish between tests/reads during asynchronous release.
				enabled=$(/bin/busybox cat "/sys/kernel/livepatch/${name}/enabled" 2>/dev/null || true)
				case "${enabled}" in
				""|0) ;;
				*)
					fail "${name} did not enter disabled state (enabled=${enabled})"
					return 1
					;;
				esac
			fi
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

# Atomic replacement drops the replaced patch's module reference from a
# workqueue, AFTER post_patch convergence. Wait for that release instead of
# assuming convergence means rmmod must succeed on the first attempt.
unload_replaced_module()
{
	unload_name="$1"
	unload_attempt=0
	while [ -d "/sys/module/${unload_name}" ]; do
		unload_attempt=$((unload_attempt + 1))
		/bin/busybox rmmod "${unload_name}" 2>/tmp/evasive-unload.err || true
		if [ ! -d "/sys/module/${unload_name}" ]; then
			break
		fi
		if [ "${unload_attempt}" -ge 1200 ]; then
			/bin/busybox cat /tmp/evasive-unload.err
			fail "timeout waiting for ${unload_name} replaced-module release"
			return 1
		fi
		/bin/busybox usleep 50000
	done
	if [ -d "/sys/module/${unload_name}" ]; then
		fail "${unload_name} still exists after rmmod"
		return 1
	fi
	echo "[RECLAIM] ${unload_name} references-drained attempts=${unload_attempt}"
	return 0
}

# Auxiliary spacers never count as livepatch generations. They are torn down
# as a batch after the new generation converges, with a failure-safe retry for
# any remaining names so one failure cannot strand the rest of the batch.
cleanup_spacers()
{
	cleanup_rc=0
	remaining_spacers=""
	for spacer_name in ${ACTIVE_SPACERS}; do
		if unload_replaced_module "${spacer_name}"; then
			/bin/busybox rm -f "/tmp/${spacer_name}.ko"
		else
			cleanup_rc=1
			remaining_spacers="${remaining_spacers} ${spacer_name}"
		fi
	done
	ACTIVE_SPACERS="${remaining_spacers}"
	if [ "${cleanup_rc}" -ne 0 ] && [ -z "${remaining_spacers}" ]; then
		fail "spacer cleanup failed without remaining evidence"
	fi
	return "${cleanup_rc}"
}

prepare_spacers()
{
	rng_next
	spacer_count=$((SEED_STATE % 9))
	if [ "${SPACER_FAIL_AT}" -gt 0 ]; then
		spacer_count=${SPACER_FAIL_AT}
	fi
	spacer_index=1
	ACTIVE_SPACERS=""
	echo "[SPACERS] generation=${NEXT_NN} count=${spacer_count}"
	while [ "${spacer_index}" -le "${spacer_count}" ]; do
		rng_next
		padding_bytes=$(((SEED_STATE % 4097) * 16))
		spacer_name=$(/bin/busybox printf 'sp%02d' "${spacer_index}")
		if ! /bin/instantiate-lp /lib/modules/spacer_template.ko "/tmp/${spacer_name}.ko" "${spacer_name}" --template-name spacer_template --text-pad-bytes "${padding_bytes}"; then
			fail "instantiate spacer ${spacer_name} padding=${padding_bytes}"
			return 1
		fi
		echo "[SPACERS] ${spacer_name} allocation_pad=${padding_bytes}"
		if [ "${SPACER_FAIL_AT}" -eq "${spacer_index}" ]; then
			echo "[SPACER_FAULT] injected load failure at ${spacer_name}"
			/bin/busybox rm -f "/tmp/${spacer_name}.ko"
			return 1
		fi
		if ! /bin/busybox insmod "/tmp/${spacer_name}.ko"; then
			fail "load spacer ${spacer_name}"
			/bin/busybox rm -f "/tmp/${spacer_name}.ko"
			return 1
		fi
		ACTIVE_SPACERS="${ACTIVE_SPACERS} ${spacer_name}"
		spacer_index=$((spacer_index + 1))
	done
	return 0
}

cleanup_generation_modules()
{
	if [ -n "${LAST_NN}" ] && [ -w "/sys/module/${LAST_NN}/parameters/retire" ]; then
		echo 1 > "/sys/module/${LAST_NN}/parameters/retire" || \
			fail "retire ${LAST_NN} predecessor trap before cleanup"
	fi
	if [ -n "${LAST_NN}" ] && [ -f "/sys/kernel/livepatch/${LAST_NN}/enabled" ]; then
		echo 0 > "/sys/kernel/livepatch/${LAST_NN}/enabled"
		wait_disabled_gone "${LAST_NN}"
	fi
	remove_number=$((NEXT_NN - 1))
	while [ "${remove_number}" -ge 1 ]; do
		nn=$(/bin/busybox printf '%02d' "${remove_number}")
		if [ -d "/sys/module/lp_${nn}" ]; then
			echo "[CLEANUP] retire lp_${nn}"
			unload_replaced_module "lp_${nn}" || fail "rmmod lp_${nn}"
		fi
		/bin/busybox rm -f "/tmp/lp_${nn}.ko"
		remove_number=$((remove_number - 1))
	done
	if [ -d /sys/module/layout_attacker ]; then
		/bin/busybox rmmod layout_attacker || fail "rmmod layout_attacker"
	fi
	echo "[CLEANUP] unload=complete"
}

# Instantiate the same verified carrier under a new filename for every cycle.
# Only the current generation and its immediate trapped predecessor remain
# loaded. A retired owner is unloaded only after its successor has converged.
stream_generations()
{
	stream_limit="$1"
	while [ "${stream_limit}" = "0" ] || [ "${NEXT_NN}" -le "${stream_limit}" ]; do
		nn=$(/bin/busybox printf '%02d' "${NEXT_NN}")
		if [ "${PREV}" = "0" ] || [ "${PROTECTED}" = "0" ]; then
			PARAM_ARG=""
		else
			PARAM_ARG="poison_addr=0x${PREV}"
		fi
		echo "[Gen ${nn}] load lp_runtime.ko as lp_${nn}.ko ${PARAM_ARG}"
		prepare_spacers || {
			cleanup_spacers
			return 1
		}
		rng_next
		text_pad_bytes=$(((SEED_STATE % 4097) * 16))
		echo "[GEN_PADDING] lp_${nn} text_prefix_bytes=${text_pad_bytes}"
		if ! /bin/instantiate-lp /lib/modules/lp_runtime.ko "/tmp/lp_${nn}.ko" "lp_${nn}" --text-pad-bytes "${text_pad_bytes}"; then
			fail "instantiate runtime carrier for generation ${nn}"
			cleanup_spacers
			return 1
		fi
		# PARAM_ARG is either empty or one trusted poison_addr assignment.
		# shellcheck disable=SC2086
		if ! /bin/busybox insmod "/tmp/lp_${nn}.ko" "generation=${NEXT_NN}" ${PARAM_ARG}; then
			fail "insmod lp_${nn} (${PARAM_ARG:-first-generation})"
			cleanup_spacers
			return 1
		fi
		ATTACK_NN="${LAST_NN}"
		LAST_NN="lp_${nn}"
		TRAP_OWNER_NN="${LAST_NN}"
		GEN_HEALTH=$(health "${LAST_NN}")
		echo "[Gen ${nn}] health ${GEN_HEALTH}"
		cleanup_spacers || {
			fail "post-convergence spacer cleanup failed for lp_${nn}"
			return 1
		}
		case "${GEN_HEALTH}" in
		*"state=ready"*"transition_complete=1"*"timed_out=0"*"optimized=0"*) ;;
		*)
			fail "lp_${nn} did not reach converged ready health"
			return 1
			;;
		esac
		if [ "${NEXT_NN}" -gt 1 ] && [ "${PROTECTED}" = "1" ]; then
			case "${GEN_HEALTH}" in
			*"registered=1"*"armed=1"*) ;;
			*)
				fail "lp_${nn} issued no armed trap"
				return 1
				;;
			esac
		fi
		/bin/busybox cat /proc/cmdline
		CUR=$(/bin/busybox dmesg | /bin/busybox grep "evasive-linux lp_${nn}: new_func" | \
		      /bin/busybox tail -1 | /bin/busybox awk '{print $NF}')
		if [ -z "${CUR}" ]; then
			fail "lp_${nn} placement evidence is missing"
			return 1
		fi
		echo "[Gen ${nn}] placement: ${CUR}"
		if [ "${PREV}" != "0" ] && [ "${CUR}" = "${PREV}" ]; then
			fail "lp_${nn} placement repeats its live predecessor"
			return 1
		fi
		if [ "${PROTECTED}" = "1" ] && [ "${NEXT_NN}" -ge 3 ]; then
			# Owner NN-1 no longer needs its older trap on NN-2. Retiring
			# that probe leaves NN-1's replacement text in place for the
			# current NN trap, then permits NN-2 reclamation.
			retire_owner=$(/bin/busybox printf '%02d' $((NEXT_NN - 1)))
			retire_target=$(/bin/busybox printf '%02d' $((NEXT_NN - 2)))
			echo 1 > "/sys/module/lp_${retire_owner}/parameters/retire" || {
				fail "safely disarm lp_${retire_owner} predecessor trap"
				return 1
			}
			unload_replaced_module "lp_${retire_target}" || {
				fail "unload reclaimed lp_${retire_target}"
				return 1
			}
			/bin/busybox rm -f "/tmp/lp_${retire_target}.ko"
			echo "[RETIRE] lp_${retire_target} unloaded after lp_${nn} convergence"
		elif [ "${PROTECTED}" = "0" ] && [ "${NEXT_NN}" -ge 3 ]; then
			retire_target=$(/bin/busybox printf '%02d' $((NEXT_NN - 2)))
			unload_replaced_module "lp_${retire_target}" || {
				fail "unload unprotected lp_${retire_target}"
				return 1
			}
			/bin/busybox rm -f "/tmp/lp_${retire_target}.ko"
			echo "[RETIRE] lp_${retire_target} unloaded after lp_${nn} convergence"
		fi
		resident_expected=1
		if [ "${NEXT_NN}" -gt 1 ]; then
			resident_expected=2
			if [ ! -d "/sys/module/${ATTACK_NN}" ]; then
				fail "trapped predecessor ${ATTACK_NN} disappeared before residence check"
				return 1
			fi
		fi
		resident_count=0
		for module_dir in /sys/module/lp_[0-9]*; do
			[ -d "${module_dir}" ] || continue
			resident_count=$((resident_count + 1))
		done
		if [ ! -d "/sys/module/${LAST_NN}" ] || [ "${resident_count}" -ne "${resident_expected}" ]; then
			fail "resident set ${resident_count} != ${resident_expected} at ${LAST_NN}"
			return 1
		fi
		echo "[RESIDENT] live_generation_modules=${resident_count} current=${LAST_NN} trapped_predecessor=${ATTACK_NN}"
		ATTACK_ADDR=${PREV}
		PREV=${CUR}
		NEXT_NN=$((NEXT_NN + 1))
		if [ "${INTERVAL_MS}" -gt 0 ] &&
		   { [ "${stream_limit}" = "0" ] || [ "${NEXT_NN}" -le "${stream_limit}" ]; }; then
			/bin/busybox usleep "$((INTERVAL_MS * 1000))"
		fi
	done
	echo "[SCHEDULER] bounded observation complete through ${LAST_NN}; resident set returns to two after each transient load"
	return 0
}

# If preparation or any later stage fails, drain any surviving spacers.
trap cleanup_spacers EXIT

# Dedicated spacer preparation failure: at least one real spacer is loaded,
# a later loader is deliberately interrupted, and the complete batch must drain.
case " ${BOOTCMD} " in
*" evasive_spacer_fail_at=2 "*)
	echo "[SPACER_FAULT] exercising preparation cleanup after one loaded spacer"
	spacer_loaded_before=0
	if prepare_spacers; then
		fail "spacer failure injection returned success"
	fi
	if [ -d /sys/module/sp01 ]; then
		spacer_loaded_before=1
	fi
	echo "[SPACER_FAULT] sp01 present before injected cleanup=${spacer_loaded_before}"
	if [ "${spacer_loaded_before}" -ne 1 ]; then
		fail "spacer failure injection did not first load a real carrier"
	fi
	cleanup_spacers || fail "spacer fault cleanup failed"
	if [ -d /sys/module/sp01 ] || [ -d /sys/module/sp02 ]; then
		fail "a spacer survived its batch failure"
	else
		echo "[SPACER_FAULT] both generation-independent spacer identities absent"
	fi
	if [ -f /tmp/sp01.ko ] || [ -f /tmp/sp02.ko ]; then
		fail "a spacer carrier file survived its batch failure"
	else
		echo "[SPACER_FAULT] spacer carrier files removed"
	fi
	if [ -n "${ACTIVE_SPACERS}" ]; then
		fail "spacer tracking retains stale names: ${ACTIVE_SPACERS}"
	fi
	if [ "${FAILURES}" -eq 0 ]; then
		echo "[SPACER_FAULT] injected batch cleanup and no-leak control: PASS"
	else
		echo "[SPACER_FAULT] injected batch cleanup and no-leak control: FAIL (${FAILURES})"
	fi
	shutdown_demo
	;;
esac

# Actual register- and arm-failure injections are a separate executable boot.
# Invalid poison_addr exercises register_kprobe itself, not a log-only mock.
case " ${BOOTCMD} " in
*" evasive_fault "*)
	echo "[FAULT] registration and post-convergence arm failure controls"
	/bin/instantiate-lp /lib/modules/lp_runtime.ko /tmp/lp_01.ko lp_01
	/bin/instantiate-lp /lib/modules/lp_runtime.ko /tmp/lp_02.ko lp_02
	/bin/busybox insmod /tmp/lp_01.ko generation=1 || fail "lp_01 load in fault boot"
	if /bin/busybox insmod /tmp/lp_02.ko generation=2 poison_addr=0x1 2>/dev/null; then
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
	/bin/busybox insmod /tmp/lp_02.ko generation=2 "poison_addr=0x${PREV}" inject_arm_error=1 || \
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
		unload_replaced_module "lp_${nn}" || fail "fault cleanup lp_${nn}"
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
echo "  evasive-linux demo 03: continuous livepatch replacement + bounded retirement"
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

run_checks()
{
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
	/bin/busybox insmod /lib/modules/attacker.ko "addr=0x${ATTACK_ADDR}" \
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
echo "[TRAP_STATUS] $(health "${TRAP_OWNER_NN}") $(/bin/busybox cat "/sys/module/${TRAP_OWNER_NN}/parameters/last_hit" 2>/dev/null)"

LB=$(/bin/busybox cat /etc/linux_banner.static)
/bin/busybox insmod /lib/modules/layout_attacker.ko "addr=0x${LB}" || fail "layout attacker insmod"
LEGIT=$(/bin/busybox cat /proc/cmdline)
WORK=$(/bin/busybox printf "3\n1\n2\n" | /bin/busybox sort | /bin/busybox awk '{s=s $1} END {print s}')

ATT=$(/bin/busybox dmesg | /bin/busybox grep "attacker: call to" | /bin/busybox tail -1)
case "${ATT}" in
*"returned -13, stale code output: ''"*) echo "[NEGATIVE] stale-pointer injection: BLOCKED" ;;
*"returned 0, stale code output: 'evasive-linux ${ATTACK_NN}"*) echo "[NEGATIVE] stale-pointer injection: SUCCEEDED (stale code ran)" ;;
*) fail "unknown stale-call result ${ATT}" ;;
esac
if /bin/busybox dmesg | /bin/busybox grep -q "layout-attacker: read at .* OK: 'Linux version"; then
	echo "[NEGATIVE] hardcoded-layout read: SUCCEEDED (kernel at published address)"
elif /bin/busybox dmesg | /bin/busybox grep -q "layout-attacker: read at"; then
	echo "[NEGATIVE] hardcoded-layout read: DEFEATED"
else
	fail "layout attacker result missing"
fi
if [ "${LEGIT}" = "evasive-linux ${LAST_NN} — generation ${LAST_NN#lp_}" ]; then
	echo "[SUCCESS] legit caller reaches current generation: OK"
else
	fail "legit current-generation caller failed: ${LEGIT}"
fi
if [ "${WORK}" = "123" ] && [ "$((6 * 7))" = "42" ]; then
	echo "[SUCCESS] userland workload: OK"
else
	fail "userland workload failed"
fi
}

# A bounded run proves more than the original five generations and tears down.
# With the default zero limit, demonstrate the controls after generation five
# and then keep replacing indefinitely with a two-generation resident set.
if [ "${MAX_CYCLES}" -gt 0 ]; then
	stream_generations "${MAX_CYCLES}" || fail "bounded continuous scheduler failed"
else
	stream_generations 5 || fail "initial continuous scheduler failed"
fi
if [ "${FAILURES}" -eq 0 ]; then
	run_checks
fi
if [ "${MAX_CYCLES}" = "0" ] && [ "${FAILURES}" -eq 0 ]; then
	echo "[CONTINUOUS] no generation limit; lp_NN instances continue until stopped"
	stream_generations 0 || fail "continuous scheduler stopped on error"
fi

cleanup_generation_modules
if [ "${FAILURES}" -eq 0 ]; then
	echo "[DEMO03] all in-guest assertions: PASS"
else
	echo "[DEMO03] all in-guest assertions: FAIL (${FAILURES})"
fi
shutdown_demo

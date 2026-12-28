#!/bin/busybox sh
# Concurrent legitimate /proc/cmdline reader for demo 03's SMP stress.

worker="${1:?worker id}"
calls=0
transitions=0

while [ ! -f /tmp/evasive-legit.stop ]; do
	if ! output=$(/bin/busybox cat /proc/cmdline 2>/dev/null); then
		echo "worker=${worker} read-failed calls=${calls}" > "/tmp/evasive-legit.${worker}.failure"
		exit 1
	fi
	if [ "${output}" != "${EVASIVE_BOOTCMD}" ]; then
		case "${output}" in
		"evasive-linux lp_"[0-9]*" — generation "[0-9]*) ;;
		*)
			echo "worker=${worker} rejected-output=${output}" > "/tmp/evasive-legit.${worker}.failure"
			exit 1
			;;
		esac
	fi
	calls=$((calls + 1))
	for transition in /sys/kernel/livepatch/lp_*/transition; do
		[ -f "${transition}" ] || continue
		if [ "$(/bin/busybox cat "${transition}" 2>/dev/null)" = "1" ]; then
			transitions=$((transitions + 1))
		fi
	done
done

echo "worker=${worker} calls=${calls} transitions=${transitions}" > "/tmp/evasive-legit.${worker}.stats"

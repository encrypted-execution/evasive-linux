#!/usr/bin/env bash
# Record exact source/reproduction inputs and hashes for every CI artifact set.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
MODE="${1:?artifact mode: demo-01|demo-02|continuous}"
case "${MODE}" in
    demo-01)
        INITRD=build/rootfs.cpio.gz
        BUILD="bash scripts/build-livepatch-demo.sh"
        BOOT="bash scripts/run-qemu.sh 2>&1 | tee build/qemu-01.log"
        ASSERT="bash scripts/assert-demo-01.sh build/qemu-01.log"
        ;;
    demo-02)
        INITRD=build/rootfs-double.cpio.gz
        BUILD="bash scripts/build-double-livepatch-demo.sh"
        BOOT="INITRD=${INITRD} bash scripts/run-qemu.sh 2>&1 | tee build/qemu-02.log"
        ASSERT="DISTINCT addresses + baseline_restored=exact in build/qemu-02.log"
        ;;
    continuous)
        INITRD=build/rootfs-continuous.cpio.gz
        BUILD="bash scripts/build-continuous-demo.sh"
        BOOT="TIMEOUT=240 INITRD=${INITRD} APPEND='console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_cycles=8 evasive_interval_ms=25' bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03.log"
        ASSERT="bash scripts/assert-demo-03.sh success build/qemu-03.log && bash scripts/assert-demo-03.sh negative build/qemu-03.log"
        ;;
    *)
        echo "unknown artifact mode: ${MODE}" >&2
        exit 2
        ;;
esac

[ -f "${INITRD}" ] || { echo "missing ${INITRD}" >&2; exit 1; }
COMMIT=$(git rev-parse HEAD)
if git diff --quiet && git diff --cached --quiet; then
    SOURCE_STATE=clean
else
    SOURCE_STATE=dirty
fi
CREATED_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)
BASE_IMAGE=$(awk '/^FROM /{print $NF}' docker/Dockerfile.kbuild)
{
    echo "schema=evasive-linux-artifacts-v1"
    echo "mode=${MODE}"
    echo "created_utc=${CREATED_UTC}"
    echo "source_repository=https://github.com/encrypted-execution/evasive-linux"
    echo "source_commit=${COMMIT}"
    echo "source_state_at_build=${SOURCE_STATE}"
    echo "kernel_release=6.6.30"
    echo "busybox_release=1.36.1"
    echo "base_image=${BASE_IMAGE}"
    echo "upstream_source_hashes=build/upstream-sources.sha256"
    echo "artifact_hashes=build/SHA256SUMS"
    echo "standalone_initramfs_module_comparison=build/standalone-modules.sha256 vs build/initramfs-modules.sha256"
    echo "reproduce_checkout=git checkout ${COMMIT}"
    echo "reproduce_build=${BUILD}"
    echo "reproduce_boot=${BOOT}"
    echo "reproduce_assert=${ASSERT}"
    if [ "${MODE}" = continuous ]; then
        echo "reproduce_offset_trace_boot=TIMEOUT=300 SMP=4 INITRD=${INITRD} APPEND='console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_cycles=40 evasive_interval_ms=25' bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03-offsets.log"
        echo "reproduce_offset_stats=python3 scripts/analyze-offsets.py build/qemu-03-offsets.log --generations 40 --json build/offset-stats.json"
    echo "offset_evidence_hashes=build/offset-evidence.sha256 (generated after trace and replay; not part of primary build hashes)"
        printf '%s\n' "reproduce_offset_replay_boot=TRACE_SEED=\$(sed -n 's/.*\\[ENTROPY\\] input_seed=\\(0x[0-9a-fA-F]*\\).*/\\1/p' build/qemu-03-offsets.log | head -1); TIMEOUT=300 SMP=4 INITRD=${INITRD} APPEND=\"console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_cycles=40 evasive_interval_ms=25 evasive_seed=\${TRACE_SEED}\" bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03-offsets-replay.log"
        echo "reproduce_offset_replay_stats=python3 scripts/analyze-offsets.py build/qemu-03-offsets-replay.log --expect-offsets build/qemu-03-offsets.log --generations 40 --json build/offset-replay-stats.json"
        echo "reproduce_unbounded_boot=TIMEOUT=90 SMP=4 INITRD=${INITRD} APPEND='console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_interval_ms=1' bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03-unbounded.log"
        echo "reproduce_unbounded_assert=bash scripts/assert-demo-03.sh continuous build/qemu-03-unbounded.log"
    fi
    echo "runtime_coverage=QEMU x86_64 TCG; logs are runtime evidence; host static tests are not SMP/fault injection proof"
} > build/artifact-manifest.txt
cp provenance/upstream-sources.sha256 build/upstream-sources.sha256

# Demo 03 produces this file during its build; demos 01/02 only have
# System.map. Derive the static banner address reproducibly for all three, and
# if a builder did supply one, require that it agrees with the source map.
EXPECTED_BANNER=$(awk '$3 == "linux_banner" { print $1; found=1; exit }
    END { if (!found) exit 1 }' build/System.map)
test -n "${EXPECTED_BANNER}" || { echo "linux_banner missing from build/System.map" >&2; exit 1; }
if [ -f build/linux_banner.static ]; then
    [ "$(cat build/linux_banner.static)" = "${EXPECTED_BANNER}" ] || {
        echo "build/linux_banner.static disagrees with build/System.map" >&2
        exit 1
    }
else
    printf '%s\n' "${EXPECTED_BANNER}" > build/linux_banner.static
fi
test -s build/linux_banner.static

shopt -s nullglob
ARTIFACTS=(
    build/bzImage build/busybox build/System.map build/linux_banner.static
    build/*.ko build/*.cpio.gz build/*.config build/*modules.sha256
    build/artifact-manifest.txt build/upstream-sources.sha256
)
if [ "${MODE}" = continuous ]; then
    ARTIFACTS+=(build/instantiate-lp)
fi
sha256sum "${ARTIFACTS[@]}" > build/SHA256SUMS
sha256sum -c build/SHA256SUMS >/dev/null
if ! diff -u build/standalone-modules.sha256 build/initramfs-modules.sha256; then
    echo "standalone and initramfs module hashes differ" >&2
    exit 1
fi

echo "Wrote build/artifact-manifest.txt and build/SHA256SUMS"

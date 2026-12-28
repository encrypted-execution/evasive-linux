#!/usr/bin/env bash
# Build demo 03: one reusable livepatch carrier, continuously instantiated
# by the init script, plus protected, unprotected, and failure controls.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
KBUILD_IMAGE="${KBUILD_IMAGE:-evasive-linux-kbuild}"

NEED_REBUILD=0
if docker image inspect "${KBUILD_IMAGE}" >/dev/null 2>&1; then
    if ! docker run --rm --user root "${KBUILD_IMAGE}" \
            bash -c '[ -d /usr/lib/gcc/x86_64-linux-gnu/13/plugin ] && [ -f /opt/SUPPLY_CHAIN_VERIFIED ]' \
            >/dev/null 2>&1; then
        echo "  evasive-linux-kbuild image is stale; rebuilding"
        NEED_REBUILD=1
    fi
fi
if [ "${NEED_REBUILD}" = "1" ] || \
   ! docker image inspect "${KBUILD_IMAGE}" >/dev/null 2>&1; then
    docker buildx build --load \
        -t "${KBUILD_IMAGE}" \
        -f docker/Dockerfile.kbuild .
fi

mkdir -p build
# Do not let artifacts from the retired finite prebuilt-demo implementation
# leak into the current runtime-carrier manifest on repeated local builds.
rm -f build/lp_01.ko build/lp_02.ko build/lp_03.ko build/lp_04.ko build/lp_05.ko
cat > tmp-driver-continuous.sh <<'INSIDE'
#!/bin/bash
set -euo pipefail
cd /work

echo "=== Build kernel: livepatch, SMP, and randomization ==="
cd /opt/linux
make mrproper >/dev/null 2>&1 || true
make tinyconfig >/dev/null
cat /work/kernel/livepatch.config >> .config
cat /work/kernel/randomize.config >> .config
head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' \
    > scripts/gcc-plugins/randstruct.seed
make olddefconfig >/dev/null
if ! grep -q "^CONFIG_RANDSTRUCT_FULL=y" .config; then
    scripts/config --disable RANDSTRUCT_NONE
    scripts/config --enable RANDSTRUCT_FULL
    (yes "" | make oldconfig >/dev/null 2>&1) || true
    make olddefconfig >/dev/null 2>&1 || true
fi
grep -E "^CONFIG_(LIVEPATCH|KPROBES|SMP|RANDOMIZE_BASE|RANDOMIZE_MEMORY|VMAP_STACK|RANDOMIZE_KSTACK|RANDSTRUCT|SLAB_FREELIST|SHUFFLE_PAGE)" .config
for c in LIVEPATCH KPROBES OPTPROBES KPROBES_ON_FTRACE SMP HOTPLUG_CPU ACPI \
         RELOCATABLE RANDOMIZE_BASE RANDOMIZE_MEMORY \
         VMAP_STACK RANDOMIZE_KSTACK_OFFSET RANDOMIZE_KSTACK_OFFSET_DEFAULT \
         STACKPROTECTOR_STRONG \
         SLAB_FREELIST_RANDOM SLAB_FREELIST_HARDENED SHUFFLE_PAGE_ALLOCATOR \
         RANDSTRUCT_FULL; do
    grep -q "^CONFIG_${c}=y" .config || { echo "FAIL: CONFIG_${c} not =y"; exit 1; }
done
cp .config /work/build/continuous.config
bash /work/scripts/check-kernel-api.sh /opt/linux
make -j"$(nproc)" bzImage 2>&1 | tail -3
make -j"$(nproc)" modules 2>&1 | tail -3
cp arch/x86/boot/bzImage /work/build/bzImage
cp System.map /work/build/System.map
awk '$3 == "linux_banner" {print $1}' System.map > /work/build/linux_banner.static
test -s /work/build/linux_banner.static

echo "=== Build reusable runtime livepatch and test modules ==="
cd /work/livepatches
make -C /opt/linux M=/work/livepatches modules 2>&1 | tail -15
MODULES=(lp_runtime.ko spacer_template.ko attacker.ko layout_attacker.ko)
ls -la "${MODULES[@]}"
cp "${MODULES[@]}" /work/build/
make -C /opt/linux M=/work/livepatches clean >/dev/null 2>&1 || true
rm -f /work/livepatches/lp_0?.c
cc -O2 -static -Wall -Wextra -Werror \
    -o /work/build/instantiate-lp /work/scripts/instantiate-lp.c

echo "=== Build BusyBox and assemble initramfs ==="
cd /opt/busybox
make distclean >/dev/null 2>&1 || true
make defconfig >/dev/null
sed -i 's|^# CONFIG_STATIC.*|CONFIG_STATIC=y|' .config
for cfg in CONFIG_FEATURE_WTMP CONFIG_FEATURE_UTMP CONFIG_TC; do
    sed -i "s|^${cfg}=y|# ${cfg} is not set|" .config
done
make -j"$(nproc)" >/dev/null 2>&1
cp busybox /work/build/busybox
ROOT=/tmp/rootfs-continuous
rm -rf "${ROOT}"
mkdir -p "${ROOT}"/{bin,sbin,etc,proc,sys,dev,tmp,root,lib/modules}
cp /work/build/busybox "${ROOT}/bin/busybox"
for a in ash sh ls cat mount echo poweroff init insmod rmmod ln dmesg \
         grep awk head tail printf cut sort sed sleep usleep taskset touch rm od; do
    ln -sf busybox "${ROOT}/bin/${a}"
done
cp "${MODULES[@]/#//work/build/}" "${ROOT}/lib/modules/"
cp /work/build/linux_banner.static "${ROOT}/etc/linux_banner.static"
cp /work/build/instantiate-lp "${ROOT}/bin/instantiate-lp"
cp /work/scripts/demo-03-init.sh "${ROOT}/init"
cp /work/scripts/demo-03-legit-worker.sh "${ROOT}/bin/legit-worker"
chmod +x "${ROOT}/init" "${ROOT}/bin/legit-worker" "${ROOT}/bin/instantiate-lp"
ln -sf /init "${ROOT}/sbin/init"

# Hash/cmp evidence covers the shipped standalone bytes and initramfs bytes.
( cd /work/build && sha256sum "${MODULES[@]}" ) > /work/build/standalone-modules.sha256
( cd "${ROOT}/lib/modules" && sha256sum "${MODULES[@]}" ) > /work/build/initramfs-modules.sha256
diff -u /work/build/standalone-modules.sha256 /work/build/initramfs-modules.sha256
for module in "${MODULES[@]}"; do
    cmp "/work/build/${module}" "${ROOT}/lib/modules/${module}"
done

cd "${ROOT}"
find . -print0 | cpio --null -ov --format=newc 2>/dev/null \
    | gzip -9 > /work/build/rootfs-continuous.cpio.gz
INSIDE
chmod +x tmp-driver-continuous.sh

docker run --rm --user root \
    -v "$PWD":/work \
    "${KBUILD_IMAGE}" \
    bash /work/tmp-driver-continuous.sh
rm -f tmp-driver-continuous.sh
bash scripts/write-artifact-manifest.sh continuous
ls -la build/bzImage build/lp_*.ko build/attacker.ko build/layout_attacker.ko \
       build/rootfs-continuous.cpio.gz build/artifact-manifest.txt build/SHA256SUMS

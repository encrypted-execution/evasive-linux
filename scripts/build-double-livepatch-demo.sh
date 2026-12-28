#!/usr/bin/env bash
# Build demo 02: two livepatch placements and an atomic-replace control.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"
KBUILD_IMAGE="${KBUILD_IMAGE:-evasive-linux-kbuild}"

if ! docker image inspect "${KBUILD_IMAGE}" >/dev/null 2>&1 || \
   ! docker run --rm --user root "${KBUILD_IMAGE}" \
       test -f /opt/SUPPLY_CHAIN_VERIFIED >/dev/null 2>&1; then
    docker buildx build --load \
        -t "${KBUILD_IMAGE}" \
        -f docker/Dockerfile.kbuild .
fi

mkdir -p build
# Demo 01 and demo 02 have their own System.map/static-banner evidence.
rm -f build/linux_banner.static
cat > tmp-driver-double.sh <<'INSIDE'
#!/bin/bash
set -euo pipefail
cd /work
cd /opt/linux
make mrproper >/dev/null 2>&1 || true
make tinyconfig >/dev/null
cat /work/kernel/livepatch.config >> .config
make olddefconfig >/dev/null
grep -E "^CONFIG_(LIVEPATCH|DYNAMIC_FTRACE|UNWINDER_ORC)" .config
cp .config /work/build/demo-02.config
bash /work/scripts/check-kernel-api.sh /opt/linux
make -j"$(nproc)" bzImage 2>&1 | tail -3
make -j"$(nproc)" modules 2>&1 | tail -3
cp arch/x86/boot/bzImage /work/build/bzImage
cp System.map /work/build/System.map

cd /work/livepatches
make -C /opt/linux M=/work/livepatches modules 2>&1 | tail -10
MODULES=(lp1.ko lp2.ko attacker.ko layout_attacker.ko)
cp "${MODULES[@]}" /work/build/
make -C /opt/linux M=/work/livepatches clean >/dev/null 2>&1 || true

cd /opt/busybox
make distclean >/dev/null 2>&1 || true
make defconfig >/dev/null
sed -i 's|^# CONFIG_STATIC.*|CONFIG_STATIC=y|' .config
for cfg in CONFIG_FEATURE_WTMP CONFIG_FEATURE_UTMP CONFIG_TC; do
    sed -i "s|^${cfg}=y|# ${cfg} is not set|" .config
done
make -j"$(nproc)" >/dev/null 2>&1
cp busybox /work/build/busybox
ROOT=/tmp/rootfs-double
rm -rf "${ROOT}"
mkdir -p "${ROOT}"/{bin,sbin,etc,proc,sys,dev,tmp,root,lib/modules}
cp /work/build/busybox "${ROOT}/bin/busybox"
for a in ash sh ls cat mount echo poweroff init insmod rmmod ln dmesg \
         grep awk tail usleep; do
    ln -sf busybox "${ROOT}/bin/${a}"
done
# Demo 02 carries all built standalone modules and verifies every shipped copy.
cp "${MODULES[@]/#//work/build/}" "${ROOT}/lib/modules/"
( cd /work/build && sha256sum "${MODULES[@]}" ) > /work/build/standalone-modules.sha256
( cd "${ROOT}/lib/modules" && sha256sum "${MODULES[@]}" ) > /work/build/initramfs-modules.sha256
diff -u /work/build/standalone-modules.sha256 /work/build/initramfs-modules.sha256
for module in "${MODULES[@]}"; do
    cmp "/work/build/${module}" "${ROOT}/lib/modules/${module}"
done
cp /work/scripts/demo-02-init.sh "${ROOT}/init"
chmod +x "${ROOT}/init"
ln -sf /init "${ROOT}/sbin/init"
cd "${ROOT}"
find . -print0 | cpio --null -ov --format=newc 2>/dev/null \
    | gzip -9 > /work/build/rootfs-double.cpio.gz
INSIDE
chmod +x tmp-driver-double.sh

docker run --rm --user root \
    -v "$PWD":/work \
    "${KBUILD_IMAGE}" \
    bash /work/tmp-driver-double.sh
rm -f tmp-driver-double.sh
bash scripts/write-artifact-manifest.sh demo-02
ls -la build/bzImage build/lp1.ko build/lp2.ko build/rootfs-double.cpio.gz \
       build/artifact-manifest.txt build/SHA256SUMS

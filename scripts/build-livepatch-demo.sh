#!/usr/bin/env bash
# Build demo 01: upstream sample livepatch with exact revert verification.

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
# Re-derive this demo's static banner from its current System.map. A retained
# address from demo 03 is not valid for this different configuration.
rm -f build/linux_banner.static
cat > tmp-driver.sh <<'INSIDE'
#!/bin/bash
set -euo pipefail
cd /work
cd /opt/linux
make mrproper >/dev/null 2>&1 || true
make tinyconfig >/dev/null
cat /work/kernel/livepatch.config >> .config
make olddefconfig >/dev/null
grep -E "^CONFIG_(LIVEPATCH|DYNAMIC_FTRACE|UNWINDER_ORC|SAMPLE_LIVEPATCH)" .config
cp .config /work/build/demo-01.config
bash /work/scripts/check-kernel-api.sh /opt/linux
make -j"$(nproc)" bzImage 2>&1 | tail -3
make -j"$(nproc)" modules 2>&1 | tail -3
cp arch/x86/boot/bzImage /work/build/bzImage
cp System.map /work/build/System.map
LP_KO=$(find samples/livepatch -name 'livepatch-sample.ko' | head -1)
test -n "${LP_KO}"
cp "${LP_KO}" /work/build/livepatch-sample.ko

cd /opt/busybox
make distclean >/dev/null 2>&1 || true
make defconfig >/dev/null
sed -i 's|^# CONFIG_STATIC.*|CONFIG_STATIC=y|' .config
for cfg in CONFIG_FEATURE_WTMP CONFIG_FEATURE_UTMP CONFIG_TC; do
    sed -i "s|^${cfg}=y|# ${cfg} is not set|" .config
done
make -j"$(nproc)" >/dev/null 2>&1
cp busybox /work/build/busybox
ROOT=/tmp/rootfs
rm -rf "${ROOT}"
mkdir -p "${ROOT}"/{bin,sbin,etc,proc,sys,dev,tmp,root,lib/modules}
cp /work/build/busybox "${ROOT}/bin/busybox"
for a in ash sh ls cat mount echo poweroff init insmod rmmod ln usleep; do
    ln -sf busybox "${ROOT}/bin/${a}"
done
cp /work/build/livepatch-sample.ko "${ROOT}/lib/modules/livepatch-sample.ko"
cmp /work/build/livepatch-sample.ko "${ROOT}/lib/modules/livepatch-sample.ko"
sha256sum /work/build/livepatch-sample.ko > /work/build/standalone-modules.sha256
( cd "${ROOT}/lib/modules" && sha256sum livepatch-sample.ko ) > /work/build/initramfs-modules.sha256
# Normalize the absolute standalone path before comparing hash records.
sed -i 's|/work/build/||' /work/build/standalone-modules.sha256
diff -u /work/build/standalone-modules.sha256 /work/build/initramfs-modules.sha256
cp /work/scripts/demo-01-init.sh "${ROOT}/init"
chmod +x "${ROOT}/init"
ln -sf /init "${ROOT}/sbin/init"
cd "${ROOT}"
find . -print0 | cpio --null -ov --format=newc 2>/dev/null \
    | gzip -9 > /work/build/rootfs.cpio.gz
INSIDE
chmod +x tmp-driver.sh

docker run --rm --user root \
    -v "$PWD":/work \
    "${KBUILD_IMAGE}" \
    bash /work/tmp-driver.sh
rm -f tmp-driver.sh
bash scripts/write-artifact-manifest.sh demo-01
ls -la build/bzImage build/livepatch-sample.ko build/rootfs.cpio.gz \
       build/artifact-manifest.txt build/SHA256SUMS

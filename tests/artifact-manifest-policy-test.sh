#!/usr/bin/env bash
# Demonstrate banner-artifact generation and tamper rejection for every demo.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/evasive-manifest.XXXXXX")
trap 'rm -rf "${TMP}"' EXIT

mkdir -p "${TMP}/build" "${TMP}/scripts" "${TMP}/provenance" "${TMP}/docker"
cp "${REPO_ROOT}/scripts/write-artifact-manifest.sh" "${TMP}/scripts/write-artifact-manifest.sh"
cp "${REPO_ROOT}/docker/Dockerfile.kbuild" "${TMP}/docker/Dockerfile.kbuild"
cp "${REPO_ROOT}/provenance/upstream-sources.sha256" "${TMP}/provenance/upstream-sources.sha256"
printf 'stub kernel\n' > "${TMP}/build/bzImage"
printf 'stub busybox\n' > "${TMP}/build/busybox"
printf 'stub module\n' > "${TMP}/build/lp_01.ko"
printf 'stub config\n' > "${TMP}/build/demo.config"
printf 'stub rootfs\n' > "${TMP}/build/rootfs.cpio.gz"
printf 'modules\n' > "${TMP}/build/standalone-modules.sha256"
cp "${TMP}/build/standalone-modules.sha256" "${TMP}/build/initramfs-modules.sha256"
printf '00000001 A some_other_symbol\n00000002 A linux_banner\n' > "${TMP}/build/System.map"

# write-artifact-manifest uses HEAD only for source provenance.
git -C "${TMP}" init -q
git -C "${TMP}" add .
GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com \
GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com \
    git -C "${TMP}" commit -qm fixture

(
    cd "${TMP}"
    bash "${TMP}/scripts/write-artifact-manifest.sh" demo-01
)
[ "$(cat "${TMP}/build/linux_banner.static")" = "00000002" ]
(cd "${TMP}" && sha256sum -c build/SHA256SUMS >/dev/null)
echo "demo-01/02 shared path derives missing banner from System.map: PASS"

printf 'tampered\n' > "${TMP}/build/linux_banner.static"
if (
    cd "${TMP}"
    bash "${TMP}/scripts/write-artifact-manifest.sh" demo-01 >/dev/null 2>&1
); then
    echo "FAIL: a preexisting banner that disagrees with System.map was accepted" >&2
    exit 1
fi
echo "demo-01/02 existing-but-inconsistent banner is rejected: PASS"

rm "${TMP}/build/System.map"
if (
    cd "${TMP}"
    bash "${TMP}/scripts/write-artifact-manifest.sh" demo-01 >/dev/null 2>&1
); then
    echo "FAIL: missing System.map/banner evidence was accepted" >&2
    exit 1
fi
echo "missing banner source is fatal, not optional evidence: PASS"

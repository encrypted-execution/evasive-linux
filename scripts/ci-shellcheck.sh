#!/usr/bin/env bash
# Run an exactly pinned ShellCheck release against every boot/build script.

set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="0.11.0"
ARCHIVE_SHA256="8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198"
TOOLS_DIR="${REPO_ROOT}/build/tools"
ARCHIVE="${TOOLS_DIR}/shellcheck-v${VERSION}.linux.x86_64.tar.xz"
BINARY="${TOOLS_DIR}/shellcheck-v${VERSION}/shellcheck"
mkdir -p "${TOOLS_DIR}"

if [ ! -x "${BINARY}" ]; then
    curl --fail --location --silent --show-error --retry 3 \
        "https://github.com/koalaman/shellcheck/releases/download/v${VERSION}/shellcheck-v${VERSION}.linux.x86_64.tar.xz" \
        --output "${ARCHIVE}"
    echo "${ARCHIVE_SHA256}  ${ARCHIVE}" | sha256sum -c -
    rm -rf "${TOOLS_DIR}/shellcheck-v${VERSION}"
    tar -xJf "${ARCHIVE}" -C "${TOOLS_DIR}"
fi
"${BINARY}" --version
mapfile -t SCRIPTS < <(find "${REPO_ROOT}/scripts" -maxdepth 1 -name '*.sh' -print | sort)
"${BINARY}" "${SCRIPTS[@]}"

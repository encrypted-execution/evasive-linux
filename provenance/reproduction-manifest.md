# Reproduction and artifact manifest

This file records inputs reviewed on **2026-12-26**. CI-generated
`build/artifact-manifest.txt` adds the exact source commit, per-build output
list, initramfs and assertion commands; `build/SHA256SUMS` hashes those actual
artifacts. The historical five-generation console excerpts in the main README
and paper are not substituted for these current artifacts.

## Source inputs

| Input | Immutable identity / trust root |
|---|---|
| Linux 6.6.30 | `linux-6.6.30.tar.xz`, SHA-256 `b66a5b863b0f8669448b74ca83bd641a856f164b29956e539bbcb5fdeeab9cc6` |
| Linux detached signature | `linux-6.6.30.tar.sign` over the uncompressed tar; primary key fingerprint `647F28654894E3BD457199BE38DBBDC86092693E` (Greg Kroah-Hartman, <https://www.kernel.org/signature.html>) |
| BusyBox 1.36.1 | `busybox-1.36.1.tar.bz2`, SHA-256 `b8cc24c9574d809e7279c3be349795c5d5ceb6fdf19ca709f80cde50e47de314` |
| BusyBox detached signature | `busybox-1.36.1.tar.bz2.sig`; primary key fingerprint `C9E9416F76E610DBD09D040F47B70C55ACC9965B` (Denis Vlasenko) |
| Ubuntu 24.04 build base | linux/amd64 manifest `sha256:2cdbdced2e493da98397988c0b9d4da21e8d4e4294a9bda51ee17d2df95e246a` |
| ShellCheck 0.11.0 linux/x86_64 | release archive SHA-256 `8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198` |

The Dockerfile fails before extraction on either checksum/signature mismatch.
Public keys are fetched using kernel.org's documented WKD procedure and the
maintainer's published BusyBox key URL; both downloaded primary fingerprints
must equal the pinned full fingerprints. `provenance/upstream-sources.sha256`
is copied into every current CI artifact set.

`provenance/linux-6.6.30-api.sha256` byte-pins the six source files used by
`check-kernel-api.sh`. That checker verifies the completion callback, global
transition exclusion, exported probe registration/enable operations, and the
exact `post_handler`/IP-rewrite semantics. It also ensures the module does not
reference Linux 6.6.30's non-exported `wait_for_kprobe_optimizer()`.

## Workflow actions

The current official major tags were resolved through each official GitHub
repository's `git/ref/tags/<major>` API on 2026-12-26. The full commit SHA is
used by CI with a human-readable adjacent comment:

- `actions/checkout@v7` → `3d3c42e5aac5ba805825da76410c181273ba90b1`
- `actions/upload-artifact@v7` → `cf430e030ddbb5b0abf93d22962f4752f3646cd9`
- `docker/setup-buildx-action@v4` → `f87e5991a6d7451dcb8d9637bfbc97413f497069`

The workflow grants only `contents: read`. Updates require resolving and
reviewing a new official ref, then changing both SHA and comment.

## Reproduce current QEMU evidence

Build tools: Docker with buildx; x86_64 Linux capable of running the pinned
amd64 image, or equivalent emulation. Runtime tools: QEMU x86_64 and coreutils.

```bash
git checkout <source_commit from build/artifact-manifest.txt>

# Demo 01: literal baseline/final equality, completed disable and unload.
bash scripts/build-livepatch-demo.sh
TIMEOUT=180 bash scripts/run-qemu.sh 2>&1 | tee build/qemu-01.log
bash scripts/assert-demo-01.sh build/qemu-01.log

# Five deterministic placements, SMP callers, stale blocks and hit counters.
bash scripts/build-continuous-demo.sh
TIMEOUT=240 SMP=4 INITRD=build/rootfs-continuous.cpio.gz \
  bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03.log
bash scripts/assert-demo-03.sh success build/qemu-03.log
bash scripts/assert-demo-03.sh negative build/qemu-03.log

# The same stale body MUST execute when unprotected.
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers nokaslr evasive_unprotected" \
  TIMEOUT=240 SMP=4 INITRD=build/rootfs-continuous.cpio.gz \
  bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03-control.log
bash scripts/assert-demo-03.sh control build/qemu-03-control.log

# Real registration rejection plus terminal injected arm-health failure.
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_fault" \
  TIMEOUT=180 SMP=4 INITRD=build/rootfs-continuous.cpio.gz \
  bash scripts/run-qemu.sh 2>&1 | tee build/qemu-03-fault.log
bash scripts/assert-demo-03.sh fault build/qemu-03-fault.log
```

`standalone-modules.sha256` and `initramfs-modules.sha256` are generated in the
same directory/name form and compared with both `diff` and `cmp` before each
initramfs is archived. Hash matching prevents different standalone and packed
module bytes from silently entering the artifact bundle.

## What fast checks do and do not prove

```bash
bash scripts/run-static-tests.sh
bash scripts/check-kernel-api.sh
bash scripts/ci-shellcheck.sh
```

These execute the exact 16-state decision table, optimized/unoptimized mock
controls, corrupted-evidence negative controls, source/workflow paths,
byte-pinned API assumptions, syntax, and ShellCheck. They do **not** prove SMP
scheduling, kernel faults, KASAN, KCSAN, live transitions, or stale-body
execution. Those runtime claims are confined to the full QEMU jobs and their
raw logs. KASAN/KCSAN are cleanup/design constraints here, not configurations
claimed to have run locally.

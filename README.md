# evasive-linux

[![CI](https://github.com/encrypted-execution/evasive-linux/actions/workflows/ci.yml/badge.svg)](https://github.com/encrypted-execution/evasive-linux/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)

A Linux distribution whose **running kernel rearranges its own code in
memory on a continuous schedule**. Every cycle, the layout in `.text`
is different. Pointers an attacker captured a moment ago are turned
into honey-traps: the instant control flow reaches one, the kernel
refuses the call (`-EACCES`) and logs who made it. The stale code never
runs.

Sibling project to
[encrypted-linux](https://github.com/encrypted-execution/encrypted-linux).
Where encrypted-linux is a *build-time* scrambling Linux,
evasive-linux adds the missing axis: **runtime motion**. The same
image. A different `.text` every cycle.

---

## TL;DR — see it work in one command

```bash
git clone https://github.com/encrypted-execution/evasive-linux
cd evasive-linux
make demo-03            # build kernel + 5 patches + attacker, boot in QEMU
```

If you see these lines in the QEMU output, the thesis just ran
end-to-end on your machine:

```
KASLR: ACTIVE (kernel base randomized at boot)
evasive-linux HONEY-TRAP: superseded patch 02 hit at … (caller=attacker_thread+…) -- call BLOCKED, returning -EACCES
attacker: call to … returned -13, stale code output: ''
```

The stale pointer was caught, the attacker was named, and the call was
refused: the superseded code never ran.

The first build is ~10–15 minutes and ~5 GB of intermediate state
(measured ~9 min on an Apple Silicon Mac via Docker Desktop's amd64
emulation). Once the Docker image is cached, subsequent runs are faster.

---

## Part of a family

evasive-linux is the kernel-runtime layer of a family of Encrypted
Execution implementations that apply one idea at different layers:
change the form that code must take, per deployment, so code written
for the canonical form does not run.

- [encrypted-execution/php](https://github.com/encrypted-execution/php#why-php-a-reference-implementation)
  is the reference implementation at the language level. PHP was chosen
  because the Zend engine is a near-textbook lex/yacc interpreter (re2c
  scanner, bison grammar), which makes every layer of the technique easy
  to show: lexical dialects, grammar/syntax changes, entry-point honey
  traps, per-container dialects and transformation of trusted code.
- [encrypted-linux](https://github.com/encrypted-execution/encrypted-linux)
  applies it at the ISA/ABI layer, at build time: seed-derived syscall
  numbers, calling convention and ELF OSABI.
- This repository applies it to kernel code layout, at runtime:
  continuous re-randomisation via livepatch, with honey traps on
  superseded code.

Future work takes it to JavaScript: a Chrome fork in which every
website or JavaScript container runs its own scrambled dialect, aimed
at digital-sovereignty and embassy deployments and at closed-loop
systems such as point-of-sale terminals, banks, airline reservation
systems and ATMs.

---

## What this repository does

| Demo | What it proves | One-liner | ~Time |
|---|---|---|---|
| [01](#demo-01--single-livepatch) | A vanilla, self-compiled Linux kernel can be live-patched once and the patch can be cleanly reverted. | `make demo-01` | ~10 min |
| [02](#demo-02--two-livepatches-at-distinct-addresses) | Two consecutive livepatches place their replacement functions at *different* kernel addresses — the precondition for continuous rerandomization. | `make demo-02` | ~10 min |
| [03 + 03b](#demo-03--03b--continuous-rerandomization--honey-traps) | A kernel built with every randomization knob enabled streams five livepatch generations atomic-replacing each other, each one arming a `kprobe`-based honey-trap at its predecessor's now-superseded address. An attacker module deliberately invokes the first generation's stale pointer; the trap fires, logs the attacker as the caller, and blocks the call (`-EACCES`) so the stale code never executes. | `make demo-03` | ~15 min |

---

## Prerequisites

- **Docker** with buildx (`docker buildx version` should print something).
  Docker Desktop on macOS works; on Linux you want a recent `docker-ce`
  or `podman` with a docker-cli shim.
- **QEMU** for x86_64 (`qemu-system-x86_64`). On Ubuntu/Debian:
  `sudo apt-get install qemu-system-x86`. On macOS: `brew install qemu
  coreutils` (coreutils gives you `gtimeout`).
- **~5 GB of free disk** for the build container's intermediate state.
- **~15 minutes** for the first cold build. Subsequent runs reuse the
  cached Docker image and are faster.

The demos run on Linux/amd64 native (CI) and macOS arm64 (Docker
Desktop's amd64 emulation for the build, QEMU TCG for the boot;
demo 03 verified end-to-end this way). Linux/arm64 hosts need amd64
emulation (binfmt / QEMU user-mode) for the build container; untested.

---

## Demo 01 — single livepatch

Vanilla Linux 6.6.30 + `CONFIG_LIVEPATCH` + the kernel's own
`samples/livepatch/livepatch-sample.ko`. The initramfs's `/init` loads
the patch, shows `/proc/cmdline` change from the real boot cmdline to
`this has been live patched`, disables, observes the revert, and
`rmmod`s.

```bash
make demo-01

# or, explicitly:
bash scripts/build-livepatch-demo.sh
bash scripts/run-qemu.sh
```

Expected output (abridged):

```
[1] Baseline /proc/cmdline:    console=ttyS0 panic=5 loglevel=7 no_hash_pointers
[2] Loading livepatch-sample.ko ...
    -> insmod exit 0
    livepatch sysfs:  livepatch_sample
    transition=0      enabled=1
[3] Patched /proc/cmdline:     this has been live patched
[4] Disabling the livepatch ...
[5] Reverted /proc/cmdline:    console=ttyS0 panic=5 loglevel=7 no_hash_pointers
[6] Unloading patch module ...
    -> rmmod exit 0
```

## Demo 02 — two livepatches at distinct addresses

The foundational property continuous rerandomization requires: each
consecutive livepatch places its replacement function at a *different*
kernel virtual address. Two out-of-tree modules
(`livepatches/lp1.c`, `livepatches/lp2.c`) each replace
`cmdline_proc_show` and print their own function pointer via
`pr_info`. lp2 loads with `.replace = true` (atomic-replace) so it
supersedes lp1 in a single transition.

```bash
make demo-02
```

Expected output (abridged):

```
[2] insmod lp1.ko ...
    /proc/cmdline now:    evasive-linux lp1 — patch #1
    lp1 placement (from dmesg): ffffffffa0000032

[3] insmod lp2.ko (atomic-replace) ...
    /proc/cmdline now:    evasive-linux lp2 — patch #2
    lp2 placement (from dmesg): ffffffffa0006032

[4] Verdict:
    lp1: ffffffffa0000032
    lp2: ffffffffa0006032
    -> DISTINCT addresses.
```

## Demo 03 + 03b — continuous rerandomization + honey-traps

The full thesis. A kernel built with **every randomization knob
enabled**:

- `RANDOMIZE_BASE` — kernel base KASLR
- `RANDOMIZE_MEMORY` — direct-map / vmalloc / vmemmap base randomization
- `VMAP_STACK` — virtually mapped kernel stacks
- `RANDOMIZE_KSTACK_OFFSET` — per-syscall kernel-stack offset
- `STACKPROTECTOR_STRONG` — stack canaries
- `SLAB_FREELIST_RANDOM`, `SHUFFLE_PAGE_ALLOCATOR` — allocator entropy
- `RANDSTRUCT_FULL` — full GCC-plugin struct-layout randomization

On top of it, five livepatch generations (`lp_01.ko` … `lp_05.ko`)
generated from a template (`livepatches/lp_template.c`) atomic-replace
each other in sequence. Each new generation arms a **kprobe-based
honey-trap** at the previous generation's now-superseded function
address. A final `attacker.ko` (kthread-isolated) deliberately invokes
the very first generation's stale pointer — the trap fires, the
call is diverted to return `-EACCES` instead of executing the
superseded body, and the kernel logs the attacker as the caller.

### The trap blocks, not just logs

Earlier versions of the trap only **logged** the hit and then let the
call go through. The superseded body ran anyway. In the demo that showed
up as an oops in the attacker's thread, and CI passed regardless. A
log-only trap is an alarm that goes off after the attacker's code has
already run. It also named the wrong caller: it reported the trapped
function itself rather than whoever made the stale call.

Now the kprobe handler on a superseded entry point does three things:

1. **Reads the real caller.** At function entry, the top of the stack
   is the return address into whoever made the call, so the log line
   names the attacker (`caller=attacker_thread+0x26/0x3f [attacker]`).
2. **Blocks the call.** It points the saved instruction pointer at a
   stub that returns `-EACCES` and tells kprobes not to single-step the
   original instruction. The superseded body never executes, and the
   caller gets an ordinary error code back instead of a crash.
3. **Leaves legitimate traffic alone.** Legitimate callers are already
   routed by ftrace to the current generation and never touch a
   superseded address, so blocking costs them nothing. CI checks this
   explicitly (see below).

Why block: the point of moving code is that a pointer the attacker
learned earlier should be worthless. If the stale body can still run,
it isn't worthless; it has only been flagged. Blocking makes the stale
pointer worthless and still records the attempt.

```bash
make demo-03
```

Expected output (abridged, from a real run; addresses differ every
boot because KASLR is in effect):

```
[ENV] Kernel layout entropy:
      kernel _text this boot: ffffffffb4e00000
      KASLR: ACTIVE (kernel base randomized at boot)

[Gen 01] insmod lp_01.ko (no honey-trap on first generation) ...
         placement: ffffffffc03a0043

[Gen 02] insmod lp_02.ko poison_addr=0xffffffffc03a0043 ...
         placement: ffffffffc03a7043
         trap:      HONEY-TRAP armed at ffffffffc03a0043

[Gen 03] insmod lp_03.ko poison_addr=0xffffffffc03a7043 ...
         placement: ffffffffc03b0043
         trap:      HONEY-TRAP armed at ffffffffc03a7043

[Gen 04] insmod lp_04.ko poison_addr=0xffffffffc03b0043 ...
         placement: ffffffffc03b9043
         trap:      HONEY-TRAP armed at ffffffffc03b0043

[Gen 05] insmod lp_05.ko poison_addr=0xffffffffc03b9043 ...
         placement: ffffffffc03c0043
         trap:      HONEY-TRAP armed at ffffffffc03b9043

Loading attacker.ko addr=0xffffffffc03a0043
attacker: dispatching call to ffffffffc03a0043 ...
evasive-linux HONEY-TRAP: superseded patch 02 hit at ffffffffc03a0047 (caller=attacker_thread+0x26/0x3f [attacker]) -- call BLOCKED, returning -EACCES
attacker: call to ffffffffc03a0043 returned -13, stale code output: ''

layout-attacker: read at ffffffff814322c0 FAILED (-14) -- hardcoded address is wrong

[NEGATIVE] stale-pointer injection: BLOCKED
[NEGATIVE] hardcoded-layout read: DEFEATED
[SUCCESS] legit caller reaches current generation: OK
[SUCCESS] userland workload: OK
```

Those last lines are the thesis running end-to-end: code that the
attacker remembered from a previous generation is no longer where the
kernel routes anyone legitimate. When the attacker reaches for that
stale address, the kernel refuses the call and logs the event with the
attacker identified as the caller. **Every cycle leaves a tripwire, and
the tripwire is also a locked door.**

### How CI proves it (and proves the proof can fail)

`scripts/assert-demo-03.sh` runs on every push and PR, against three
boots of the same kernel and modules:

| Boot | Test | Must show |
|---|---|---|
| protected | **success** | all 5 generations load at distinct addresses, 4 traps armed, a legitimate `/proc/cmdline` reader still reaches the current generation, a userland workload gives correct output, no oops |
| protected | **negative** | KASLR active; the stale-pointer call is trapped, attributed to `attacker_thread`, and returns `-13` with *no* output from the superseded code; a read at `linux_banner`'s System.map address (a hardcoded-layout attack) misses |
| control: `nokaslr evasive_unprotected` | **control** | both injections *succeed*: the stale call runs the old code (`returned 0, stale code output: 'evasive-linux lp_01 …'`) and the hardcoded read returns `Linux version …`; the negative test must *fail* on this log |

The negative test is specifically a test of *blocking*. A trap that
only logged would fail it, because the superseded body would run and
`stale code output` would be non-empty, exactly as in the control boot.
Further boots (up to 3 in total) check that KASLR put the kernel at a
different base; the check fails only if every boot lands on the same
base, so a chance collision does not fail CI but `nokaslr` does.
Run the same checks locally after `make demo-03`:

```bash
TIMEOUT=180 INITRD=build/rootfs-continuous.cpio.gz bash scripts/run-qemu.sh > build/qemu-03.log 2>&1
bash scripts/assert-demo-03.sh success  build/qemu-03.log
bash scripts/assert-demo-03.sh negative build/qemu-03.log
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers nokaslr evasive_unprotected" \
  TIMEOUT=180 INITRD=build/rootfs-continuous.cpio.gz bash scripts/run-qemu.sh > build/qemu-03-control.log 2>&1
bash scripts/assert-demo-03.sh control  build/qemu-03-control.log
```

**Scope of the demo.** Each trap is a single kprobe on the superseded
function's *entry*. It catches and blocks calls to a function's start.
It does **not** catch a jump into the middle of a stale body (a
ROP-style gadget); such a jump runs the old instructions unhindered.
Carpeting whole dead bodies with `INT3` is open question 4 below.

### Threat model

**Attacker:** has a kernel control-flow or arbitrary-read primitive.
Holds information learned earlier: a code pointer captured before the
last rerandomization cycle, or addresses taken from the published image
(System.map / a vmlinux built from this repo).

**What the demo defends against, and how CI proves it:**

| Attack | Defense | Protected result | Unprotected control |
|---|---|---|---|
| Call a function pointer captured before the last cycle | livepatch moved the code; honey-trap on the old entry **blocks** the call | `returned -13`, old code never runs, caller logged | `returned 0`, old code runs |
| Use a kernel address from the published image | KASLR (plus the other randomization knobs) | read faults (`-EFAULT`) | read returns `Linux version …` |

**Not defended (yet):**
- Jumps into the middle of a superseded body (see scope above).
- An attacker who reads the *current* layout. Without
  `lockdown=confidentiality`, `/proc/kallsyms`, `/proc/kcore`, perf and
  ftrace reveal it to root; the demo itself reads `/proc/kallsyms`
  (open question 5).
- Only one function (`cmdline_proc_show`) is rerandomized in the demo,
  not all of `.text` (open questions 2–3).
- The "attacker" is a kernel module, which a real attacker would not
  be able to load. It stands in for a control-flow primitive so that
  the attack is reproducible.

---

## The thesis in one minute

The Linux kernel already has all the plumbing required for in-place,
per-function code replacement: it ships with `CONFIG_LIVEPATCH`,
ftrace-based redirection at every function's `__fentry__` site, an
"atomic replace" mode that supersedes prior patches in a single
transition, and a per-task consistency model that guarantees no
thread is mid-execution in a function being swapped. This
infrastructure was designed to ship CVE fixes without rebooting. It
can also be used as a **moving-target transport** that replaces a
function with itself — same semantics, different machine code,
different memory address — on a loop.

While the layout is moving, the dead bodies of the old functions
remain mapped in `.text`. They are unreached by any legitimate caller
because ftrace now routes around them. They are also **the perfect
honey surface.** Fill them with `INT3` and any pre-randomization
gadget pointer that survived in an attacker's working memory becomes
a trap. The defender gets two compounded effects from one mechanism:
**rerandomization invalidates stale pointers; honey-poisoning catches
and refuses their use.** (In the demo, the trap is one kprobe per
superseded entry point that blocks the call; full-body `INT3` poisoning
is still open.)

---

## What's in the literature

Not this. See [`research/01-continuous-rerandomization-prior-art.md`](research/01-continuous-rerandomization-prior-art.md)
for the full survey. Highlights:

- **Continuous code rerandomization in userspace** is well-explored
  (Shuffler OSDI'16, TASR CCS'15, Readactor S&P'15, CodeArmor
  EuroS&P'17, RuntimeASLR NDSS'16). None of these are for the kernel.
- **Kernel rerandomization** is sparse. Mainline Linux KASLR is
  base-only and fixed at boot. FGKASLR (function-granular, Accardi
  2020) reorders at boot but has been stuck out-of-tree for six
  years. Adelie (ASPLOS'22) is the only published continuous-KASLR
  system for Linux — and it handles modules only, not the kernel
  core, and uses bespoke module remapping rather than livepatch.
- **Livepatch as MTD vehicle**: no published academic work proposes
  using `CONFIG_LIVEPATCH` as the transport for continuous code
  movement without a CVE attached. The maintainer mailing list
  (`live-patching@vger.kernel.org`) has never discussed it.
- **Post-patch dead code as honey surface**: HoneyGadget (Yang et al.
  2019) inserts decoys at build time and detects via Intel LBR
  sampling — not the same construction. The position paper *Booby
  Trapping Software* (Crane, Larsen, Brunthaler, Franz, NSPW 2013) is
  the conceptual framework that legitimizes the idea, predating
  livepatch.

Two angles appear to be **genuinely unexplored in print**:

1. Using upstream livepatch as a non-CVE MTD transport.
2. Turning post-relocation dead function bodies into INT3 / UD2 /
   decoy-gadget tripwires.

Three dossiers under [`research/`](research/) develop these threads:

- [`00-linux-livepatch-internals.md`](research/00-linux-livepatch-internals.md) — how livepatch works, how to enable it on a vanilla kernel, hard parts, open questions.
- [`01-continuous-rerandomization-prior-art.md`](research/01-continuous-rerandomization-prior-art.md) — academic survey.
- [`02-honeytrap-old-code-prior-art.md`](research/02-honeytrap-old-code-prior-art.md) — the deception-defense angle.

---

## Repository layout

```
evasive-linux/
├── README.md                        # this file
├── LICENSE                          # Apache-2.0
├── CONTRIBUTING.md                  # how to add a demo / file a PR
├── SECURITY.md                      # how to report findings
├── Makefile                         # make demo-01 / 02 / 03 / clean / distclean
├── .github/workflows/ci.yml         # builds + boots all three demos in QEMU
├── docker/
│   └── Dockerfile.kbuild            # ubuntu:24.04 + kernel/busybox sources + gcc-13-plugin-dev
├── kernel/
│   ├── livepatch.config             # CONFIG_LIVEPATCH, KPROBES, ftrace, ORC unwinder
│   └── randomize.config             # KASLR + RANDSTRUCT_FULL + every other knob
├── livepatches/
│   ├── Makefile                     # obj-m += lp1 lp2 lp_01..05 attacker
│   ├── lp1.c, lp2.c                 # demo 02 — two named replacements
│   ├── lp_template.c                # demo 03 — @NN@/@MSG@-templated source
│   ├── attacker.c                   # demo 03b — stale-pointer dispatcher; reports what the call returned
│   └── layout_attacker.c            # negative test — reads a hardcoded (System.map) kernel address
├── scripts/
│   ├── build-livepatch-demo.sh      # demo 01 orchestrator
│   ├── build-double-livepatch-demo.sh   # demo 02
│   ├── build-continuous-demo.sh     # demo 03 (kernel + 5 patches + attacker)
│   ├── run-qemu.sh                  # boot helper; env: KERNEL, INITRD, APPEND, TIMEOUT, MEM
│   └── assert-demo-03.sh            # success / negative / control assertions used by CI
└── research/
    ├── 00-linux-livepatch-internals.md
    ├── 01-continuous-rerandomization-prior-art.md
    └── 02-honeytrap-old-code-prior-art.md
```

---

## Relationship to encrypted-linux

| Axis | encrypted-linux | evasive-linux |
|---|---|---|
| When | Build time | Runtime |
| Granularity | Every contract (syscall, ABI, errno, /proc, EI_OSABI, struct) | Function code layout |
| Cardinality | Per-build (one dialect per image) | Per-cycle (many layouts per boot) |
| Defense | Stale tooling can't compile or run | Calls through stale function pointers are trapped and refused (`-EACCES`); published addresses are wrong (KASLR) |
| Telemetry | None (silent rejection) | Yes (every blocked call is logged with its caller) |
| Seed source | `./seed` file (HMAC-SHA256 labels) | Kernel PRNG per cycle, optionally chained to the encrypted-linux master seed |

Both projects share the
[Encrypted Execution](https://www.encrypted-execution.com) thesis:
**diversify every contract that an attacker depends on, at every
layer where you can afford to.** encrypted-linux diversifies in
space. evasive-linux diversifies in time. Stacked, they get you both.

---

## Open questions

The research dossiers close with concrete unknowns. The five that
will shape the next prototype:

1. **Achievable cadence.** What's the floor on `klp_enable_patch →
   klp_complete_transition` round-trip on a quiescent x86_64 system?
   Hypothesis: 1–10 s due to consistency-model convergence.
2. **Coverage.** What fraction of `vmlinux` functions are
   re-randomizable after subtracting tail-called, inlined-everywhere,
   perpetually-sleeping-on-stack, and kprobe/eBPF-attached ones?
3. **Scale.** Livepatch was designed for `N ≈ 10` CVE fixes per
   transition; this project wants `N ≈ thousands`. Does atomic-replace
   scale linearly or quadratically?
4. **Honey-trap mechanics.** Can `text_poke_bp` carpet-bomb a full
   function body with `0xCC`, or only single instructions? What's the
   cost of the alternative (CR0.WP toggle, private mm + CR3 switch)?
5. **Information-leak hardening.** Without `lockdown=confidentiality`,
   `/proc/kallsyms`, `/proc/kcore`, perf, and ftrace expose the new
   layout immediately. What's the minimum hardening posture for the
   defense to retain any value?

See [`research/00-linux-livepatch-internals.md`](research/00-linux-livepatch-internals.md) §
"Closing: open questions for evasive-linux" for the full list.

---

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md). The short version: typo
fixes, new demos, and prior-art additions are all welcome.

## Reporting issues, vulnerabilities, or bypasses

See [`SECURITY.md`](SECURITY.md).

## License & patents

Apache-2.0. See [`LICENSE`](LICENSE).

This project is downstream of the
[Encrypted Execution paper](https://www.encrypted-execution.com)
(Gore 2025) and inherits the public-domain pledge of
USPTO 10,733,303 made by the author.

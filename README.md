# evasive-linux

[![CI](https://github.com/encrypted-execution/evasive-linux/actions/workflows/ci.yml/badge.svg)](https://github.com/encrypted-execution/evasive-linux/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)

A Linux livepatch **research demo** for moving-target defense and
honey-trapping superseded code. The current implementation has a
**continuous scheduler and randomized replacement entry addresses**. Before
each generation, it loads 0–8 random NOBITS spacer modules. It then instantiates
the carrier with a fresh random 0–65536-byte NOP prefix, in 16-byte steps, before
the replacement body. The spacers are unloaded after convergence; auxiliary
resources are drained on every checked failure path.

The steady-state livepatch resident set is the current generation and its
immediate predecessor; a third can be transiently present while a new
replacement loads. A logged `/dev/urandom` seed makes each run reproducible
through `evasive_seed=0x...`. This randomizes module allocation and function
entry placement; it does **not** randomize the function body's instructions.
Mid-body gadget offsets receive no independent randomization guarantee. The
trap still covers only the retained immediate predecessor's **entry call**, not
arbitrary entries into stale bodies or reclaimed historical addresses.

Calls through a trapped stale entry are refused (`-EACCES`) without running
the stale body. Probe handlers maintain an atomic hit count and bounded raw
caller ring; reporting happens later through a safe status attribute.
Sibling project to
[encrypted-linux](https://github.com/encrypted-execution/encrypted-linux),
which applies build-time contract diversification rather than this runtime
livepatch experiment.

---

## TL;DR — see it work in one command

```bash
git clone https://github.com/encrypted-execution/evasive-linux
cd evasive-linux
make demo-03            # build reusable carrier + attacker, then rescramble continuously
                        # (Ctrl-C to stop; no generation limit by default)
```

If you see these lines in the QEMU output, the thesis just ran
end-to-end on your machine:

```
KASLR: ACTIVE (kernel base randomized at boot)
[ATTACKER_TEST] phase=repeated calls=64 rejected=64 succeeded=0 other=0 done=1 … hit_delta=64
attacker: call to … returned -13, stale code output: ''
[TRAP_STATUS] name=lp_05 state=ready … hits=70 … sequence=70 caller=0x… cpu=…
[RETIRE] lp_03 unloaded after lp_05 convergence
```

The stale pointer was trapped, all repeated calls were refused, and the
persistent counter proves actual probe execution. The superseded code never
ran. The separate address analysis reports the seed, duplicate policy, actual
offset statistics, and sample entropy; for the validated local 40-generation
trace these were `min=0x2a6`, `max=0x10026`, empirical sample entropy
`5.271928094887363 bits`, `duplicate_events=0`,
`distinct_entry_addresses=40`, and `period_3_cycle=absent`. The sample entropy
is capped at `log2(40)=5.322` bits and is not the mechanism's nominal design
space (4097 prefix slots = `12.0004` bits, plus spacer count/extents). Seeds
and addresses are logged and state is recoverable by design: this is not a
secrecy claim. The full trace, exact replay, and randomized unbounded log are
archived in [`paper/evidence/randomized-64k-2026-12-28/`](paper/evidence/randomized-64k-2026-12-28/README.md).
Those are sample observations, not hardcoded expectations for future runs.

For the bounded CI-style demonstration (eight generations, then attack and
teardown controls), use:

```bash
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_cycles=8 evasive_interval_ms=25" \
  TIMEOUT=240 SMP=4 INITRD=build/rootfs-continuous.cpio.gz bash scripts/run-qemu.sh
```

`evasive_cycles=0` means **no generation limit** (the default);
`evasive_interval_ms` selects additional delay between converged replacements.
Interactive runs have no QEMU timeout; stop QEMU with Ctrl-C. On this host
QEMU also accepts Ctrl-A then X. The first build is ~10–15 minutes and ~5 GB
of intermediate state (measured ~9 min on an Apple Silicon Mac via Docker
Desktop's amd64 emulation). Once the Docker image is cached, subsequent runs
are faster.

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
- This repository tests that idea on one kernel function through continuous
  replacements, with a trap on the current predecessor and bounded
  reclamation of older module instances.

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
| [02](#demo-02--two-livepatches-at-distinct-addresses) | Two consecutive livepatches place their replacement functions at *different* kernel addresses — one precondition for future continuous rerandomization. | `make demo-02` | ~10 min |
| [03 + 03b](#demo-03--03b--continuous-rerandomization--honey-traps) | A kernel continuously instantiates replacements, arms a non-optimizable `kprobe` on the immediate predecessor, and reclaims older generations after convergence. CI requires eight replacements and six retirements, concurrent legitimate readers, blocked stale calls, unprotected execution, KASLR controls, and registration faults. | `make demo-03` | ~15 min build; unbounded run |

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

A property a future continuous implementation would require: each
consecutive livepatch in this two-step demo places its replacement function
at a *different* kernel virtual address. Two out-of-tree modules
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

The current continuous demonstration. A kernel is built with the listed
randomization controls enabled:

- `RANDOMIZE_BASE` — kernel base KASLR
- `RANDOMIZE_MEMORY` — direct-map / vmalloc / vmemmap base randomization
- `VMAP_STACK` — virtually mapped kernel stacks
- `RANDOMIZE_KSTACK_OFFSET` — per-syscall kernel-stack offset
- `STACKPROTECTOR_STRONG` — stack canaries
- `SLAB_FREELIST_RANDOM`, `SHUFFLE_PAGE_ALLOCATOR` — allocator entropy
- `RANDSTRUCT_FULL` — full GCC-plugin struct-layout randomization

On top of it, one generic carrier (`livepatches/lp_runtime.c`) is built as
`lp_runtime.ko`. On every cycle, a small checked instantiator copies that
artifact to `lp_NN.ko`, rewrites `__this_module.name` in
`.gnu.linkonce.this_module`, and supplies `generation=N`. For livepatch
replacement text, `--text-pad-bytes` inserts NOP bytes before the executable
text section while fixing section headers, symbols, and supported PC-relative
and absolute relocations. Full randstruct remains enabled; no fixed module
structure layout or in-guest compiler is assumed. Spacer images instead use
`--template-name spacer_template` and extend only a verified singleton NOBITS
`.evasive_spacer` section, without NOP insertion or file growth. Each loader
instance has a real distinct module/livepatch identity, not merely a copied
filename.

The 32-bit xorshift schedule is deterministic from a single random seed logged
at boot, which permits exact regression replay with `evasive_seed=0x...`.
Every generation derives its own independent spacer count (0–8), spacer NOBITS
pad (0–65536 bytes), and carrier prefix (same range in 16-byte steps). These
choices perturb overall allocation and entry placement. They do not alter
function-body instructions or independently randomize mid-body gadget offsets.

The default `evasive_cycles=0` has **no generation limit**. After the first
five iterations demonstrate every control, the interactive scheduler keeps
going indefinitely. `evasive_interval_ms` controls additional userspace delay
between iterations (1000 ms by default); convergence is always established by
upstream callbacks, not guessed from that delay. CI uses `evasive_cycles=8`
for bounded end-to-end proof, including teardown, rather than faking a finite
loop as an infinite result.

The active NN and its trapped NN-1 predecessor remain resident after each
cycle. After NN converges, the scheduler tells owner NN-1 to retire its older
probe on NN-2, then uses a bounded retry loop for NN-2's asynchronous module
reference release and verifies that its module directory disappeared. Only
then does it delete NN-2's file. Convergence alone is not treated as proof
that `rmmod` is already safe. After each cycle there is a steady-state
**two-generation resident set**, while a third can briefly be present during
loading/replacement. Every residence observation checks the exact expected
module identities, not just a log line at one generation.

An immediate predecessor address is trapped, but older reclaimed addresses
may later be reused and carry no continuing protection claim. Reclamation is
designed for the controlled test workload, whose legitimate callers converge
and whose attacker joins before teardown; arbitrary new direct calls into
NN-2 during probe retirement/unload are not serialized by this mechanism.
`attacker.ko` deliberately invokes the current trapped predecessor in
bounded workloads;
Spacers are auxiliary modules, not extra livepatch generations. After NN
converges, the entire active batch is unloaded and its files removed. The same
cleanup runs on preparation/loading errors, with an exit trap as a final
fallback. No spacer is retained in the generation-resident-set invariant.

protected calls return `-EACCES`, while identical unprotected calls execute
the old body.

### The trap blocks, not just logs

Earlier versions of the trap only **logged** the hit and then let the
call go through. The superseded body ran anyway. In the demo that showed
up as an oops in the attacker's thread, and CI passed regardless. A
log-only trap is an alarm that goes off after the attacker's code has
already run. It also named the wrong caller: it reported the trapped
function itself rather than whoever made the stale call.

The current generation/probe lifecycle is deliberately ordered:

1. **Prevalidate before commit.** Register the predecessor-entry kprobe
   with `KPROBE_FLAG_DISABLED`: Linux 6.6.30 preserves that flag and never
   arms the registration, avoiding any rejection window on current code.
   Registration errors fail before `klp_enable_patch()`. A real
   invalid-address failure-injection boot proves that
   the predecessor remains live and no successor patch was committed.
2. **Wait for upstream convergence.** The livepatch object's `post_patch`
   callback completes only from the upstream completed-transition path.
   The module waits on that completion with timeout/failure health, and
   only then enables the predecessor probe. Linux's global livepatch lock
   rejects overlapping transitions; the demo also waits for each
   generation's `state=ready` before loading another.
3. **Block through an unoptimized probe.** A non-empty `post_handler`
   prevents optimized kprobes, whose fanout ignores a pre-handler's IP
   rewrite result. `optimized=1` and unexpected post-handler activity are
   hard development-health failures. The unoptimized pre-handler changes
   IP and returns one, so the stale body does not execute.
4. **Report without unsafe handler I/O.** The handler performs no
   `printk` or `%pS` symbolization. It increments a monotonic counter and
   stores a raw return address in a bounded spinlock-protected ring.
   `health`, `hit_count`, and `last_hit` in
   `/sys/module/lp_NN/parameters/` provide deferred CI-visible evidence.
5. **Exercise concurrent legitimate traffic.** Four CPU-affined processes
   repeatedly read `/proc/cmdline` across all transitions on a four-vCPU
   QEMU boot. Any `-EACCES`, invalid output, or zero in-transition
   observations fails the in-guest stress control. Final reads must reach
   the latest generation (lp_08 in the bounded CI run).

Why block: the point of moving code is that a pointer the attacker
learned earlier should be worthless. If the stale body can still run,
it isn't worthless; it has only been flagged. Blocking makes the stale
pointer worthless and still records the attempt.

```bash
make demo-03
```

### Preserved five-generation evidence (historical handler)

The following abridged output is preserved from the actual verified run
used to establish the five distinct placements (GitHub Actions run
50683431365, referenced by the paper). It predates the lifecycle and atomic
telemetry changes above: in particular, current runs use `health`/`last_hit`
status instead of synchronous `HONEY-TRAP: superseded` messages. Addresses
differ across KASLR boots. Treat the placement/control excerpt as historical
evidence, and use the current CI artifact manifest below for reproduction of
this revision.

```
[ENV] Kernel layout entropy:
      kernel _text this boot: ffffffffafa00000
      KASLR: ACTIVE (kernel base randomized at boot)

[Gen 01] insmod lp_01.ko (no honey-trap on first generation) ...
         placement: ffffffffc0141043

[Gen 02] insmod lp_02.ko poison_addr=0xffffffffc0141043 ...
         placement: ffffffffc0148043
         trap:      HONEY-TRAP armed at ffffffffc0141043

[Gen 03] insmod lp_03.ko poison_addr=0xffffffffc0148043 ...
         placement: ffffffffc0151043
         trap:      HONEY-TRAP armed at ffffffffc0148043

[Gen 04] insmod lp_04.ko poison_addr=0xffffffffc0151043 ...
         placement: ffffffffc015a043
         trap:      HONEY-TRAP armed at ffffffffc0151043

[Gen 05] insmod lp_05.ko poison_addr=0xffffffffc015a043 ...
         placement: ffffffffc0161043
         trap:      HONEY-TRAP armed at ffffffffc015a043

Loading attacker.ko addr=0xffffffffc0141043
attacker: dispatching call to ffffffffc0141043 ...
evasive-linux HONEY-TRAP: superseded patch 02 hit at ffffffffc0141047 (caller=attacker_thread+0x58/0xe6 [attacker]) -- call BLOCKED, returning -EACCES
attacker: call to ffffffffc0141043 returned -13, stale code output: ''

layout-attacker: read at ffffffff814322c0 FAILED (-14) -- hardcoded address is wrong

[NEGATIVE] stale-pointer injection: BLOCKED
[NEGATIVE] hardcoded-layout read: DEFEATED
[SUCCESS] legit caller reaches current generation: OK
[SUCCESS] userland workload: OK
```

Those lines demonstrate the original end-to-end result: the replacement
bodies have distinct placements, the stale call is refused in the protected
run, and the same stale body executes in the unprotected control. Current
CI additionally proves the transition lifecycle, repeated-hit counter,
concurrent legitimate readers, and thread-joining unload behavior.

### How CI proves it (and proves the proof can fail)

`scripts/assert-demo-03.sh` runs on every push and PR against protected,
unprotected, and failure-injection boots of the same artifacts:

| Boot | Test | Must show |
|---|---|---|
| protected | **success** | eight placements; seven converged/armed traps; six retirements; distinct lp_07/lp_08 placement; optimized rejected and unoptimized accepted controls; four-vCPU legitimate in-transition reads with zero rejection; current-generation/userland correctness; bounded joinable unloads |
| protected | **negative** | KASLR active; all 70 stale calls return `-EACCES` without stale output; exact per-phase atomic hit deltas and total 70; immediate/delayed/repeated unload; no synchronous probe logging; static-layout read misses |
| control: `nokaslr evasive_unprotected` | **control** | the same stale workloads execute old output and static-layout read returns `Linux version …`; no trap counts; protected negative assertions must fail |
| 40-generation address trace | **offset analysis** | all 40 entry addresses distinct, no period-3 cycle; prefix min/max/span and Shannon entropy emitted; alignment residue and recorded-seed replay checked. At most one duplicate is allowed only when the actual prefixes cover both 0 and 65536; repeats are not hidden or retried away |
| unbounded scheduler | **continuous** | generation 12 reached without self-termination; retirement beyond generation 10 observed; every later resident observation retains exactly two generations; spacers drained after every convergence |
| `evasive_fault` | **failure injection** | actual invalid kprobe registration fails before new-patch commit and preserves lp_01; injected post-convergence arm failure produces terminal non-ready health and no `GENERATION_READY` |

Full QEMU jobs—not host static checks—provide SMP, stale-fault, and lifecycle
runtime evidence. `attacker.ko` starts a parked kthread, takes its task
reference before waking it, publishes a result completion, and holds the
thread in loaded text behind a release completion. Exit waits for the result,
releases and joins with `kthread_stop()`, then drops the reference. Its
completion/`done` parameter and immediate, delayed, and 64-call repeated
load/unload tests use no fixed sleeps. The negative test remains a test of *blocking*, not
just logging: old output must be empty only in the protected run. Additional
KASLR boots use bounded collision retry, and do not confuse boot KASLR with
per-generation PRNG.
Run the same checks locally after `make demo-03`:

```bash
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_cycles=8 evasive_interval_ms=25" \
  TIMEOUT=240 SMP=4 INITRD=build/rootfs-continuous.cpio.gz bash scripts/run-qemu.sh > build/qemu-03.log 2>&1
bash scripts/assert-demo-03.sh success  build/qemu-03.log
bash scripts/assert-demo-03.sh negative build/qemu-03.log
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers nokaslr evasive_unprotected evasive_cycles=8 evasive_interval_ms=25" \
  TIMEOUT=180 INITRD=build/rootfs-continuous.cpio.gz bash scripts/run-qemu.sh > build/qemu-03-control.log 2>&1
bash scripts/assert-demo-03.sh control  build/qemu-03-control.log
APPEND="console=ttyS0 panic=5 loglevel=7 no_hash_pointers evasive_fault" \
  TIMEOUT=180 INITRD=build/rootfs-continuous.cpio.gz bash scripts/run-qemu.sh > build/qemu-03-fault.log 2>&1
bash scripts/assert-demo-03.sh fault build/qemu-03-fault.log
```

### Current artifacts and reproduction manifest

Each CI build emits `artifact-manifest.txt`, `SHA256SUMS`,
`upstream-sources.sha256`, and independent standalone/initramfs module hash
records. The manifest records the exact Git commit, base-image digest,
initramfs, boot/assert commands, effective config, and runtime-evidence
limits. Both hash files must match or the build fails; the artifact bundles
include logs, raw configs, System.map, modules, initramfs, and metadata.
See [`provenance/reproduction-manifest.md`](provenance/reproduction-manifest.md)
for the checked-in input/action/source pins and reproduction procedure.

**Scope of the demo.** Each trap is a single kprobe on the superseded
function's *entry*. It catches and blocks calls to a function's start.
It does **not** catch a jump into the middle of a stale body (a
ROP-style gadget); such a jump runs the old instructions unhindered.
Carpeting whole dead bodies with `INT3` is open question 4 below.
Only `cmdline_proc_show` moves. The no-limit scheduler is implemented and
bounded eight-generation retirement is exercised, but no sanitizer-enabled
runtime boot or extended hours-long soak is claimed. Execution evidence is
limited to the attached runs. The paper's historical timing and coverage
tables are external, unreproduced measurements, not current CI results; see
[`paper/README.md`](paper/README.md#evidence-and-reproduction-status).

### Threat model

**Attacker:** has a kernel control-flow or arbitrary-read primitive.
Holds information learned earlier: a code pointer captured before the
last rerandomization cycle, or addresses taken from the published image
(System.map / a vmlinux built from this repo).

**What the demo defends against, and how CI proves it:**

| Attack | Defense | Protected result | Unprotected control |
|---|---|---|---|
| Call a pointer to the current trapped predecessor | the scheduler replaced the code; its current successor's post-convergence honey-trap **blocks** the call | `returned -13`, old code never runs, atomic count/raw caller ring updated | `returned 0`, old code runs |
| Use a kernel address from the published image | KASLR (plus the other randomization knobs) | read faults (`-EFAULT`) | read returns `Linux version …` |

**Not defended (yet):**
- Jumps into the middle of a superseded body (see scope above).
- An attacker who reads the *current* layout. Without
  `lockdown=confidentiality`, `/proc/kallsyms`, `/proc/kcore`, perf and
  ftrace reveal it to root; the demo itself reads `/proc/kallsyms`
  (open question 5).
- Only one function (`cmdline_proc_show`) is rerandomized in the demo,
  not all of `.text` (open questions 2–3).
- Pointers older than the retained immediate predecessor. Those addresses
  can be reclaimed and reused; protection is evaluated at the retained entry.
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
infrastructure was designed to ship CVE fixes without rebooting. It is
evaluated here as a **moving-target transport** with a continuous userspace
scheduler and a bounded replacement-lifetime policy: same observable
semantics, changing module placement. Entropy policy and coverage beyond
one function remain open research, not hidden inside the word "scramble".

While the layout is moving, the immediate predecessor's body remains mapped
for its trap while older generations are retired after convergence. The old
entry is unreached by any legitimate caller because ftrace routes around it.
It is also **the perfect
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
│   ├── Makefile                     # obj-m += lp1 lp2 lp_runtime attacker
│   ├── lp1.c, lp2.c                 # demo 02 — two named replacements
│   ├── lp_runtime.c                 # reusable lifecycle, offset telemetry and retire controls
│   ├── spacer_template.c            # real NOBITS allocator-perturbation carrier
│   ├── evasive_lifecycle.h          # exact policy shared with host unit test
│   ├── attacker.c                   # bounded joinable stale-call dispatcher
│   └── layout_attacker.c            # negative test — reads a hardcoded address
├── provenance/                      # source/API hashes + reproduction instructions
├── tests/                           # executed state/workflow/source controls
├── scripts/
│   ├── build-livepatch-demo.sh      # demo 01 orchestrator (exact revert)
│   ├── build-double-livepatch-demo.sh # demo 02
│   ├── build-continuous-demo.sh     # reusable carrier + actual runtime initramfs
│   ├── instantiate-lp.c             # checked identity, text-prefix/NOBITS and relocation rewriting
│   ├── analyze-offsets.py           # duplicate/period, residue and entropy evidence
│   ├── demo-0*-init.sh              # actual initramfs scripts, not unexecuted templates
│   ├── run-qemu.sh                  # env: KERNEL, INITRD, APPEND, TIMEOUT, MEM, SMP
│   ├── assert-demo-01.sh / assert-demo-03.sh # positive + negative assertions
│   ├── check-kernel-api.sh          # byte-pinned Linux 6.6.30 semantics
│   ├── run-static-tests.sh / ci-shellcheck.sh # feasible host lanes
│   └── write-artifact-manifest.sh   # raw hashes + per-commit reproduction data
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
| Current implementation scope | Per-build (one dialect per image) | Continuous one-function replacement, with current+predecessor retention |
| Defense | Stale tooling can't compile or run | Entry calls through trapped stale pointers are refused (`-EACCES`); published addresses can be defeated by boot KASLR |
| Telemetry | None (silent rejection) | Atomic hit count + bounded raw caller ring via safe status reads |
| Runtime seed/schedule | `./seed` file (HMAC-SHA256 labels) | Userspace seeded cadence and entry-placement randomization; no PRNG permutation of function-body instructions claimed |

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

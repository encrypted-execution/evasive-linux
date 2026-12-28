# Paper source: Live-Patching as Moving-Target Defense

LaTeX source for the evasive-linux preprint:
*Live-Patching as Moving-Target Defense: Continuous In-Kernel Code
Re-Randomization with Post-Supersession Honey-Trap Tripwires*,
Archishmat Gore, independent researcher (unaffiliated; Encrypted Execution
is the project, not an affiliation), ORCID
[0009-0002-4098-4377](https://orcid.org/0009-0002-4098-4377), CC BY 4.0.
Manuscript version 2.0: the continuous runtime revision.

## Archival status

Published on Zenodo (CC BY 4.0). Cite the concept DOI, which always
resolves to the latest published version:
DOI [10.5281/zenodo.25402888](https://doi.org/10.5281/zenodo.25402888).

Versions:
- **v2.0** (December 28, 2026):
  DOI [10.5281/zenodo.25729506](https://doi.org/10.5281/zenodo.25729506).
  Continuous runtime revision: continuous scheduler, bounded reclamation,
  and randomized entry placement.
- **v1.1** (December 21, 2026, 15 pages):
  DOI [10.5281/zenodo.25502594](https://doi.org/10.5281/zenodo.25502594).
  Blocking honey-trap (`-EACCES`; the superseded body never runs, the
  real caller is logged) and KASLR retry.
- **v1.0** (December 18, 2026, 14 pages):
  DOI [10.5281/zenodo.25402889](https://doi.org/10.5281/zenodo.25402889).
  Log-only kprobe handler (the stale call proceeded, and `regs->ip` was
  reported as the "caller").

Submitted as-is to THCon 2027 (Regular paper); notification
February 12, 2027, conference April 29–30, 2027, Toulouse.
The submitted text was Zenodo **v1.1** (an earlier revision of this README
wrongly said v1.0); the source in this repository has moved on since the
submission (see the revision below).

Note: the author name in this source was corrected post-publication
from "Archis Gore" to "Archishmat Gore" for consistency with the
Zenodo record. The v1.0 PDF on Zenodo is unchanged.

### Manuscript 2.0 — continuous runtime revision (published December 28, 2026)

The December 27 v1.2 corrections established the independent affiliation,
THCon v1.1 record, and merged-commit citations. They described the then-current
finite five-generation implementation and removed "Continuous" from that
draft's title. The later scheduler, randomized-placement, and bounded-reclaim
implementation made continuous operation real; manuscript 2.0 therefore
retains the archival corrections while using the continuous title again. Version 2.0
was published on Zenodo on December 28, 2026 (DOI
[10.5281/zenodo.25729506](https://doi.org/10.5281/zenodo.25729506));
it does not silently revise earlier Zenodo artifacts.

The working source documents random replacement-entry placement as well as
continuous replacement and bounded reclamation. Each iteration loads a seeded
0–8 NOBITS allocator spacers, then instantiates the carrier with a seeded
0–65536-byte NOP prefix in 16-byte increments. The instantiator correctly updates
ELF section metadata, symbols, and supported relocations without an in-guest
compiler. Spacers drain after convergence and on failure paths. A logged
`/dev/urandom` seed permits deterministic replay, not a secrecy claim.

Only the current generation and its trapped immediate predecessor remain
resident in steady state (with a third transient while loading); older probes
retire after convergence and asynchronous release before carrier removal.
Function-body instructions are unchanged. Mid-body offsets have no independent
randomization guarantee, and the trap applies only to entry calls into that
retained predecessor. Lifecycle properties from PR #11 are retained as an
earlier baseline, not mislabeled as proof of whole-kernel randomization.
Manuscript 2.0 is the continuous runtime revision, published as Zenodo
version 2.0 (DOI
[10.5281/zenodo.25729506](https://doi.org/10.5281/zenodo.25729506)).

The preceding continuous-replacement scheduler baseline was merged in
[PR #15](https://github.com/encrypted-execution/evasive-linux/pull/15) at commit
`ac3c44ffd02c2445376c057edda06b82f0ff860b`. All four checks in its
[final PR run](https://github.com/encrypted-execution/evasive-linux/actions/runs/52252596287)
passed: demo 01, demo 02, demo 03 lifecycle/stress/stale-call/failure controls,
and static checks. The subsequent allocator-randomization and ELF-prefix work
is a later revision, not evidence from that older commit. Version 2.0
keeps those revision-specific outcomes separate; it is the archival
publication of this revision (DOI
[10.5281/zenodo.25729506](https://doi.org/10.5281/zenodo.25729506)).

The source previously added the Discussion paragraph "The same idea at other
layers", covering the PHP reference implementation, encrypted-linux, and
future JavaScript work. Manuscript 2.0 preserves the corrected independent
affiliation, THCon record (v1.1, above), and cited implementation commit (PR #11
merged at `f07542348dcd04067742ca55ff6cb41906a6ce1f`; the previously cited
`e49ad43` is not in this repository's history). **Version 2.0 was published on Zenodo on December 28, 2026 (DOI
[10.5281/zenodo.25729506](https://doi.org/10.5281/zenodo.25729506)),
under the existing concept DOI.**

Building note: on recent macOS, TeX Live's universal `biber` can fail
with "extracting arm64 binary with lipo failed". Use the native Homebrew
package (`brew install biber`) and put `/opt/homebrew/bin` before TeX Live's
binary directory in `PATH` rather than relying on a temporary extracted
binary.

## Files

- `main.tex` — the paper source (version 2.0).
- `refs.bib` — BibTeX bibliography, including exact implementation and
  reproduction-provenance references.
- `Makefile` — convenience targets (`make`, `make clean`).
- `.gitignore` — deliberately excludes `main.pdf`, `main.aux`, `main.bbl`,
  `main.bcf`, `main.blg`, `main.log`, `main.out`, `main.run.xml`, and
  `main.toc` from version control.

Local checkouts may contain generated `main.pdf` and auxiliary/log/
bibliography outputs even though those files are not tracked. They are build
products, not archival publications or independent evidence. Regenerate them
with the Makefile when needed, and inspect or hash-check the results without
silently deleting existing local outputs or adding them to a docs commit
contrary to the repository's tracked pattern.

## Compile

Requires a TeX distribution with `biber` (Debian/Ubuntu:
`apt install texlive-full biber`, macOS: `brew install --cask
mactex` and `brew install biber`).

```bash
make           # produces main.pdf
make clean     # remove aux files
```

Equivalent without `make`:

```bash
pdflatex main
biber main
pdflatex main
pdflatex main
```

## Evidence and reproduction status

The current `main.tex` **does contain a 90-cycle timing table and a coverage
estimate**; any earlier zero-microbenchmark description would therefore be
wrong. Both are explicitly labeled **external, unreproduced historical author
measurements** from a v1.0-era 30-generation instrumented variant. This
repository does not contain that variant, its benchmark/coverage scripts, the
raw 90 cycle samples, or the symbol-count data, and CI does not regenerate
either table. They are not current CI truths or outputs of the present
continuous scheduler.

Exact current behavioral excerpts distinguish an earlier five-placement
lifecycle baseline from this randomized-allocation revision. **The complete
40-generation log, its exact replay, and the randomized unbounded log are
archived under [`evidence/randomized-64k-2026-12-28/`](evidence/randomized-64k-2026-12-28/README.md)
with repository-local hashes**, so verification does not depend on expiring CI
artifacts. The bounded trace has 40 healthy generations, 39 traps, 38
reclamations, 40 distinct full entry addresses, zero duplicate events, and no
period-3 cycle. Entry offsets range from `0x2a6` to `0x10026`, with 39 distinct
values and empirical Shannon entropy 5.271928094887363 bits over the 40-entry
sample. This finite-sample statistic has a 5.321928094887363-bit ceiling; it is
not the mechanism's entropy. The nominal design uses 4097 prefix slots
(`log2(4097) = 12.0004` bits), plus `N*log2(4097)` bits for `N` spacer extents
and `log2(9)` bits for the count. With a uniform 0–8 count, prefix plus spacer
choice space is 63.1717 bits in expectation. These are nominal choice-space
calculations, not secrecy or unrecoverable-state claims: the 32-bit schedule
state is recoverable and its seed and addresses are logged.

Prefix sizes span 304 to 65200 bytes. One duplicate event is permitted only when
the recorded prefixes include both 0 and 65536 and period-3 is absent; analysis
does not retry for an aesthetically clean trace and rejects two repeat events.
The analysis preserves the template's nonzero alignment residue rather than
treating absolute offset as a multiple of 16. Worker calls total exactly
`3855 + 3825 + 3714 + 3806 = 15200`, with exactly
`950 + 953 + 947 + 950 = 3800` in-transition observations and zero legitimate
rejections. The protected phases count `1 + 1 + 4 + 64 = 70`, all rejected with
`hits=70 sequence=70`; the unprotected stale-body phase is 64/64 successful
with zero hits, and the static-address banner control succeeds. The separate
unlimited-stream check requires generation 12, retirement through generation
10, and no self-termination, with all later resident observations at two. The
archived randomized run completed generation 64 before external timeout;
partially loaded generation 65 is not counted. The older generation-91 result
is pre-randomization and is not current evidence. The paper also identifies real
pre-commit registration failure, separately injected post-convergence arm
failure, and demo 01's exact baseline/final equality and completed unload.
These are behavioral development-run results, not new microbenchmarks.

The pinned-source workflow and assertions in `scripts/assert-demo-01.sh` and
`scripts/assert-demo-03.sh` define independent reproduction. Successful runs
retain raw logs and `artifact-manifest.txt` / `SHA256SUMS` bundles with source
and standalone/initramfs hashes; see
[`../provenance/reproduction-manifest.md`](../provenance/reproduction-manifest.md)
for source signatures, the base-image digest, action pins, commands, and
limits. Consult individual run/job results: the existence of the workflow or
a quoted local result does not imply every CI job at every revision passed.
Current QEMU evidence includes a bounded scheduler and an externally timed
unbounded run, not KASAN/KCSAN boots, an hours-long soak, mid-body gadget
coverage, timing, or whole-kernel function-coverage validation.

## Notes for future revisions

- Reproducing the external timing/coverage results requires publishing the
  exact measurement commit, benchmark scripts, environment, and raw data.
  A future revision should either add those artifacts or move the historical
  numbers to a clearly separated related-measurement appendix.
- The kprobe-based honey-trap is the practical baseline; INT3-carpet
  and synthetic-gadget-bait variants are future work. If either
  lands in the repo, it belongs in the Design section.
- Publishing any later correction requires a separate new Zenodo version
  under the same concept DOI. Do not silently alter v1.0/v1.1, reuse their
  versioned DOIs, or describe later commits as a publication unless they
  are released as a new Zenodo version.

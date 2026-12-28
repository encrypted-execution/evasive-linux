# Paper source: Live-Patching as Moving-Target Defense

LaTeX source for the evasive-linux preprint:
*Live-Patching as Moving-Target Defense: Continuous In-Kernel Code
Re-Randomization with Post-Supersession Honey-Trap Tripwires*,
Archishmat Gore (Encrypted Execution).

## Archival status (separate from this live draft)

Earlier versions were published on Zenodo (CC BY 4.0). For those archival
versions, cite the concept DOI, which always resolves to the latest published
version:
DOI [10.5281/zenodo.25402888](https://doi.org/10.5281/zenodo.25402888).

Versions:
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
The submitted text is Zenodo v1.0; the source in this repository has
moved on since the submission (see the revision below).

Note: the author name in this source was corrected post-publication
from "Archis Gore" to "Archishmat Gore" for consistency with the
Zenodo record. The v1.0 PDF on Zenodo is unchanged.

### Live draft after archival v1.1 (not a new publication)

The working source now documents a continuous userspace scheduler and
bounded reclamation. One generic livepatch carrier is instantiated each
cycle with a checked ELF module-identity rewrite. Older probes are retired
after convergence, then a bounded retry waits for asynchronous module release
before deleting their carriers. This leaves a steady-state two-generation
resident set (three transiently while loading), with exact expected identities
checked after every generation. The default has no generation limit; bounded runs use eight
generations and perform full control/teardown checks. Lifecycle properties
from PR #11 are retained as an earlier baseline, not relabeled as a finished
scheduler. Current placement remains module-allocation behavior, not a fresh
PRNG-driven permutation or a claim of whole-kernel coverage.

This scheduler revision was merged in
[PR #15](https://github.com/encrypted-execution/evasive-linux/pull/15) at commit
`ac3c44ffd02c2445376c057edda06b82f0ff860b`. All four checks in its
[final PR run](https://github.com/encrypted-execution/evasive-linux/actions/runs/52252596287)
passed: demo 01, demo 02, demo 03 lifecycle/stress/stale-call/failure controls,
and static checks. The draft records those actual results; no new archival
publication is implied.

The source previously added the Discussion paragraph "The same idea at other
layers", covering the PHP reference implementation, encrypted-linux, and
future JavaScript work. **No new Zenodo version, archival DOI, THCon
submission, or other publication is created by this live draft.** Publishing
it would require a separate, explicit versioned release under the existing
concept DOI.

Building note: on recent macOS, TeX Live's universal `biber` can fail
with "extracting arm64 binary with lipo failed". Use the native Homebrew
package (`brew install biber`) and put `/opt/homebrew/bin` before TeX Live's
binary directory in `PATH` rather than relying on a temporary extracted
binary.

## Files

- `main.tex` — the live paper draft.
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
lifecycle baseline from new scheduler runs. The current bounded run has eight
healthy generations, seven traps, six reclamations, and a two-module resident
set. Its protected phase counts `1 + 1 + 4 + 64 = 70`, all rejected with
`hits=70 sequence=70`; the unprotected stale-body phase is 64/64 successful
with zero hits, and the static-address banner control succeeds. A separate
unlimited-stream check requires generation 12, retirement through generation
10, and no self-termination; one local run reached generation 91 with each
resident-set observation still at two. The paper also identifies real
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
  versioned DOIs, or describe commits in this live draft as a publication.

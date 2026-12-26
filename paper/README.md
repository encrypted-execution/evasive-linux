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

The working source now updates the implementation and evaluation to the
lifecycle-aware five-generation demo: initially-disabled predecessor probe
prevalidation before patch commit, upstream `post_patch` convergence before
arming, terminal resident health on post-commit failures, non-optimized
blocking probes, atomic deferred telemetry, four-vCPU legitimate callers,
joinable bounded attacker workloads, real registration-failure controls,
and exact protected/unprotected results from implementation PR #11's local
QEMU runs. It also distinguishes those finite deterministic placements from
a continuous PRNG-driven engine and separates current behavioral evidence
from historical external timing/coverage tables.

The source previously added the Discussion paragraph "The same idea at other
layers", covering the PHP reference implementation, encrypted-linux, and
future JavaScript work. **No new Zenodo version, archival DOI, THCon
submission, or other publication is created by this live draft.** Publishing
it would require a separate, explicit versioned release under the existing
concept DOI.

Building note: on recent macOS, TeX Live's universal `biber` can fail
with "extracting arm64 binary with lipo failed" (Apple's `lipo` no
longer accepts `-extract_family`). Workaround:
`lipo -thin arm64 "$(readlink -f "$(which biber)")" -output ./biber-arm64`
and run `./biber-arm64 main` in place of `biber main`.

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
five-generation lifecycle implementation.

Exact current behavioral excerpts instead come from implementation PR #11's
local QEMU runs: five distinct deterministic placements; valid four-vCPU
legitimate traffic with positive in-transition observations; protected phase
counts `1 + 1 + 4 + 64 = 70` with every call rejected and final
`hits=70 sequence=70`; a 64/64 successful unprotected stale-body control
with zero hits; and the corresponding static-address `linux_banner` failure/
success controls. The paper also identifies the real pre-commit registration
failure, separately injected post-convergence arm failure, and demo 01's
exact baseline/final equality and completed unload as such. These are
behavioral development-run results, not new microbenchmarks.

The pinned-source workflow and assertions in `scripts/assert-demo-01.sh` and
`scripts/assert-demo-03.sh` define independent reproduction. Successful runs
retain raw logs and `artifact-manifest.txt` / `SHA256SUMS` bundles with source
and standalone/initramfs hashes; see
[`../provenance/reproduction-manifest.md`](../provenance/reproduction-manifest.md)
for source signatures, the base-image digest, action pins, commands, and
limits. Consult individual run/job results: the existence of the workflow or
a quoted local result does not imply every CI job at every revision passed.
Current QEMU evidence does not include KASAN/KCSAN runtime boots, continuous
operation, mid-body gadget coverage, timing, or function-coverage validation.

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

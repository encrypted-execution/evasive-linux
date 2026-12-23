# Paper source: Live-Patching as Moving-Target Defense

LaTeX source for the evasive-linux preprint:
*Live-Patching as Moving-Target Defense: Continuous In-Kernel Code
Re-Randomization with Post-Supersession Honey-Trap Tripwires*,
Archishmat Gore (Encrypted Execution).

## Status

Published on Zenodo (CC BY 4.0). Cite the concept DOI, which always
resolves to the latest version:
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
The submitted text is Zenodo v1.1; the source in this repository has
moved on since the submission (see the revision below).

Note: the author name in this source was corrected post-publication
from "Archis Gore" to "Archishmat Gore" for consistency with the
Zenodo record. The v1.0 PDF on Zenodo is unchanged.

### Revision after v1.1 (not yet on Zenodo; will be v1.2)

This source adds one Discussion paragraph, "The same idea at other
layers", placing evasive-linux in the family of Encrypted Execution
implementations: the PHP reference implementation (language level,
cited as `ee_php`), encrypted-linux (ABI/toolchain), and future work on
per-site JavaScript scrambling in a Chrome fork. The compiled PDF stays
at 15 pages. Publishing it requires a new Zenodo version (v1.2) under
the same concept DOI.

Building note: on recent macOS, TeX Live's universal `biber` can fail
with "extracting arm64 binary with lipo failed" (Apple's `lipo` no
longer accepts `-extract_family`). Workaround:
`lipo -thin arm64 "$(readlink -f "$(which biber)")" -output ./biber-arm64`
and run `./biber-arm64 main` in place of `biber main`.

## Files

- `main.tex` — the paper.
- `refs.bib` — BibTeX bibliography.
- `Makefile` — convenience targets (`make`, `make clean`).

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

## Notes for future revisions

- The paper has zero microbenchmarks. A v2 could add
  `klp_enable_patch → klp_complete_transition` latency, per-cycle
  `register_kprobe` / `unregister_kprobe` overhead, and coverage
  analysis of which fraction of vmlinux is re-randomizable.
- The kprobe-based honey-trap is the practical baseline; INT3-carpet
  and synthetic-gadget-bait variants are future work. If either
  lands in the repo, it belongs in the Design section.
- Fixes to the published version go out as a new Zenodo version
  (v1.1) under the same concept DOI, not by silently editing v1.0.

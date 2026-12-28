# Randomized 64 KiB-placement evidence (December 28, 2026)

These files preserve the complete development-run evidence quoted by manuscript
2.0. They remove the paper's dependence on the 14-day GitHub Actions artifact
retention period. The three QEMU logs are archived verbatim; the statistics are
regenerable with the checked-in analyzer.

## Files

- `qemu-03-offsets.log`: the complete 1,572-line, 40-generation protected run,
  including every spacer/prefix draw, health report, retirement, all four worker
  counts, all four protected attack phases, layout control, and teardown.
- `qemu-03-offsets-replay.log`: the complete run using the bounded trace's
  recorded seed. It independently reproduces all 40 intra-module offsets.
  KASLR's absolute addresses are not expected to match across boots.
- `offset-stats.json` and `offset-replay-stats.json`: regenerated machine-readable
  statistics for those two logs.
- `qemu-03-unbounded.log`: a separate randomized, unlimited-scheduler run. It
  completed generation 64 before the external 90-second timeout. Generation 65
  was mid-load and is not counted as complete.
- `SHA256SUMS`: repository-local hashes for every file listed above, including
  this evidence note.

## Provenance and scope

The logs were produced on December 28, 2026 during local development of the
range-expansion change merged to `main` as `28b16df`; subsequent manuscript-only
PRs did not change the runtime. They are development logs, not a clean-release
attestation. The original whole-build manifest was overwritten by a later
compatibility rebuild and is therefore deliberately **not** presented as a
matching manifest for these earlier boots. The complete runtime logs are the
primary quoted evidence; the two statistics files are regenerated from them by
this revision's analyzer.

The bounded run used seed `0xa8a046ca`; its replay used the same seed by design.
The unbounded run independently used `0x60dca58d`. Neither seed was selected or
retried to improve the observed placement distribution. The replay is an offset
determinism check, not an additional placement sample.

These are behavioral development logs, not cryptographic evidence, timing
benchmarks, production-hardening attestations, sanitizer runs, or hours-long
soaks. Seeds and addresses are deliberately logged and the schedule state is
recoverable by design: **this is not a secrecy claim**.

## Verify from this repository

Run from the repository root:

```bash
(
  cd paper/evidence/randomized-64k-2026-12-28
  sha256sum -c SHA256SUMS
)
python3 scripts/analyze-offsets.py \
  paper/evidence/randomized-64k-2026-12-28/qemu-03-offsets.log \
  --generations 40
python3 scripts/analyze-offsets.py \
  paper/evidence/randomized-64k-2026-12-28/qemu-03-offsets-replay.log \
  --expect-offsets paper/evidence/randomized-64k-2026-12-28/qemu-03-offsets.log \
  --generations 40
bash scripts/assert-demo-03.sh success \
  paper/evidence/randomized-64k-2026-12-28/qemu-03-offsets.log 40
bash scripts/assert-demo-03.sh negative \
  paper/evidence/randomized-64k-2026-12-28/qemu-03-offsets.log
bash scripts/assert-demo-03.sh continuous \
  paper/evidence/randomized-64k-2026-12-28/qemu-03-unbounded.log
```

`tests/paper_evidence_test.py`, called by `scripts/run-static-tests.sh`, performs
these consistency checks and additionally verifies the quoted worker sums,
generation counts, reclamation counts, and manuscript statements.

## Quoted observations

The bounded trace has 40 healthy generations, 39 armed traps, 38 predecessor
retirements, 40 distinct absolute entry addresses, no period-3 cycle, and zero
duplicate events. Prefixes range from 304 through 65200 bytes (span 64896), and
entry offsets range from `0x2a6` through `0x10026`. Its 39 distinct offset values
have empirical Shannon entropy `5.271928094887363` bits over 40 observations.
This is a finite-sample statistic capped at `log2(40) = 5.321928...` bits, not
the mechanism's design entropy.

The worker counts are exact rather than rounded: calls
`3855 + 3825 + 3714 + 3806 = 15200` and in-transition observations
`950 + 953 + 947 + 950 = 3800`, with zero rejected legitimate reads. Protected
calls total `1 + 1 + 4 + 64 = 70`, all rejected, with `hits=70 sequence=70`.
Final teardown completes without retained generation modules.

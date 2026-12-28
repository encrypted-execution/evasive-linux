#!/usr/bin/env python3
"""Keep manuscript 2.0's quoted evidence tied to immutable archived logs."""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import sys


def main() -> None:
    work = Path(sys.argv[1])
    root = Path(sys.argv[2])
    evidence = root / "paper/evidence/randomized-64k-2026-12-28"
    bounded = (evidence / "qemu-03-offsets.log").read_text(errors="strict")
    replay = evidence / "qemu-03-offsets-replay.log"
    unbounded = (evidence / "qemu-03-unbounded.log").read_text(errors="strict")

    # Every archived primary input is protected by a repository-local digest.
    for line in (evidence / "SHA256SUMS").read_text().splitlines():
        expected, name = line.split(maxsplit=1)
        data = (evidence / name).read_bytes()
        assert hashlib.sha256(data).hexdigest() == expected, f"evidence hash changed: {name}"

    stats_path = work / "paper-offset-stats.json"
    subprocess.run([sys.executable, root / "scripts/analyze-offsets.py",
                    evidence / "qemu-03-offsets.log", "--generations", "40",
                    "--json", stats_path], check=True, capture_output=True, text=True)
    stats = json.loads(stats_path.read_text())
    archived = json.loads((evidence / "offset-stats.json").read_text())
    for key, value in archived.items():
        assert stats[key] == value, f"archived statistic no longer reproduces: {key}"
    assert stats["seed"] == "0xa8a046ca"
    assert stats["generations"] == 40
    assert stats["distinct_entry_addresses"] == 40
    assert stats["duplicate_events"] == 0
    assert stats["distinct_offset_values"] == 39
    assert stats["prefix_min_bytes"] == 304
    assert stats["prefix_max_bytes"] == 65200
    assert stats["prefix_span_bytes"] == 64896
    assert stats["min_entry_offset"] == "0x2a6"
    assert stats["max_entry_offset"] == "0x10026"
    assert stats["period_3_cycle"] == "absent"
    assert math.isclose(stats["shannon_entropy_bits"], 5.271928094887363)
    assert math.isclose(stats["sample_entropy_cap_bits"], math.log2(40))
    assert math.isclose(stats["design_prefix_entropy_bits"], math.log2(4097))

    replay_stats_path = work / "paper-offset-replay-stats.json"
    subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", replay,
                    "--expect-offsets", evidence / "qemu-03-offsets.log",
                    "--generations", "40", "--json", replay_stats_path],
                   check=True, capture_output=True, text=True)
    assert json.loads(replay_stats_path.read_text())["replay_entry_offsets_match"] is True

    workers = re.findall(r"worker=(\d+) calls=(\d+) transitions=(\d+)", bounded)
    assert len(workers) == 4
    assert sum(int(calls) for _, calls, _ in workers) == 15200
    assert sum(int(transitions) for _, _, transitions in workers) == 3800
    assert "[STRESS] multi-vCPU legitimate in-transition calls: OK calls=15200 " \
           "transition_observations=3800 rejected=0" in bounded
    assert bounded.count("HONEY-TRAP armed") == 39
    assert len(re.findall(r"^\[RETIRE\] lp_\d+ unloaded after lp_\d+ convergence$",
                          bounded, re.MULTILINE)) == 38
    assert "hits=70 unexpected_post_hits=0 sequence=70" in bounded
    assert "[DEMO03] all in-guest assertions: PASS" in bounded

    # The current randomized unbounded run completed generation 64. Generation
    # 65 was mid-load at external timeout and must not be counted as completed.
    completed = [int(gen) for gen in re.findall(
        r"evasive-linux lp_(\d+) — generation \d+", unbounded)]
    assert completed == list(range(1, 65))
    assert "evasive-linux lp_65 — generation 65" not in unbounded
    assert "[RESIDENT] live_generation_modules=2 current=lp_64 trapped_predecessor=lp_63" in unbounded
    assert "[GEN_PADDING] lp_64 text_prefix_bytes=24624" in unbounded
    assert "[SPACERS] generation=65 count=7" in unbounded
    assert "terminating on signal 15" in unbounded
    subprocess.run(["bash", root / "scripts/assert-demo-03.sh", "continuous",
                    evidence / "qemu-03-unbounded.log"],
                   check=True, capture_output=True, text=True)

    manuscript = (root / "paper/main.tex").read_text()
    manuscript_text = re.sub(r"\s+", " ", manuscript)
    assert "generation 91" not in manuscript_text
    assert "completed generation 64" in manuscript_text
    assert "15{,}200" in manuscript_text and "3{,}800" in manuscript_text
    assert "12.0004" in manuscript_text and "5.322" in manuscript_text
    assert "not a secrecy claim" in manuscript_text
    assert "paper/evidence/randomized-64k-2026-12-28" in manuscript_text
    print("archived full trace, exact counts/replay, and manuscript consistency: PASS")


if __name__ == "__main__":
    main()

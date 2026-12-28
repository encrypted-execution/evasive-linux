#!/usr/bin/env python3
"""Native fixtures for placement-statistics and period detection."""
from __future__ import annotations

import json
import math
from pathlib import Path
import re
import subprocess
import sys


def log_for(period_three: bool) -> str:
    lines = ["[ENTROPY] input_seed=0x12345678 source=evasive_seed"]
    for gen in range(1, 33):
        address = 0xC0000000 + (gen % 3 if period_three else gen - 1) * 0x10000 + 0x176
        prefix = (gen * 97 % 4097) * 16
        # Original function entry has residue 6 mod 16; NOP insertion changes
        # position by 16-byte steps while preserving that residue.
        offset = 6 + prefix
        lines.append(f"[GEN_PADDING] lp_{gen:02d} text_prefix_bytes={prefix}")
        lines.append(f"evasive-linux lp_{gen:02d}: new_func at {address:016x}")
        lines.append(f"evasive-linux lp_{gen:02d}: entry_offset=0x{offset:x}")
    return "\n".join(lines) + "\n"


def main() -> None:
    work = Path(sys.argv[1])
    root = Path(sys.argv[2])
    good = work / "offset-good.log"
    stats = work / "offset-good.json"
    good.write_text(log_for(False))
    subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", good,
                    "--json", stats], check=True, capture_output=True, text=True)
    report = json.loads(stats.read_text())
    assert report["generations"] == 32
    assert report["distinct_entry_addresses"] == 32
    assert report["period_3_cycle"] == "absent"
    assert report["shannon_entropy_bits"] == 5.0
    assert report["sample_entropy_cap_bits"] == 5.0
    assert math.isclose(report["design_prefix_entropy_bits"], math.log2(4097))
    assert math.isclose(report["design_spacer_entropy_bits"],
                        math.log2(9) + 4 * math.log2(4097))
    assert math.isclose(report["design_total_per_generation_entropy_bits"],
                        math.log2(9) + 5 * math.log2(4097))
    assert report["seed"] == "0x12345678"
    replay_report = work / "offset-replay.json"
    subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", good,
                    "--expect-offsets", good, "--json", replay_report],
                   check=True, capture_output=True, text=True)
    assert json.loads(replay_report.read_text())["replay_entry_offsets_match"] is True
    uppercase = work / "offset-uppercase-seed.log"
    uppercase.write_text(good.read_text().replace("0x12345678", "0xABCDEF01"))
    subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", uppercase],
                   check=True, capture_output=True, text=True)

    full_repeat = work / "offset-one-repeat-full-range.log"
    full_repeat.write_text(re.sub(r"(lp_02: new_func at ).*",
                                  r"\g<1>00000000c0000176",
                                  good.read_text()))
    with_seed = full_repeat.read_text()
    with_seed = with_seed.replace("[GEN_PADDING] lp_01 text_prefix_bytes=1552",
                                  "[GEN_PADDING] lp_01 text_prefix_bytes=0")
    with_seed = with_seed.replace("lp_01: entry_offset=0x616",
                                  "lp_01: entry_offset=0x6")
    with_seed = with_seed.replace("[GEN_PADDING] lp_32 text_prefix_bytes=49664",
                                  "[GEN_PADDING] lp_32 text_prefix_bytes=65536")
    with_seed = with_seed.replace("lp_32: entry_offset=0xc206",
                                  "lp_32: entry_offset=0x10006")
    full_repeat.write_text(with_seed)
    subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", full_repeat],
                   check=True, capture_output=True, text=True)
    partial_repeat = work / "offset-one-repeat-partial-range.log"
    partial_repeat.write_text(with_seed.replace("lp_32 text_prefix_bytes=65536",
                                                "lp_32 text_prefix_bytes=0"))
    bad_repeat = subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", partial_repeat],
                                capture_output=True, text=True)
    assert bad_repeat.returncode != 0, "repeat outside the full prefix range was accepted"
    repeated_twice = work / "offset-two-repeats-full-range.log"
    repeated_twice.write_text(re.sub(r"(lp_03: new_func at ).*",
                                     r"\g<1>00000000c0000176", with_seed))
    two_repeats = subprocess.run([sys.executable, root / "scripts/analyze-offsets.py",
                                  repeated_twice], capture_output=True, text=True)
    assert two_repeats.returncode != 0, "two repeat events were accepted with full prefix coverage"

    mismatch = work / "offset-seed-mismatch.log"
    mismatch.write_text(good.read_text().replace("0x12345678", "0x87654321"))
    nonmatch = subprocess.run([sys.executable, root / "scripts/analyze-offsets.py",
                               mismatch, "--expect-offsets", good],
                              capture_output=True, text=True)
    assert nonmatch.returncode != 0, "a different replay seed was accepted"

    bad = work / "offset-period-three.log"
    bad.write_text(log_for(True))
    result = subprocess.run([sys.executable, root / "scripts/analyze-offsets.py", bad],
                            capture_output=True, text=True)
    assert result.returncode != 0, "period-3 placement cycle was accepted"
    print("offset analysis and corrupted period-3 fixture: PASS")


if __name__ == "__main__":
    main()

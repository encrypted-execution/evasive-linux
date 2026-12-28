#!/usr/bin/env python3
"""Native fixtures for placement-statistics and period detection."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys


def log_for(period_three: bool) -> str:
    lines = ["[ENTROPY] input_seed=0x12345678 source=evasive_seed"]
    for gen in range(1, 33):
        address = 0xC0000000 + (gen % 3 if period_three else gen - 1) * 0x10000 + 0x176
        # Original function entry has residue 6 mod 16; NOP insertion changes
        # position by 16-byte steps while preserving that residue.
        offset = 6 + (gen * 97 % 257) * 16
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

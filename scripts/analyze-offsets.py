#!/usr/bin/env python3
"""Verify livepatch entry placement evidence; not a timing benchmark."""
from __future__ import annotations

import argparse
from collections import Counter
import json
import math
from pathlib import Path
import re


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Check 32+ generations, duplicate/period policy, and offset statistics"
    )
    parser.add_argument("log", type=Path)
    parser.add_argument("--generations", type=int, default=32,
                        help="number of initial sequential generations required")
    parser.add_argument("--json", dest="json_path", type=Path,
                        help="optional machine-readable statistics output")
    parser.add_argument("--expect-offsets", dest="expected_log", type=Path,
                        help="require the replay's intra-module offset sequence to match this earlier log")
    args = parser.parse_args()
    if args.generations < 32:
        parser.error("--generations must be at least 32")

    text = args.log.read_text(errors="replace")
    offsets = {
        int(gen): int(raw, 16)
        for gen, raw in re.findall(
            r"evasive-linux lp_(\d+): entry_offset=0x([0-9a-f]+)", text)
    }
    addresses = {
        int(gen): int(raw, 16)
        for gen, raw in re.findall(
            r"evasive-linux lp_(\d+): new_func at (?:0x)?([0-9a-f]+)", text)
    }
    prefixes = {
        int(gen): int(raw)
        for gen, raw in re.findall(
            r"\[GEN_PADDING\] lp_(\d+) text_prefix_bytes=(\d+)", text)
    }
    seed_match = re.search(r"\[ENTROPY\] input_seed=(0x[0-9a-fA-F]+)", text)
    required = list(range(1, args.generations + 1))
    missing_offsets = [gen for gen in required if gen not in offsets]
    missing_addresses = [gen for gen in required if gen not in addresses]
    missing_prefixes = [gen for gen in required if gen not in prefixes]
    assert not missing_offsets, f"missing entry offsets: {missing_offsets}"
    assert not missing_addresses, f"missing entry addresses: {missing_addresses}"
    assert not missing_prefixes, f"missing prefix sizes: {missing_prefixes}"

    selected_offsets = [offsets[gen] for gen in required]
    selected_addresses = [addresses[gen] for gen in required]
    selected_prefixes = [prefixes[gen] for gen in required]
    residues = {value % 16 for value in selected_offsets}
    assert len(residues) == 1, \
        "every entry must preserve the template's 16-byte alignment residue"
    residue = residues.pop()
    assert all((value - residue) % 16 == 0 for value in selected_offsets), \
        "entry offsets must move in 16-byte increments"
    assert all(0 <= value <= 65536 and value % 16 == 0
               for value in selected_prefixes), \
        "prefix sizes must be in 0..65536 in 16-byte steps"
    assert len(set(selected_offsets)) > 1, "entry offsets did not vary"
    duplicate_events = len(required) - len(set(selected_addresses))
    assert duplicate_events <= 1, \
        f"more than one repeated entry address: {duplicate_events}"
    if duplicate_events:
        assert min(selected_prefixes) == 0 and max(selected_prefixes) == 65536, \
            "a repeated entry is allowed only with a full 0..65536 prefix range"
    repeated_period3 = [gen for gen in required[3:]
                        if addresses[gen] == addresses[gen - 3]]
    assert not repeated_period3, f"period-3 cycle found at {repeated_period3}"
    assert not re.search(r"\[FAIL\]|HEALTH FAILED|Oops:|BUG:", text), \
        "runtime failure found in address-trace log"

    histogram = Counter(selected_offsets)
    counts = len(selected_offsets)
    entropy = -sum((count / counts) * math.log2(count / counts)
                   for count in histogram.values())
    # Nominal uniform-choice design space, separate from this finite sample and
    # from the recoverable 32-bit xorshift schedule state. Each generation has
    # one prefix draw, a uniform count in 0..8, and one extent draw per spacer.
    design_prefix_entropy = math.log2(4097)
    design_spacer_count_entropy = math.log2(9)
    design_spacer_entropy = design_spacer_count_entropy + 4 * design_prefix_entropy
    replay_match = None
    if args.expected_log:
        expected_text = args.expected_log.read_text(errors="replace")
        expected_offsets = {
            int(gen): int(raw, 16)
            for gen, raw in re.findall(
                r"evasive-linux lp_(\d+): entry_offset=0x([0-9a-f]+)", expected_text)
        }
        expected_seed = re.search(r"\[ENTROPY\] input_seed=(0x[0-9a-fA-F]+)", expected_text)
        assert expected_seed and expected_seed.group(1) == seed_match.group(1), \
            "replay used a different seed"
        expected_sequence = [expected_offsets.get(gen) for gen in required]
        assert selected_offsets == expected_sequence, \
            "replay did not reproduce intra-module entry offsets"
        replay_match = True
    result = {
        "schema": 1,
        "seed": seed_match.group(1) if seed_match else None,
        "generations": counts,
        "min_entry_offset": f"0x{min(selected_offsets):x}",
        "max_entry_offset": f"0x{max(selected_offsets):x}",
        "min_entry_offset_steps": min(selected_offsets) // 16,
        "max_entry_offset_steps": max(selected_offsets) // 16,
        "prefix_min_bytes": min(selected_prefixes),
        "prefix_max_bytes": max(selected_prefixes),
        "prefix_span_bytes": max(selected_prefixes) - min(selected_prefixes),
        "full_prefix_range": min(selected_prefixes) == 0 and max(selected_prefixes) == 65536,
        "duplicate_events": duplicate_events,
        "repeat_allowed": duplicate_events == 0 or (
            min(selected_prefixes) == 0 and max(selected_prefixes) == 65536),
        "shannon_entropy_bits": entropy,
        "sample_entropy_cap_bits": math.log2(counts),
        "design_prefix_slots": 4097,
        "design_prefix_entropy_bits": design_prefix_entropy,
        "design_spacer_count_entropy_bits": design_spacer_count_entropy,
        "design_expected_spacer_extent_entropy_bits": 4 * design_prefix_entropy,
        "design_spacer_entropy_bits": design_spacer_entropy,
        "design_total_per_generation_entropy_bits": (
            design_prefix_entropy + design_spacer_entropy),
        "alignment_residue_mod_16": residue,
        "distinct_offset_values": len(histogram),
        "distinct_entry_addresses": len(set(selected_addresses)),
        "period_3_cycle": "absent",
        "replay_entry_offsets_match": replay_match,
    }
    assert seed_match, "run seed is required for reproduction"
    json_text = json.dumps(result, indent=2, sort_keys=True) + "\n"
    if args.json_path:
        args.json_path.write_text(json_text)
    print("[OFFSET_STATS] " + " ".join(
        f"{key}={result[key]}" for key in (
            "generations", "min_entry_offset", "max_entry_offset",
            "prefix_min_bytes", "prefix_max_bytes", "prefix_span_bytes",
            "duplicate_events", "distinct_offset_values", "shannon_entropy_bits",
            "sample_entropy_cap_bits", "design_prefix_entropy_bits",
            "design_spacer_entropy_bits", "design_total_per_generation_entropy_bits",
            "distinct_entry_addresses", "period_3_cycle", "seed")))
    if replay_match:
        print("[OFFSET_REPLAY] intra-module offset sequence matches: PASS")
    print("[OFFSET_STATS] PASS")


if __name__ == "__main__":
    main()

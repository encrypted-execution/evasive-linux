#!/usr/bin/env bash
# Hash offset evidence only after both generation and independent replay runs.
# This deliberately runs after scripts/write-artifact-manifest.sh so no stale
# pre-build statistics enter the primary build hash set.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

for file in build/offset-stats.json build/offset-replay-stats.json; do
    test -s "${file}" || { echo "missing offset evidence: ${file}" >&2; exit 1; }
done
python3 - <<'PY'
import json
from pathlib import Path
for path in ("build/offset-stats.json", "build/offset-replay-stats.json"):
    data = json.loads(Path(path).read_text())
    assert data["generations"] >= 32
    assert data["duplicate_events"] <= 1
    assert data["repeat_allowed"]
    assert data["duplicate_events"] == 0 or data["full_prefix_range"]
    assert data["period_3_cycle"] == "absent"
    assert data["design_prefix_slots"] == 4097
    assert data["design_prefix_entropy_bits"] > 12
    assert data["sample_entropy_cap_bits"] >= data["shannon_entropy_bits"]
    assert data["seed"]
assert json.loads(Path("build/offset-replay-stats.json").read_text())[
    "replay_entry_offsets_match"] is True
PY
sha256sum build/offset-stats.json build/offset-replay-stats.json \
    > build/offset-evidence.sha256
sha256sum -c build/offset-evidence.sha256

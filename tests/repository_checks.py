#!/usr/bin/env python3
"""Fast source/workflow checks; QEMU remains the runtime validation."""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()


def require(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


workflow = (ROOT / ".github/workflows/ci.yml").read_text()
actions = re.findall(r"uses:\s*([^\s#]+)(?:\s*#\s*(.*))?", workflow)
require(len(actions) >= 8, "expected all workflow action uses")
for action, comment in actions:
    require(re.fullmatch(r"[0-9a-f]{40}", action.split("@", 1)[1]) is not None,
            f"action is not commit pinned: {action}")
    require("Official" in comment and "resolved" in comment,
            f"missing human-reviewed major-ref comment: {action}")

for script in sorted(set(re.findall(r"scripts/[a-z0-9-]+\.sh", workflow))):
    require((ROOT / script).is_file(), f"CI references missing {script}")

source = (ROOT / "livepatches/lp_template.c").read_text()
pre = source.split("static int evasive_trap_pre_handler", 1)[1].split(
    "/*\n * A non-NULL, non-empty post_handler", 1)[0]
require(not re.search(r"\bpr_(?:warn|info|err|notice|debug)\s*\(", pre),
        "probe pre-handler performs synchronous printk")
require("%pS" not in pre and "%ps" not in pre,
        "probe pre-handler performs synchronous symbolization")
require("atomic64_inc(&evasive_hits);" in pre,
        "probe hit is not atomically persistent")
require(".post_handler = evasive_trap_post_handler" in source,
        "probe can enter optimized path")
require("wait_for_kprobe_optimizer" not in source,
        "non-exported optimizer wait used")
positions = [source.index(token) for token in (
    ".flags = KPROBE_FLAG_DISABLED",
    "register_kprobe(&evasive_trap_kp)",
    "klp_enable_patch(&patch)",
    "enable_kprobe(&evasive_trap_kp)",
)]
require(positions == sorted(positions),
        "probe register/disable/livepatch/arm lifecycle order regressed")
require(source.index("complete(&evasive_transition_done)") <
        source.index("enable_kprobe(&evasive_trap_kp)"),
        "arming is not gated by post_patch completion")

attacker = (ROOT / "livepatches/attacker.c").read_text()
require("kthread_stop(attacker_task);" in attacker,
        "attacker exit does not join kthread")
require("get_task_struct(attacker_task);" in attacker and
        "put_task_struct(attacker_task);" in attacker and
        attacker.index("get_task_struct(attacker_task)") <
        attacker.index("wake_up_process(attacker_task)"),
        "attacker does not pin task metadata before start/after stop")
require("wait_for_completion(&attacker_result_done);" in attacker,
        "attacker exit does not wait for result completion")
require("complete_all(&attacker_result_done);" in attacker,
        "attacker result is not broadcast to init/status/exit waiters")

supply = (ROOT / "provenance/upstream-sources.sha256").read_text()
dockerfile = (ROOT / "docker/Dockerfile.kbuild").read_text()
for line in supply.splitlines():
    if not line or line.startswith("#"):
        continue
    digest, _ = line.split()
    require(digest in dockerfile, f"upstream hash not enforced: {digest}")
require(re.search(r"^FROM .*ubuntu:24\.04@sha256:[0-9a-f]{64}$",
                  dockerfile, re.MULTILINE) is not None,
        "Ubuntu amd64 base digest is not pinned")
for fingerprint in ("647F28654894E3BD457199BE38DBBDC86092693E",
                    "C9E9416F76E610DBD09D040F47B70C55ACC9965B"):
    require(fingerprint in dockerfile, f"release fingerprint missing: {fingerprint}")

# The checked-in API hashes really cover all checker inputs.
api_check = (ROOT / "scripts/check-kernel-api.sh").read_text()
api_hashes = (ROOT / "provenance/linux-6.6.30-api.sha256").read_text().splitlines()
require(len(api_hashes) == 6, "incomplete pinned API files")
for line in api_hashes:
    _, filename = line.split()
    require(filename in api_check, f"unhashed API input: {filename}")

readme = (ROOT / "README.md").read_text()
require("five-generation" in readme.lower(), "finite generation scope not documented")
require("no continuous scheduler" in readme.lower(),
        "README still implies an unimplemented continuous scheduler")
print("workflow/source/supply-chain/reproduction checks: PASS")

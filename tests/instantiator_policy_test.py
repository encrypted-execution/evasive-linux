#!/usr/bin/env python3
"""Native-only ELF identity test; QEMU proves real livepatch behavior."""
from __future__ import annotations

import struct
import subprocess
import sys
from pathlib import Path


def fixture() -> bytes:
    image = bytearray(512)
    image[:7] = b"\x7fELF\x02\x01\x01"
    struct.pack_into("<Q", image, 40, 64)       # e_shoff
    struct.pack_into("<H", image, 58, 64)       # e_shentsize
    struct.pack_into("<H", image, 60, 3)        # e_shnum
    struct.pack_into("<H", image, 62, 1)        # e_shstrndx

    names = b"\x00.shstrtab\x00.gnu.linkonce.this_module\x00"
    image[320:320 + len(names)] = names
    struct.pack_into("<IIQQQQIIQQ", image, 64 + 64,
                     1, 3, 0, 0, 320, len(names), 0, 0, 1, 0)
    struct.pack_into("<IIQQQQIIQQ", image, 64 + 128,
                     11, 1, 3, 0, 256, 64, 0, 0, 8, 0)
    image[260:271] = b"lp_runtime\x00"
    return bytes(image)


def main() -> None:
    work = Path(sys.argv[1])
    source = work / "template.ko"
    target = work / "lp_08.ko"
    tool = work / "instantiate-lp"
    source.write_bytes(fixture())
    subprocess.run([tool, source, target, "lp_08"], check=True,
                   capture_output=True, text=True)
    before = source.read_bytes()
    after = target.read_bytes()
    differences = [i for i, (a, b) in enumerate(zip(before, after)) if a != b]
    assert differences == [263, 264, 265, 266, 267, 268, 269], differences
    assert after[260:271] == b"lp_08\x00\x00\x00\x00\x00\x00"
    assert after[:260] == before[:260] and after[271:] == before[271:]
    rejected = work / "rejected.ko"
    bad = subprocess.run([tool, source, rejected, "lp_name_too_long"],
                         capture_output=True, text=True)
    assert bad.returncode != 0 and not rejected.exists()
    print("instantiator identity rewrite, exact-byte and rejection controls: PASS")


if __name__ == "__main__":
    main()

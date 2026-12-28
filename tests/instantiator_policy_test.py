#!/usr/bin/env python3
"""Native-only ELF identity/padding tests; QEMU proves livepatch behavior."""
from __future__ import annotations

import struct
import subprocess
import sys
from pathlib import Path

TARGET = "evasive_lp_runtime_cmdline_show"
TEMPLATE = "lp_runtime"
SPACER_TEMPLATE = "spacer_template"
MODULE_SECTION = ".gnu.linkonce.this_module"
SHDR = struct.Struct("<IIQQQQIIQQ")
SYMTAB = struct.Struct("<IBBHQQ")
SHT_PROGBITS = 1
SHT_SYMTAB = 2
SHT_STRTAB = 3
SHT_RELA = 4
SHT_NOBITS = 8
SHT_REL = 9
SHF_ALLOC = 2
SHF_EXECINSTR = 4
TEXT = 1
RODATA = 2
DATA = 3
BSS = 4
SPACER = 5
MODULE = 6
RELA_TEXT = 7
RELA_DATA = 8
SYMBOLS = 9
STRINGS = 10
SHSTRINGS = 11


def pack_shdr(name: int, kind: int, flags: int = 0, offset: int = 0,
              size: int = 0, link: int = 0, info: int = 0, align: int = 1,
              entsize: int = 0) -> bytes:
    return SHDR.pack(name, kind, flags, 0, offset, size, link, info, align,
                     entsize)


def sym(name: int, section: int, value: int = 0, size: int = 0,
        kind: int = 0, binding: int = 1) -> bytes:
    return SYMTAB.pack(name, (binding << 4) | kind, 0, section, value, size)


def rela(offset: int, symbol: int, kind: int, addend: int) -> bytes:
    return struct.pack("<QQq", offset, (symbol << 32) | kind, addend)


def fixture() -> bytes:
    """The original identity-only fixture guards exact legacy behavior."""
    image = bytearray(512)
    image[:7] = b"\x7fELF\x02\x01\x01"
    struct.pack_into("<Q", image, 40, 64)
    struct.pack_into("<H", image, 58, 64)
    struct.pack_into("<H", image, 60, 3)
    struct.pack_into("<H", image, 62, 1)
    names = b"\x00.shstrtab\x00.gnu.linkonce.this_module\x00"
    image[320:320 + len(names)] = names
    struct.pack_into("<IIQQQQIIQQ", image, 64 + 64,
                     1, 3, 0, 0, 320, len(names), 0, 0, 1, 0)
    struct.pack_into("<IIQQQQIIQQ", image, 64 + 128,
                     11, 1, 3, 0, 256, 64, 0, 0, 8, 0)
    image[260:271] = b"lp_runtime\x00"
    return bytes(image)


def elf_fixture() -> bytes:
    """A nontrivial ET_REL image with .bss, a spacer, and two-way relocs."""
    image = bytearray(0x900)
    image[:7] = b"\x7fELF\x02\x01\x01"
    struct.pack_into("<H", image, 16, 1)       # ET_REL
    struct.pack_into("<H", image, 18, 62)      # EM_X86_64
    struct.pack_into("<I", image, 20, 1)
    struct.pack_into("<H", image, 52, 64)
    struct.pack_into("<Q", image, 40, 0x500)   # section table follows insertion
    struct.pack_into("<H", image, 58, 64)
    struct.pack_into("<H", image, 60, 12)
    struct.pack_into("<H", image, 62, SHSTRINGS)

    section_names = [b"", b".text", b".rodata", b".data", b".bss",
                     b".evasive_spacer", MODULE_SECTION.encode(), b".rela.text",
                     b".rela.data", b".symtab", b".strtab", b".shstrtab"]
    names = bytearray(b"\x00")
    name_offsets = [0]
    for name in section_names[1:]:
        name_offsets.append(len(names))
        names += name + b"\x00"
    image[0x450:0x450 + len(names)] = names

    string_data = bytearray(b"\x00")
    target_name = len(string_data)
    string_data += TARGET.encode() + b"\x00"
    helper_name = len(string_data)
    string_data += b"evasive_helpers\x00"
    rodata_name = len(string_data)
    string_data += b"evasive_rodata\x00"
    data_name = len(string_data)
    string_data += b"evasive_data\x00"
    bss_name = len(string_data)
    string_data += b"evasive_bss\x00"
    external_name = len(string_data)
    string_data += b"external_function\x00"
    image[0x3d0:0x3d0 + len(string_data)] = string_data

    text = bytearray(range(1, 65))
    # Deliberately non-NOP original bytes expose bad prefix copies.
    image[0x100:0x140] = text
    image[0x80:0x90] = b"relocated rodata"
    image[0x180:0x190] = bytes(range(16))
    module = bytearray((i * 19 + 7) & 0xff for i in range(80))
    module[27:38] = b"lp_runtime\x00"  # RANDSTRUCT-safe: not a fixed offset.
    image[0x200:0x250] = module

    # text: internal call, text->rodata PC32, absolute text, text->bss PC32.
    image[0x260:0x2c0] = b"".join((
        rela(1, 3, 4, -4),             # R_X86_64_PLT32, text -> text
        rela(10, 4, 2, -4),            # R_X86_64_PC32, text -> rodata
        rela(16, 3, 1, 0),             # R_X86_64_64, absolute text target
        rela(24, 6, 2, -4),            # NOBITS targets remain valid
    ))
    # data: non-PC and PC references into the moved text.
    image[0x2c0:0x2f0] = b"".join((
        rela(0, 2, 2, -4),
        rela(8, 2, 1, 0),
    ))
    symbols = b"".join((
        b"\x00" * 24,
        sym(0, TEXT, kind=3, binding=0),
        sym(target_name, TEXT, 0, 16, kind=2),
        sym(helper_name, TEXT, 0x20, 16, kind=2),
        sym(rodata_name, RODATA, 0, 16, kind=1),
        sym(data_name, DATA, 0, 16, kind=1),
        sym(bss_name, BSS, 0, 4, kind=1),
        sym(external_name, 0),
    ))
    image[0x300:0x300 + len(symbols)] = symbols

    headers = [
        pack_shdr(0, 0, align=0),
        pack_shdr(name_offsets[TEXT], SHT_PROGBITS, SHF_ALLOC | SHF_EXECINSTR,
                  0x100, 0x40, align=16),
        pack_shdr(name_offsets[RODATA], SHT_PROGBITS, SHF_ALLOC, 0x80, 16,
                  align=8),
        pack_shdr(name_offsets[DATA], SHT_PROGBITS, SHF_ALLOC | 1, 0x180, 16,
                  align=8),
        pack_shdr(name_offsets[BSS], SHT_NOBITS, SHF_ALLOC | 1, 0x1a0, 32,
                  align=8),
        pack_shdr(name_offsets[SPACER], SHT_NOBITS, SHF_ALLOC, 0x1c0, 48,
                  align=16),
        pack_shdr(name_offsets[MODULE], SHT_PROGBITS, SHF_ALLOC | 1, 0x200, 80,
                  align=8),
        pack_shdr(name_offsets[RELA_TEXT], SHT_RELA, offset=0x260, size=96,
                  link=SYMBOLS, info=TEXT, align=8, entsize=24),
        pack_shdr(name_offsets[RELA_DATA], SHT_RELA, offset=0x2c0, size=48,
                  link=SYMBOLS, info=DATA, align=8, entsize=24),
        pack_shdr(name_offsets[SYMBOLS], SHT_SYMTAB, offset=0x300,
                  size=len(symbols), link=STRINGS, info=2, align=8, entsize=24),
        pack_shdr(name_offsets[STRINGS], SHT_STRTAB, offset=0x3d0,
                  size=len(string_data)),
        pack_shdr(name_offsets[SHSTRINGS], SHT_STRTAB, offset=0x450,
                  size=len(names)),
    ]
    for index, header in enumerate(headers):
        image[0x500 + 64 * index:0x500 + 64 * (index + 1)] = header
    return bytes(image)


def spacer_fixture() -> bytes:
    """A valid spacer carrier with no livepatch replacement function."""
    image = bytearray(elf_fixture())
    image[0x200 + 27:0x200 + 27 + 16] = b"spacer_template\x00"
    struct.pack_into("<Q", image, 0x500 + SPACER * 64 + 32, 1)
    spacer_symbol = list(ELF(image).symbols()[6])
    spacer_symbol[3] = SPACER
    spacer_symbol[5] = 1
    SYMTAB.pack_into(image, 0x300 + 6 * 24, *spacer_symbol)
    replacement = b"spacer_template_init"
    replacement += b"_" * (len(TARGET) - len(replacement))
    assert len(replacement) == len(TARGET)
    target_string = image.index(TARGET.encode() + b"\x00")
    image[target_string:target_string + len(TARGET) + 1] = replacement + b"\x00"
    assert TARGET.encode() + b"\x00" not in image
    return bytes(image)


class ELF:
    def __init__(self, data: bytes):
        self.data = data
        self.shoff = struct.unpack_from("<Q", data, 40)[0]
        self.entsize, self.count, self.shstr = struct.unpack_from("<HHH", data, 58)
        self.headers = [SHDR.unpack_from(data, self.shoff + i * self.entsize)
                        for i in range(self.count)]
        strings = self.headers[self.shstr]
        self.names = data[strings[4]:strings[4] + strings[5]]

    def name(self, index: int) -> str:
        start = self.headers[index][0]
        return self.names[start:self.names.index(0, start)].decode()

    def symbols(self, index: int = SYMBOLS) -> list[tuple[int, ...]]:
        header = self.headers[index]
        return [SYMTAB.unpack_from(self.data, header[4] + i * header[9])
                for i in range(header[5] // header[9])]

    def relas(self, index: int) -> list[tuple[int, int, int]]:
        header = self.headers[index]
        return [struct.unpack_from("<QQq", self.data, header[4] + i * header[9])
                for i in range(header[5] // header[9])]

    def identity_count(self, name: str) -> int:
        offset, size = self.headers[MODULE][4:6]
        needle = name.encode() + b"\x00"
        return self.data[offset:offset + size].count(needle)


def early_section_table_fixture() -> bytes:
    """Move all data behind an early section table without changing semantics."""
    original = ELF(elf_fixture())
    image = bytearray(len(original.data))
    image[:64] = original.data[:64]
    cursor = 64 + original.count * 64
    new_offsets: dict[int, int] = {}
    for index in sorted(range(1, original.count),
                        key=lambda i: original.headers[i][4]):
        old = original.headers[index]
        if old[1] == SHT_NOBITS:
            new_offsets[index] = old[4]
            continue
        cursor = (cursor + max(old[8], 1) - 1) & -max(old[8], 1)
        new_offsets[index] = cursor
        image[cursor:cursor + old[5]] = original.data[old[4]:old[4] + old[5]]
        cursor += old[5]
    assert cursor <= len(image)
    for index, old in enumerate(original.headers):
        replacement = list(old)
        if index:
            replacement[4] = new_offsets[index]
        SHDR.pack_into(image, 64 + index * 64, *replacement)
    struct.pack_into("<Q", image, 40, 64)
    return bytes(image)


def assert_padding(before_bytes: bytes, after_bytes: bytes, pad: int) -> None:
    before, after = ELF(before_bytes), ELF(after_bytes)
    insertion = before.headers[TEXT][4]
    assert len(after_bytes) == len(before_bytes) + pad
    assert after.shoff == before.shoff + (pad if before.shoff >= insertion else 0)
    assert after.data[insertion:insertion + pad] == b"\x90" * pad
    old_text_size = before.headers[TEXT][5]
    assert (after.data[insertion + pad:insertion + pad + old_text_size] ==
            before.data[insertion:insertion + old_text_size])
    for index, old in enumerate(before.headers):
        new = list(after.headers[index])
        expected_offset = (old[4] + pad
                           if index != TEXT and old[4] >= insertion else old[4])
        assert new[4] == expected_offset, (pad, index, "offset", new[4])
        expected_size = old[5] + (pad if index in (TEXT, SPACER) else 0)
        assert new[5] == expected_size, (pad, index, "size", new[5])
        # NOBITS sections were validated structurally, not read from the file.
        assert before.headers[BSS][1] == SHT_NOBITS
        assert before.headers[SPACER][1] == SHT_NOBITS
    old_symbols, new_symbols = before.symbols(), after.symbols()
    for index, (old, new) in enumerate(zip(old_symbols, new_symbols, strict=True)):
        assert new[:4] == old[:4]
        new_value = old[4] + (pad if old[3] == TEXT else 0)
        assert new[4:] == (new_value, old[5]), (pad, index)
    assert new_symbols[2][4] == pad  # function placement increased by exactly N
    for section, source in ((RELA_TEXT, TEXT), (RELA_DATA, DATA)):
        for old, new in zip(before.relas(section), after.relas(section), strict=True):
            old_offset, old_info, old_addend = old
            new_offset, new_info, new_addend = new
            assert new_info == old_info
            assert new_offset == old_offset + (pad if source == TEXT else 0)
            # x86-64 uses S + A - P. S and P were already moved, so changing A
            # as well would double-apply the movement and break the target.
            assert new_addend == old_addend
            symbol_index = old_info >> 32
            target_section = old_symbols[symbol_index][3]
            target_delta = pad if target_section == TEXT else 0
            source_delta = pad if source == TEXT else 0
            old_s = old_symbols[symbol_index][4]
            new_s = new_symbols[symbol_index][4]
            if (old_info & 0xffffffff) in (2, 4):
                old_value = old_s + old_addend - old_offset
                new_value = new_s + new_addend - new_offset
                assert new_value - old_value == target_delta - source_delta
            elif (old_info & 0xffffffff) == 1:
                assert new_s + new_addend - old_s - old_addend == target_delta
    assert after.identity_count("lp_08") == 1
    assert after.identity_count(TEMPLATE) == 0


def assert_spacer_padding(before_bytes: bytes, after_bytes: bytes, pad: int) -> None:
    before, after = ELF(before_bytes), ELF(after_bytes)
    expected = bytearray(before_bytes)
    struct.pack_into("<Q", expected, 0x500 + SPACER * 64 + 32,
                     before.headers[SPACER][5] + pad)
    expected[0x200 + 27:0x200 + 27 + 16] = b"sp01\x00" + b"\x00" * 11
    assert after_bytes == bytes(expected)
    assert len(after_bytes) == len(before_bytes)
    assert after.shoff == before.shoff
    assert before.symbols() == after.symbols()
    assert before.relas(RELA_TEXT) == after.relas(RELA_TEXT)
    assert before.relas(RELA_DATA) == after.relas(RELA_DATA)
    assert after.headers[TEXT][5] == before.headers[TEXT][5]
    assert after.headers[SPACER][1] == SHT_NOBITS
    assert after.headers[SPACER][5] == before.headers[SPACER][5] + pad
    assert after.identity_count("sp01") == 1
    assert after.identity_count(SPACER_TEMPLATE) == 0


def reject(tool: Path, source: Path, work: Path, data: bytes,
           label: str, pad: str = "16", template_name: str | None = None,
           new_name: str = "lp_08") -> None:
    source.write_bytes(data)
    output = work / f"rejected-{label}.ko"
    command = [tool, "--text-pad-bytes", pad]
    if template_name is not None:
        command += ["--template-name", template_name]
    command += [source, output, new_name]
    run = subprocess.run(command, capture_output=True, text=True)
    assert run.returncode != 0, (label, run.stdout, run.stderr)
    assert not output.exists(), (label, "partial output was created")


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

    rich = elf_fixture()
    source.write_bytes(rich)
    for pad in range(0, 65537, 16):
        subprocess.run([tool, "--text-pad-bytes", str(pad), source, target, "lp_08"],
                       check=True, capture_output=True, text=True)
        assert_padding(rich, target.read_bytes(), pad)
    # Also accept the flag after positional arguments for scheduler compatibility.
    subprocess.run([tool, source, target, "lp_08", "--text-pad-bytes", "32"],
                   check=True, capture_output=True, text=True)
    assert_padding(rich, target.read_bytes(), 32)
    early = early_section_table_fixture()
    source.write_bytes(early)
    for pad in (16, 65536):
        subprocess.run([tool, "--text-pad-bytes", str(pad), source, target, "lp_08"],
                       check=True, capture_output=True, text=True)
        assert_padding(early, target.read_bytes(), pad)
    print("all 4097 NOP prefix sizes, early/late ELF tables, RELA and NOBITS spacer: PASS")

    spacer = spacer_fixture()
    spacer_source = work / "spacer_template.ko"
    spacer_target = work / "sp01.ko"
    spacer_source.write_bytes(spacer)
    for pad in (0, 16, 160, 65536):
        run = subprocess.run(
            [tool, spacer_source, spacer_target, "sp01", "--template-name",
             SPACER_TEMPLATE, "--text-pad-bytes", str(pad)],
            check=True, capture_output=True, text=True)
        assert_spacer_padding(spacer, spacer_target.read_bytes(), pad)
        if pad:
            assert f"+{pad} bytes in .evasive_spacer" in run.stdout
            assert "NOP bytes" not in run.stdout
    print("target-free spacer identity plus 0/16/160/65536 NOBITS-only growth: PASS")

    for index, value in enumerate(("-16", "+16", "1", "15", "65537", "junk", "",
                                   " 16", "0x10")):
        reject(tool, source, work, rich, f"pad-{index}", value)
    cases: list[tuple[str, bytearray]] = [
        ("empty", bytearray()),
        ("truncated", bytearray(rich[:63])),
        ("bad-section-table", bytearray(rich)),
        ("bad-shstr", bytearray(rich)),
        ("bad-machine", bytearray(rich)),
        ("duplicate-template", bytearray(rich)),
        ("preexisting-new-name", bytearray(rich)),
        ("non-text-function", bytearray(rich)),
        ("missing-function", bytearray(rich)),
        ("duplicate-function", bytearray(rich)),
        ("bad-relocation-link", bytearray(rich)),
        ("bad-relocation-target", bytearray(rich)),
        ("bad-relocation-offset", bytearray(rich)),
        ("bad-relocation-symbol", bytearray(rich)),
        ("unsupported-relocation", bytearray(rich)),
        ("rel-relocations", bytearray(rich)),
        ("cross-section-insertion", bytearray(rich)),
        ("nobits-offset-overflow", bytearray(rich)),
        ("overflow-symtab-link", bytearray(rich)),
    ]
    struct.pack_into("<I", cases[-1][1], 0x500 + SYMBOLS * 64 + 40,
                     STRINGS + 65536)
    cases[2][1][40:48] = struct.pack("<Q", len(rich) + 1)
    shstr_name = rich.rindex(b".shstrtab\x00")
    cases[3][1][shstr_name + len(".shstrtab")] = 1
    struct.pack_into("<H", cases[4][1], 18, 183)
    cases[5][1][0x200 + 50:0x200 + 61] = b"lp_runtime\x00"
    cases[6][1][0x200 + 50:0x200 + 56] = b"lp_08\x00"
    struct.pack_into("<Q", cases[7][1], 0x500 + TEXT * 64 + 8, 0)
    cases[8][1][0x3d0 + 1] = ord("X")
    helper_string = rich.index(b"evasive_helpers\x00")
    cases[9][1][helper_string:helper_string + len(TARGET) + 1] = TARGET.encode() + b"\x00"
    struct.pack_into("<I", cases[10][1], 0x500 + RELA_TEXT * 64 + 40, 99)
    struct.pack_into("<I", cases[11][1], 0x500 + RELA_TEXT * 64 + 44, 99)
    struct.pack_into("<Q", cases[12][1], 0x260, 0x1000)
    struct.pack_into("<Q", cases[13][1], 0x260 + 8, (999 << 32) | 4)
    struct.pack_into("<Q", cases[14][1], 0x260 + 8, (3 << 32) | 999)
    struct.pack_into("<I", cases[15][1], 0x500 + RELA_TEXT * 64 + 4, SHT_REL)
    struct.pack_into("<Q", cases[16][1], 0x500 + RODATA * 64 + 24, 0xf0)
    struct.pack_into("<Q", cases[16][1], 0x500 + RODATA * 64 + 32, 0x40)
    struct.pack_into("<Q", cases[17][1], 0x500 + SPACER * 64 + 24,
                     0xffffffffffffffff)
    for label, data in cases:
        reject(tool, source, work, data, label)
    print("invalid pads, corrupt ELF ranges/links/symbols/relocations and no-partial-output: PASS")

    missing_spacer = bytearray(spacer)
    spacer_string = spacer.index(b".evasive_spacer\x00")
    missing_spacer[spacer_string] = ord("x")
    progbits_spacer = bytearray(spacer)
    struct.pack_into("<I", progbits_spacer, 0x500 + SPACER * 64 + 4,
                     SHT_PROGBITS)
    duplicate_spacer = bytearray(spacer)
    struct.pack_into("<I", duplicate_spacer, 0x500 + BSS * 64,
                     ELF(spacer).headers[SPACER][0])
    duplicate_spacer_name = bytearray(spacer)
    duplicate_spacer_name[0x200 + 50:0x200 + 66] = b"spacer_template\x00"
    preexisting_spacer_name = bytearray(spacer)
    preexisting_spacer_name[0x200 + 50:0x200 + 55] = b"sp01\x00"
    for label, data, template, new_name in (
        ("spacer-missing-section", missing_spacer, SPACER_TEMPLATE, "sp01"),
        ("spacer-progbits-section", progbits_spacer, SPACER_TEMPLATE, "sp01"),
        ("spacer-duplicate-section", duplicate_spacer, SPACER_TEMPLATE, "sp01"),
        ("spacer-duplicate-template", duplicate_spacer_name, SPACER_TEMPLATE, "sp01"),
        ("spacer-preexisting-new-name", preexisting_spacer_name, SPACER_TEMPLATE, "sp01"),
        ("spacer-template-mismatch", spacer, TEMPLATE, "sp01"),
        ("unknown-template", spacer, "untrusted_template", "sp01"),
        ("spacer-overlong-new-name", spacer, SPACER_TEMPLATE,
         "spacer_name_too_long"),
    ):
        reject(tool, spacer_source, work, data, label, pad="160",
               template_name=template, new_name=new_name)
    print("strict per-template target/spacer/name rejection and no-partial-output: PASS")


if __name__ == "__main__":
    main()

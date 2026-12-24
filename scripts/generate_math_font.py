#!/usr/bin/env python3
"""Generate the glyph pack of packages/nativebit/math from STIX Two Math.

The font is pinned by URL and SHA-256. It is read as data and never kept in the repository.
Generating needs the network, or `--source DIR` with the pinned files, and fontTools.

`--check` needs neither. It fails when the pack in the repository is not the one this script
last made: when a byte of it changed, or when the font or the repertoire below did and the pack
was not made again.

The pack is a subset with a name of its own, "NativeBit Math", because "STIX Fonts" is a trademark
and the licence reserves the name "TM Math".
"""

from __future__ import annotations

import argparse
import hashlib
import re
import sys
import tempfile
import unicodedata
import urllib.request
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent.parent / "packages/nativebit/math"
VERSION = "v2.13b171"
UPSTREAM = f"https://raw.githubusercontent.com/stipub/stixfonts/{VERSION}"
FONT = "STIXTwoMath-Regular.otf"
LICENSE = "OFL.txt"
SOURCES = {
    FONT: (
        f"{UPSTREAM}/fonts/static_otf/{FONT}",
        "3a5f3f26f40d5698b3c62dd085d48d6663696a3f80825aab8b553d5097518e8c",
    ),
    LICENSE: (
        f"{UPSTREAM}/{LICENSE}",
        "0c8825913b60d858aacdb33c4ca6660a7d64b0d6464702efbb19313f5765861a",
    ),
}

# The MATH constants in the order that font.mbt reads them.
CONSTANTS = (
    "AxisHeight",
    "FractionRuleThickness",
    "FractionNumeratorShiftUp",
    "FractionNumeratorDisplayStyleShiftUp",
    "FractionDenominatorShiftDown",
    "FractionDenominatorDisplayStyleShiftDown",
    "FractionNumeratorGapMin",
    "FractionNumDisplayStyleGapMin",
    "FractionDenominatorGapMin",
    "FractionDenomDisplayStyleGapMin",
    "SuperscriptShiftUp",
    "SuperscriptShiftUpCramped",
    "SuperscriptBottomMin",
    "SuperscriptBaselineDropMax",
    "SubscriptShiftDown",
    "SubscriptTopMax",
    "SubscriptBaselineDropMin",
    "SubSuperscriptGapMin",
    "SpaceAfterScript",
    "UpperLimitGapMin",
    "UpperLimitBaselineRiseMin",
    "LowerLimitGapMin",
    "LowerLimitBaselineDropMin",
    "RadicalVerticalGap",
    "RadicalDisplayStyleVerticalGap",
    "RadicalRuleThickness",
    "RadicalKernBeforeDegree",
    "RadicalKernAfterDegree",
    "AccentBaseHeight",
    "OverbarVerticalGap",
    "OverbarRuleThickness",
    "UnderbarVerticalGap",
    "UnderbarRuleThickness",
    "DisplayOperatorMinHeight",
)

# Code points, and code point ranges with both ends.
REPERTOIRE: tuple[int | tuple[int, int] | str, ...] = (
    # Upright text.
    (0x20, 0x7E), 0xA0, 0xAC, 0xB0, 0xB1, 0xB7, 0xD7, 0xF7,
    # Italic letters, small italic Greek, and the dotless i and j.
    (0x1D434, 0x1D467), 0x210E, (0x1D6FC, 0x1D71B), 0x131, 0x1D6A4, 0x1D6A5,
    # Bold letters, Greek and digits.
    (0x1D400, 0x1D433), (0x1D6A8, 0x1D6E1), (0x1D7CE, 0x1D7D7),
    # Blackboard, script and Fraktur.
    (0x1D538, 0x1D550), 0x2102, 0x210D, 0x2115, 0x2119, 0x211A, 0x211D, 0x2124, 0x1D7D9,
    (0x1D49C, 0x1D4B5), 0x212C, 0x2130, 0x2131, 0x210B, 0x2110, 0x2112, 0x2133, 0x211B, 0x2113,
    (0x1D504, 0x1D537), 0x212D, 0x210C, 0x2111, 0x211C, 0x2128,
    # Greek capitals, which TeX sets upright.
    "ΓΔΘΛΞΠΣΥΦΨΩ",
    "∀∂∃∄∅∇∈∉∋∏∐∑−∓∖∗∘∙√∝∞∠∡∢∣∤∥∦∧∨∩∪∫∬∭∮∴∵∼≀≃≅≈≍≐≔≕≜≠≡≤≥≦≧≪≫≺≻≼≽",
    "⊂⊃⊄⊅⊆⊇⊈⊉⊊⊋⊎⊏⊐⊑⊒⊓⊔⊕⊖⊗⊘⊙⊢⊣⊤⊥⊨⊩⊬⊭⊲⊳⊴⊵⋀⋁⋂⋃⋄⋅⋆⋈⋮⋯⋰⋱",
    "←↑→↓↔↕↖↗↘↙↚↛↦↩↪↼⇀⇁⇌⇐⇑⇒⇓⇔⇕⇍⇏⟵⟶⟷⟸⟹⟺⟼⌈⌉⌊⌋⟨⟩⟦⟧‖…′″‴ℏ℘ℵℶ△▽□■◊♠♣♥♦♡♢♮♯♭†‡§¶",
    "⨀⨁⨂⨄⨆⩽⩾≲≳≶≷⪅⪆⪯⪰∁ð⊺⟂⏞⏟✓",
    # Accents, and the slash of a negated relation.
    (0x300, 0x304), (0x306, 0x308), 0x30A, 0x30C, 0x20D6, 0x20D7, 0x338,
)

# As `PIECE_BITS` in font.mbt.
PIECE = 1 << 13

OPERATIONS = {"moveTo": 0, "lineTo": 1, "qCurveTo": 2, "curveTo": 3, "closePath": 4, "endPath": 4}


def code_points() -> list[int]:
    out: set[int] = set()
    for item in REPERTOIRE:
        if isinstance(item, str):
            out.update(map(ord, item))
        elif isinstance(item, tuple):
            # Unicode leaves holes in these ranges where a letter was there before.
            out.update(
                cp for cp in range(item[0], item[1] + 1) if unicodedata.category(chr(cp)) != "Cn"
            )
        else:
            out.add(item)
    return sorted(out)


def inputs() -> str:
    """What the pack depends on, as one digest."""
    text = repr((SOURCES, CONSTANTS, code_points(), OPERATIONS))
    return hashlib.sha256(text.encode()).hexdigest()


def load(name: str, source: Path | None) -> bytes:
    url, digest = SOURCES[name]
    if source is None:
        with urllib.request.urlopen(url, timeout=60) as response:
            data = response.read()
    else:
        data = (source / name).read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"{name}: expected SHA-256 {digest}")
    return data


class Packer:
    """Little endian numbers. `var` is a zigzag number of 7 bits a byte, the lowest first."""

    def __init__(self) -> None:
        self.data = bytearray()

    def u16(self, value: int) -> None:
        self.data += (value & 0xFFFF).to_bytes(2, "little")

    def u24(self, value: int) -> None:
        self.data += value.to_bytes(3, "little")

    def var(self, value: int) -> None:
        value = value << 1 if value >= 0 else (-value << 1) - 1
        while value > 127:
            self.data.append(value & 127 | 128)
            value >>= 7
        self.data.append(value)


def pack(path: Path) -> bytes:
    from fontTools.pens.boundsPen import BoundsPen
    from fontTools.pens.recordingPen import DecomposingRecordingPen
    from fontTools.ttLib import TTFont

    font = TTFont(path)
    names = font.getBestCmap()
    glyphs = font.getGlyphSet()
    if font["head"].unitsPerEm != 1000:
        raise SystemExit("font.mbt expects 1000 units per em")
    table = font["MATH"].table
    encoded = code_points()
    if missing := [f"U+{cp:04X}" for cp in encoded if cp not in names]:
        raise SystemExit(f"not in the font: {' '.join(missing)}")

    order = [names[cp] for cp in encoded]
    numbers: dict[str, int] = {}
    for i, name in enumerate(order):
        numbers.setdefault(name, i)
    # Larger sizes and parts, which have no code point of their own in the pack.
    grown = {}
    for axis in ("Vert", "Horiz"):
        covered = getattr(table.MathVariants, f"{axis}GlyphCoverage").glyphs
        made = getattr(table.MathVariants, f"{axis}GlyphConstruction")
        grown[axis] = dict(zip(covered, made))
    extra = set()
    for constructions in grown.values():
        for name, made in constructions.items():
            if name in numbers:
                extra.update(v.VariantGlyph for v in made.MathGlyphVariantRecord)
                if made.GlyphAssembly:
                    extra.update(p.glyph for p in made.GlyphAssembly.PartRecords)
    for name in sorted(extra - set(numbers)):
        numbers[name] = len(order)
        order.append(name)

    info = table.MathGlyphInfo
    italics = {
        name: value.Value
        for name, value in zip(
            info.MathItalicsCorrectionInfo.Coverage.glyphs,
            info.MathItalicsCorrectionInfo.ItalicsCorrection,
        )
    }
    accents = {
        name: value.Value
        for name, value in zip(
            info.MathTopAccentAttachment.TopAccentCoverage.glyphs,
            info.MathTopAccentAttachment.TopAccentAttachment,
        )
    }

    records = []
    for name in order:
        out = Packer()
        outline = DecomposingRecordingPen(glyphs)
        glyphs[name].draw(outline)
        bounds = BoundsPen(glyphs)
        glyphs[name].draw(bounds)
        _, low, _, high = (round(v) for v in bounds.bounds or (0, 0, 0, 0))
        width = round(glyphs[name].width)
        for value in (width, high, low, italics.get(name, 0), accents.get(name, round(width / 2))):
            out.var(value)
        for axis in ("Vert", "Horiz"):
            # A part of another glyph does not grow itself.
            made = grown[axis].get(name) if numbers[name] < len(encoded) else None
            sizes = made.MathGlyphVariantRecord if made else []
            out.var(len(sizes))
            for size in sizes:
                out.var(numbers[size.VariantGlyph])
                out.var(size.AdvanceMeasurement)
            parts = made.GlyphAssembly.PartRecords if made and made.GlyphAssembly else []
            out.var(len(parts))
            for part in parts:
                out.var(numbers[part.glyph])
                out.var(part.FullAdvance)
                out.var(part.PartFlags & 1)
        out.var(len(outline.value))
        x = y = 0
        for operation, points in outline.value:
            out.var(OPERATIONS[operation])
            if operation == "qCurveTo" and len(points) != 2:
                raise SystemExit(f"{name}: a curve without its points on the outline")
            for px, py in points:
                px, py = round(px), round(py)
                out.var(px - x)
                out.var(py - y)
                x, y = px, py
        records.append(bytes(out.data))

    out = Packer()
    out.u16(len(encoded))
    out.u16(len(order))
    for name in CONSTANTS:
        value = getattr(table.MathConstants, name)
        out.u16(getattr(value, "Value", value))
    out.u16(table.MathVariants.MinConnectorOverlap)
    for cp in encoded:
        out.u24(cp)
    at = 0
    for record in records:
        out.u24(at)
        at += len(record)
    return bytes(out.data) + b"".join(records)


def generated(data: bytes) -> bytes:
    code = [
        "// Generated by scripts/generate_math_font.py. Do not edit.",
        "// NativeBit Math, a subset of the outlines and the MATH table of STIX Two Math",
        f"// {VERSION}. See LICENSE-OFL.",
        f"// Inputs {inputs()}",
        f"// Pack {hashlib.sha256(data).hexdigest()}",
        "",
        "///|",
        f"/// Pieces of {PIECE} bytes, because a line of source can only be so long.",
        "let pack : FixedArray[Bytes] = [",
        *(
            '  b"' + "".join(f"\\x{byte:02x}" for byte in data[at : at + PIECE]) + '",'
            for at in range(0, len(data), PIECE)
        ),
        "]",
        "",
    ]
    return "\n".join(code).encode()


def check() -> list[str]:
    wrong = []
    text = (PACKAGE / "pack.mbt").read_text(encoding="utf-8")
    pieces = re.findall(r'^  b"((?:\\x[0-9a-f]{2})+)",$', text, re.MULTILINE)
    # The whole file is compared, so nothing else can hide in it.
    if text.encode() != generated(bytes.fromhex("".join(pieces).replace("\\x", ""))):
        wrong.append("pack.mbt")
    # A checkout on Windows may have other line ends.
    license_text = (PACKAGE / "LICENSE-OFL").read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(license_text).hexdigest() != SOURCES[LICENSE][1]:
        wrong.append("LICENSE-OFL")
    return wrong


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="read the pinned files from this directory")
    parser.add_argument("--check", action="store_true", help="check the pack offline, write nothing")
    args = parser.parse_args()
    if args.check:
        if stale := check():
            print(f"stale: {', '.join(stale)}. Run scripts/generate_math_font.py", file=sys.stderr)
            return 1
        return 0
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch) / FONT
        path.write_bytes(load(FONT, args.source))
        data = pack(path)
    PACKAGE.mkdir(parents=True, exist_ok=True)
    (PACKAGE / "pack.mbt").write_bytes(generated(data))
    (PACKAGE / "LICENSE-OFL").write_bytes(load(LICENSE, args.source))
    print(f"{len(data)} bytes, {int.from_bytes(data[2:4], 'little')} glyphs")
    return 0


if __name__ == "__main__":
    sys.exit(main())

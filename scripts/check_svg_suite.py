#!/usr/bin/env python3
"""Compare the SVG renderer with the reference pictures of the resvg test suite.

    python3 -B scripts/check_svg_suite.py          the files in tests/svg_suite/files
    python3 -B scripts/check_svg_suite.py --all    the whole suite, fetched into _build once

A file passes when at most 0.2% of its pixels are off by more than 35 of 255 in a channel, which
is what two ways to count coverage can give at an edge, and its mean error is at most 1. Files
that may differ are in tests/svg_suite/known.tsv with the reason. One that is not there fails the
check. Needs only the standard library, git for --all, and the native toolchain.
"""

from __future__ import annotations

import argparse
import base64
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
from urllib.parse import unquote_to_bytes

ROOT = Path(__file__).resolve().parent.parent
HOME = ROOT / "tests" / "svg_suite"
REPOSITORY = "https://github.com/linebender/resvg"
COMMIT = "d08bae066591076d8a77abf5b834ad19b91ea9c2"
SUITE = "crates/resvg/tests/tests"
# Not supported as a whole, so a file of these says nothing about a mistake.
LEFT_OUT = {
    "filters/" + name
    for name in (
        "feConvolveMatrix feDiffuseLighting feDisplacementMap feDistantLight feImage"
        " fePointLight feSpecularLighting feSpotLight feTile feTurbulence filter-functions"
        " enable-background"
    ).split()
}
EDGE = 35
EDGE_PART = 0.002
MEAN = 1.0


def read_png(data: bytes) -> tuple[int, int, bytearray]:
    """The picture as straight RGBA with 8 bits."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    at, packed, palette, clear = 8, b"", b"", b""
    while at < len(data):
        size, kind = struct.unpack(">I4s", data[at : at + 8])
        body = data[at + 8 : at + 8 + size]
        at += size + 12
        if kind == b"IHDR":
            width, height, depth, color, _, _, lace = struct.unpack(">IIBBBBB", body)
        elif kind == b"PLTE":
            palette = body
        elif kind == b"tRNS":
            clear = body
        elif kind == b"IDAT":
            packed += body
    if lace:
        raise ValueError("interlaced")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color]
    stride = (width * channels * depth + 7) // 8
    step = max(1, channels * depth // 8)
    raw = zlib.decompress(packed)
    above = bytearray(stride)
    out = bytearray()
    for y in range(height):
        start = y * (stride + 1)
        mode = raw[start]
        row = bytearray(raw[start + 1 : start + 1 + stride])
        for i in range(stride) if mode else ():
            a = row[i - step] if i >= step else 0
            b = above[i]
            if mode == 1:
                guess = a
            elif mode == 2:
                guess = b
            elif mode == 3:
                guess = (a + b) // 2
            else:
                c = above[i - step] if i >= step else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                guess = a if pa <= pb and pa <= pc else b if pb <= pc else c
            row[i] = (row[i] + guess) & 255
        above = row
        if depth == 16:
            values = row[::2]
        elif depth == 8:
            values = row
        else:
            top = (1 << depth) - 1
            scale = 1 if color == 3 else 255 // top
            values = [
                (row[i * depth // 8] >> (8 - depth - i * depth % 8) & top) * scale
                for i in range(width * channels)
            ]
        for x in range(width):
            v = values[x * channels : (x + 1) * channels]
            if color == 3:
                n = v[0]
                out += palette[n * 3 : n * 3 + 3]
                out.append(clear[n] if n < len(clear) else 255)
            elif channels < 3:
                out += bytes((v[0], v[0], v[0], v[1] if channels == 2 else 255))
            else:
                out += bytes(v) if channels == 4 else bytes(v) + b"\xff"
    return width, height, out


def premultiplied_bgra(rgba: bytearray) -> bytearray:
    out = bytearray(len(rgba))
    for i in range(0, len(rgba), 4):
        r, g, b, a = rgba[i : i + 4]
        if a == 255:
            out[i : i + 4] = bytes((b, g, r, a))
        elif a:
            out[i : i + 4] = bytes(((b * a + 127) // 255, (g * a + 127) // 255, (r * a + 127) // 255, a))
    return out


def pictures(text: str) -> list[bytes]:
    """The pixel pictures of a document in the order of `Svg.pictures`."""
    found = []
    for uri in re.findall(r"href=[\"']\s*data:([^\"']*)", text):
        head, _, body = uri.partition(",")
        data = unquote_to_bytes(body)
        if ";base64" in head:
            data = base64.b64decode(re.sub(rb"\s", b"", data) + b"==")
        if data[:2] == b"\x1f\x8b":
            continue
        if data.lstrip()[:1] == b"<":
            found += pictures(data.decode("utf-8", "replace"))
        else:
            found.append(data)
    return found


def compare(job: tuple[str, str]) -> tuple[bool, str]:
    raw, png = job
    pixels = Path(raw).read_bytes()
    width, height, want = read_png(Path(png).read_bytes())
    if len(want) != len(pixels):
        return False, f"the reference is {width}x{height}"
    want = premultiplied_bgra(want)
    if want == pixels:
        return True, ""
    total = bad = 0
    for i in range(0, len(pixels), 4):
        if pixels[i : i + 4] != want[i : i + 4]:
            off = [abs(pixels[i + k] - want[i + k]) for k in range(4)]
            total += sum(off)
            bad += max(off) > EDGE
    mean = total / len(pixels)
    good = bad <= width * height * EDGE_PART and mean <= MEAN
    return good, f"{bad} pixels off, mean {mean:.2f}"


def fetch() -> Path:
    home = ROOT / "_build" / "svg_suite" / COMMIT
    if not (home / SUITE).is_dir():
        shutil.rmtree(home, ignore_errors=True)
        home.mkdir(parents=True)
        for args in (
            ["init", "-q"],
            ["remote", "add", "origin", REPOSITORY],
            ["sparse-checkout", "set", SUITE],
            ["fetch", "-q", "--depth=1", "--filter=blob:none", "origin", COMMIT],
            ["checkout", "-q", "FETCH_HEAD"],
        ):
            subprocess.run(["git", *args], cwd=home, check=True)
    return home / SUITE


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--all", action="store_true", help="fetch and run the whole suite")
    parser.add_argument("-v", "--verbose", action="store_true", help="list every file that differs")
    args = parser.parse_args()
    files = fetch() if args.all else HOME / "files"
    known = {}
    for line in (HOME / "known.tsv").read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            name, _, reason = line.partition("\t")
            known[name] = reason
    names = [
        name
        for name in sorted(p.relative_to(files).as_posix() for p in files.rglob("*.svg"))
        if name.rsplit("/", 1)[0] not in LEFT_OUT and not name.startswith("text/")
        and (files / name).with_suffix(".png").is_file()
    ]
    subprocess.run(
        ["moon", "build", "--target", "native", "--release", "tests/svg_suite"], cwd=ROOT, check=True
    )
    built = [p for p in (ROOT / "_build" / "native" / "release" / "build").rglob("svg_suite.exe")]
    if len(built) != 1:
        sys.exit(f"expected one svg_suite.exe, found {len(built)}")
    with tempfile.TemporaryDirectory() as temp:
        out = Path(temp)
        for i, name in enumerate(names):
            for k, data in enumerate(pictures((files / name).read_text("utf-8", "replace"))):
                try:
                    width, height, rgba = read_png(data)
                except (ValueError, zlib.error):
                    continue
                (out / f"{i}.{k}").write_bytes(struct.pack("<ii", width, height) + premultiplied_bgra(rgba))
        (out / "list").write_text("\n".join(str(files / name) for name in names), encoding="utf-8")
        run = subprocess.run([str(built[0]), str(out / "list"), temp], capture_output=True, text=True)
        lines = [line.split("\t") for line in run.stdout.splitlines()]
        if run.returncode or len(lines) != len(names):
            print(run.stderr, file=sys.stderr)
            sys.exit(f"stopped with {run.returncode} after {len(lines)} of {len(names)} files")
        with ProcessPoolExecutor() as pool:
            jobs = [
                (str(out / f"{i}.raw"), str((files / name).with_suffix(".png")))
                for i, name in enumerate(names)
                if lines[i][1] != "0"
            ]
            results = dict(zip([j[0] for j in jobs], pool.map(compare, jobs, chunksize=8)))
    groups: Counter[str] = Counter()
    passed: Counter[str] = Counter()
    fresh, silent, fixed = [], [], []
    for i, name in enumerate(names):
        group = name.rsplit("/", 1)[0]
        groups[group] += 1
        good, detail = results.get(str(out / f"{i}.raw"), (False, "not drawn"))
        missing = lines[i][3]
        passed[group] += good
        if good:
            if name in known:
                fixed.append(name)
            continue
        if not missing:
            silent.append(name)
        if name not in known:
            fresh.append(name)
        if args.verbose or name not in known:
            print(f"{name}: {detail}; missing: {missing or 'nothing'}; {known.get(name, 'not known')}")
    if args.verbose:
        for group, count in sorted(groups.items()):
            print(f"{passed[group]:4} of {count:4}  {group}")
    print(f"{sum(passed.values())} of {len(names)} files pass, {len(silent)} differ and report nothing missing")
    for name in fixed:
        print(f"now passes, remove it from known.tsv: {name}")
    return 1 if fresh or fixed else 0


if __name__ == "__main__":
    sys.exit(main())

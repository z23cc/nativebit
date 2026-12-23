#!/usr/bin/env python3
"""Generate packages/nativebit/emoji from Unicode and CLDR data.

The sources are pinned by URL and SHA-256. They are read as data and never kept in the
repository. `--source DIR` reads them from a directory instead of the network, and `--check`
compares the result with the checked-in files instead of writing them.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
import urllib.request
from pathlib import Path

PACKAGE = Path(__file__).resolve().parent.parent / "packages/nativebit/emoji"
EMOJI_VERSION = "18.0"
CLDR_VERSION = "49.0.0"
CLDR = f"https://raw.githubusercontent.com/unicode-org/cldr-json/{CLDR_VERSION}"
SOURCES = {
    "emoji-test.txt": (
        f"https://www.unicode.org/Public/{EMOJI_VERSION}.0/emoji/emoji-test.txt",
        "8f3735cda1f92a779d78af67cf86066bb1f07143dc22f2ac29394d9bc57ab21a",
    ),
    "annotations.json": (
        f"{CLDR}/cldr-json/cldr-annotations-full/annotations/en/annotations.json",
        "6b6b6e0e5f211bc31cf3fa39f385d80dea6cd19ee19bbc6db9071fce3ae5d360",
    ),
    "annotationsDerived.json": (
        f"{CLDR}/cldr-json/cldr-annotations-derived-full/annotationsDerived/en/annotations.json",
        "7aad034f689cb6553f8d7366bfee8c4ea2818c7776907bc5118aab575223dea3",
    ),
    "LICENSE": (
        f"{CLDR}/LICENSE",
        "220ba0e1c43b99530d2d5bdb892a99dca0989414f51ab695ecd90163eaa1ec3b",
    ),
}
VS16 = "\ufe0f"
ZWJ = "\u200d"
HANDSHAKE = "\U0001f91d"
TONES = [chr(c) for c in range(0x1F3FB, 0x1F400)]
LINE = re.compile(r"([0-9A-F ]+?)\s*; (\S+)\s*# \S+ E(\d+)\.(\d+) (.*)")


def load(name: str, source: Path | None) -> bytes:
    url, digest = SOURCES[name]
    if source:
        data = (source / name).read_bytes()
    else:
        with urllib.request.urlopen(url, timeout=60) as reply:
            data = reply.read()
    actual = hashlib.sha256(data).hexdigest()
    if actual != digest:
        raise SystemExit(f"{name}: expected SHA-256 {digest}, got {actual}")
    return data


def toned(emoji: str, tone: str, bases: set[str]) -> str:
    """`EmojiSet::glyph` in packages/nativebit/widgets/emoji_picker.mbt, kept the same."""
    out = ""
    previous = ""
    for ch in emoji:
        if ch == VS16 and previous in bases:
            continue
        out += ch
        if ch in bases and not (ch == HANDSHAKE and previous == ZWJ):
            out += tone
        previous = ch
    return out


Version = tuple[int, int]


def parse(text: str) -> tuple[list[tuple[str, list]], dict[str, tuple[Version, str]]]:
    """The groups without skin tones, and the version and name of every emoji with one."""
    groups: list[tuple[str, list]] = []
    skin = {}
    for line in text.splitlines():
        if line.startswith("# group: "):
            groups.append((line[9:].strip(), []))
        elif (m := LINE.match(line)) and m[2] == "fully-qualified":
            emoji = "".join(chr(int(cp, 16)) for cp in m[1].split())
            if any(t in emoji for t in TONES):
                skin[emoji] = ((int(m[3]), int(m[4])), m[5])
            else:
                groups[-1][1].append((emoji, int(m[3]), int(m[4]), m[5]))
    return [g for g in groups if g[1]], skin


def tone_kinds(groups: list, skin: dict) -> tuple[set[str], dict[str, Version]]:
    """The code points a tone goes behind, and the emoji every tone of which exists, with the
    version that has them all."""
    bases = {a for s in skin for a, b in zip(s, s[1:]) if b in TONES}
    takes = {}
    for _, rows in groups:
        for emoji, *_ in rows:
            forms = [skin.get(toned(emoji, t, bases)) for t in TONES]
            if all(forms):
                takes[emoji] = max(form[0] for form in forms)
            elif any(forms):
                raise SystemExit(f"{emoji}: only some skin tones exist")
    # The rest of the toned sequences mix two tones, which one choice cannot give.
    single = {s for s in skin if len({ch for ch in s if ch in TONES}) == 1}
    made = {toned(e, t, bases) for e in takes for t in TONES}
    if single != made:
        raise SystemExit(f"skin tones the rule cannot make: {sorted(single ^ made)}")
    return bases, takes


def plain(emoji: str) -> str:
    """`emoji_plain` in the picker, kept the same."""
    return "".join(ch for ch in emoji if ch != VS16 and ch not in TONES)


def pair_bases(groups: list, skin: dict) -> dict[str, str]:
    """The emoji for each pair in two skin tones that is spelled otherwise without them."""
    own = {plain(emoji) for _, rows in groups for emoji, *_ in rows}
    names = {label: emoji for _, rows in groups for emoji, _, _, label in rows}
    out = {}
    for emoji, (_, label) in skin.items():
        if plain(emoji) not in own:
            out[plain(emoji)] = names[label.split(":")[0]]
    return out


def version(major: int, minor: int) -> str:
    return chr(48 + major) + chr(48 + minor)


def keywords(name: str, note: dict) -> str:
    seen = set(re.split(r"\W+", name.lower()))
    out = []
    for phrase in note.get("default", []):
        for word in re.split(r"[\s|]+", phrase.lower()):
            if word and word not in seen:
                seen.add(word)
                out.append(word)
    return " ".join(out)


def literal(text: str) -> str:
    out = []
    for byte in text.encode():
        if byte == 0x0A:
            out.append("\\n")
        elif byte == 0x09:
            out.append("\\t")
        elif byte in (0x22, 0x5C):
            out.append("\\" + chr(byte))
        elif 0x20 <= byte < 0x7F:
            out.append(chr(byte))
        else:
            out.append(f"\\x{byte:02x}")
    return "".join(out)


def ranges(bases: set[str]) -> list[tuple[int, int]]:
    out: list[tuple[int, int]] = []
    for cp in sorted(map(ord, bases)):
        if out and out[-1][1] == cp - 1:
            out[-1] = (out[-1][0], cp)
        else:
            out.append((cp, cp))
    return out


def generate(source: Path | None) -> dict[str, bytes]:
    groups, skin = parse(load("emoji-test.txt", source).decode())
    notes = json.loads(load("annotations.json", source))["annotations"]["annotations"]
    notes |= json.loads(load("annotationsDerived.json", source))["annotationsDerived"]["annotations"]
    bases, takes = tone_kinds(groups, skin)
    pairs: dict[str, list[str]] = {}
    for pair, base in pair_bases(groups, skin).items():
        pairs.setdefault(base, []).append(pair)
    code = [
        "// Generated by scripts/generate_emoji.py. Do not edit.",
        f"// Unicode Emoji {EMOJI_VERSION} and CLDR {CLDR_VERSION}. See LICENSE-UNICODE.",
        "",
    ]
    names = []
    for name, rows in groups:
        fn = "group_" + re.sub(r"\W+", "_", name.lower())
        names.append(fn)
        text = name + "\n"
        for emoji, major, minor, label in rows:
            note = notes.get(emoji.replace(VS16, "")) or notes.get(emoji)
            if note is None:
                raise SystemExit(f"{emoji}: no CLDR annotation")
            label = note.get("tts", [label])[0]
            tones = takes.get(emoji)
            head = version(major, minor)
            if tones is None:
                head += "-"
            elif tones <= (major, minor):
                head += "+"
            else:
                head += "*" + version(*tones)
            row = [head + emoji, label, keywords(label, note), *pairs.get(emoji, [])]
            if any(c in field for field in row for c in "\t\n"):
                raise SystemExit(f"{emoji}: a field holds a separator")
            text += "\t".join(row) + "\n"
        code += ["///|", f"fn {fn}() -> Bytes {{", f'  b"{literal(text)}"', "}", ""]
    code += ["///|", "fn tables() -> Array[Bytes] {", "  ["]
    code += [f"    {fn}()," for fn in names]
    code += ["  ]", "}", ""]
    code += ["///|", "fn bases() -> Array[(Int32, Int32)] {", "  ["]
    code += [f"    (0x{a:04X}, 0x{b:04X})," for a, b in ranges(bases)]
    code += ["  ]", "}", ""]
    return {
        "emoji_data.mbt": "\n".join(code).encode(),
        "LICENSE-UNICODE": load("LICENSE", source),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="read the pinned files from this directory")
    parser.add_argument("--check", action="store_true", help="compare, write nothing")
    args = parser.parse_args()
    stale = []
    for name, data in generate(args.source).items():
        path = PACKAGE / name
        if args.check:
            if not path.exists() or path.read_bytes() != data:
                stale.append(name)
        else:
            path.write_bytes(data)
    if stale:
        print(f"stale: {', '.join(stale)}. Run scripts/generate_emoji.py", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

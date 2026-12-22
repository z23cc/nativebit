"""Read import blocks for the NativeBit package and runtime checks."""

from __future__ import annotations

from pathlib import Path
import re

# Consume quoted strings as a whole so URLs, braces and escaped quotes inside
# options cannot turn into comments or imports.
_STRING = r'"(?:[^"\\]|\\.)*"'
_COMMENTS = re.compile(_STRING + r'|//[^\n]*')
_TOKENS = re.compile(_STRING + r'|\w+|[^\s]')


def strip_comments(text: str) -> str:
    return _COMMENTS.sub(lambda m: "" if m[0].startswith("//") else m[0], text)


def extract_imports(
    path: str | Path,
    *,
    production_only: bool = False,
    wbtest_only: tuple[str, ...] = (),
) -> set[str]:
    text = strip_comments(Path(path).read_text(encoding="utf-8"))
    tokens = _TOKENS.findall(text)
    imports: set[str] = set()
    i = 0
    while i < len(tokens):
        if tokens[i:i + 2] != ["import", "{"]:
            i += 1
            continue
        i += 2
        block = set()
        depth = 1
        while depth and i < len(tokens):
            token = tokens[i]
            i += 1
            if token == "{":
                depth += 1
            elif token == "}":
                depth -= 1
            elif token.startswith('"'):
                block.add(token[1:-1])
        if depth:
            raise ValueError(f"{path} has an unterminated import block")
        if i + 1 < len(tokens) and tokens[i] == "for":
            kind = tokens[i + 1]
            i += 2
            if production_only and kind in ('"test"', '"wbtest"'):
                continue
            if kind == '"wbtest"':
                block.difference_update(wbtest_only)
        imports.update(block)
    return imports

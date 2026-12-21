#!/usr/bin/env python3
"""Step B gate: no zero-JS artifact can reach `js_runtime/`.

QuickJS-NG lives in the native-only package `js_runtime/quickjs`, linked only
by the TSX executables that opt in (plan ADR-B7). This walks the production
`moon.pkg` import graph (test-only imports excluded) from every zero-JS root
and fails if any `js_runtime/` package is reachable. It also fails if any
manifest outside `js_runtime/` links the QuickJS archive, with one exception:
`examples/bench_gate`, the benchmark executable that loads TSX bundles, links
it itself because moon does not pass a library's link flags on to the
executable (`ARCHIVE_LINKERS`).

Pure standard library; reads manifests only, builds nothing.
"""

from __future__ import annotations

import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULE = "z23cc/nativebit"

# The artifacts with a zero-JS budget, and the shared layers under them.
ROOTS = (
    "examples/workbench",
    "examples/workbench_app",
    "examples/workbench_win",
    "examples/web_preview",
    "examples/web_workbench",
    ".",
    "engine",
    "element",
    "host",
    "host/dialog_codec",
    "host/menu_codec",
    "task",
    "signal",
    "signal_work",
    "signal_desktop",
    "signal_persist",
    "signal_inspector",
    "runtime_abi",
    "platform/macos",
    "platform/web",
    "platform/web_core",
    "platform/web_signal",
    "signal_host",
    "signal_replay",
    "platform/windows/core",
    "platform/windows/signal",
    "examples/signal_min",
    "examples/signal_min_mac",
    "examples/signal_min_win",
    "examples/peers_app",
    "examples/peers",
    "examples/peers_win",
    "dock/layout",
    "dock/signal",
    "widgets",
    "examples/gallery_app",
    "examples/signal_gallery_mac",
    "examples/terminal_demo",
    "examples/logviewer_app",
    "examples/explorer_app",
    "examples/studio",
)

FORBIDDEN_PREFIX = f"{MODULE}/js_runtime"
ARCHIVE = "libnb_qjs.a"
# The executables that opt in to QuickJS and so link the archive themselves.
ARCHIVE_LINKERS = ("examples/bench_gate/moon.pkg",)


def strip_comments(text: str) -> str:
    out = []
    in_str = False
    i = 0
    while i < len(text):
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < len(text):
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
            out.append(ch)
        elif text.startswith("//", i):
            while i < len(text) and text[i] != "\n":
                i += 1
            continue
        else:
            out.append(ch)
        i += 1
    return "".join(out)


IMPORT_BLOCK = re.compile(r'\bimport\s*\{(?P<body>[^}]*)\}(?P<tail>\s*for\s+"(?P<kind>[^"]+)")?')
STRING = re.compile(r'"([^"]+)"')


def production_imports(pkg_dir: pathlib.Path) -> set[str]:
    manifest = pkg_dir / "moon.pkg"
    if not manifest.is_file():
        return set()
    text = strip_comments(manifest.read_text(encoding="utf-8"))
    out: set[str] = set()
    for m in IMPORT_BLOCK.finditer(text):
        if m.group("kind"):  # `for "test"` / `for "wbtest"`
            continue
        out.update(STRING.findall(m.group("body")))
    return out


def package_dir(import_path: str) -> pathlib.Path | None:
    if import_path == MODULE:
        return REPO_ROOT
    if import_path.startswith(MODULE + "/"):
        return REPO_ROOT / import_path[len(MODULE) + 1 :]
    return None


def main() -> int:
    errors: list[str] = []
    for root in ROOTS:
        start = REPO_ROOT / root
        if not (start / "moon.pkg").is_file():
            errors.append(f"root {root} has no moon.pkg")
            continue
        seen: dict[str, str | None] = {root: None}
        queue = [root]
        while queue:
            rel = queue.pop()
            for imp in sorted(production_imports(REPO_ROOT / rel)):
                if imp.startswith(FORBIDDEN_PREFIX):
                    chain = [imp, rel]
                    cur = seen[rel]
                    while cur is not None:
                        chain.append(cur)
                        cur = seen[cur]
                    errors.append(f"{root} reaches {imp}: " + " <- ".join(chain))
                    continue
                d = package_dir(imp)
                if d is None:
                    continue
                key = d.relative_to(REPO_ROOT).as_posix() or "."
                if key not in seen:
                    seen[key] = rel
                    queue.append(key)

    for manifest in sorted(REPO_ROOT.rglob("moon.pkg")):
        rel = manifest.relative_to(REPO_ROOT).as_posix()
        if rel.startswith(("_build/", "js_runtime/", ".mooncakes/")) or rel in ARCHIVE_LINKERS:
            continue
        if ARCHIVE in strip_comments(manifest.read_text(encoding="utf-8")):
            errors.append(f"{rel} links {ARCHIVE}")

    if errors:
        for e in errors:
            print(f"FAIL: {e}", file=sys.stderr)
        return 1
    print(f"js_runtime isolation PASS: {len(ROOTS)} zero-JS roots cannot reach {FORBIDDEN_PREFIX}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

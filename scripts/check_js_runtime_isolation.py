#!/usr/bin/env python3
"""Step B gate: no zero-JS artifact can reach `packages/runtime/`.

QuickJS-NG lives in the native-only package `packages/runtime/quickjs`, linked only
by the TSX executables that opt in (plan ADR-B7). This walks the production
`moon.pkg` import graph (test-only imports excluded) from every zero-JS root
and fails if any `packages/runtime/` package is reachable. It also fails if any
manifest outside `packages/runtime/` links the QuickJS archive, with one exception:
`bench/bench_gate`, the benchmark executable that loads TSX bundles, links
it itself because moon does not pass a library's link flags on to the
executable (`ARCHIVE_LINKERS`).

Pure standard library; reads manifests only, builds nothing.
"""

from __future__ import annotations

import pathlib
import sys

from moon_manifest import extract_imports, strip_comments
from repo_layout import MODULES, SDK, package_source

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent

# The artifacts with a zero-JS budget, and the shared layers under them.
ROOTS = (
    "apps/workbench",
    "apps/workbench_app",
    "apps/workbench_gates",
    "apps/workbench_win",
    "examples/web_preview",
    "apps/web_workbench",
    SDK,
    f"{SDK}/vector",
    f"{SDK}/markdown",
    f"{SDK}/graphemes",
    f"{SDK}/richdoc",
    f"{SDK}/engine",
    f"{SDK}/host",
    f"{SDK}/host/dialog_codec",
    f"{SDK}/host/menu_codec",
    f"{SDK}/host/clip_codec",
    f"{SDK}/task",
    f"{SDK}/signal",
    f"{SDK}/signal_work",
    f"{SDK}/signal_desktop",
    f"{SDK}/signal_page",
    f"{SDK}/signal_persist",
    f"{SDK}/signal_inspector",
    f"{SDK}/runtime_abi",
    f"{SDK}/platform/macos",
    f"{SDK}/platform/web_core",
    f"{SDK}/platform/web_signal",
    f"{SDK}/signal_host",
    f"{SDK}/signal_replay",
    f"{SDK}/platform/windows/core",
    f"{SDK}/platform/windows/signal",
    "examples/signal_min",
    "examples/signal_min_mac",
    "examples/ax_validation_mac",
    "examples/text_styles_mac",
    "examples/signal_min_win",
    "examples/image_demo",
    "examples/image_demo_mac",
    "apps/peers_app",
    "apps/peers",
    "apps/peers_win",
    f"{SDK}/dock/layout",
    f"{SDK}/dock/signal",
    f"{SDK}/widgets",
    f"{SDK}/graphics",
    f"{SDK}/charts",
    f"{SDK}/timeline",
    f"{SDK}/math",
    f"{SDK}/nodegraph",
    f"{SDK}/diagram",
    f"{SDK}/effect",
    f"{SDK}/extensions",
    "apps/catalog",
    "apps/catalog_mac",
    "apps/gallery_app",
    "apps/signal_gallery_mac",
    "examples/terminal_demo",
    "apps/logviewer_app",
    "apps/explorer_app",
    "apps/studio",
)

FORBIDDEN_PREFIX = MODULES["packages/runtime"]
ARCHIVE = "libnb_qjs.a"
# The executables that opt in to QuickJS and so link the archive themselves.
ARCHIVE_LINKERS = ("bench/bench_gate/moon.pkg",)


def package_dir(import_path: str) -> pathlib.Path | None:
    source = package_source(import_path)
    return REPO_ROOT / source if source is not None else None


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
            manifest = REPO_ROOT / rel / "moon.pkg"
            if not manifest.is_file():
                errors.append(f"{root} reaches missing manifest {rel}/moon.pkg")
                continue
            for imp in sorted(extract_imports(manifest, production_only=True)):
                if imp == FORBIDDEN_PREFIX or imp.startswith(FORBIDDEN_PREFIX + "/"):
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
        if rel.startswith(("_build/", "packages/runtime/", ".mooncakes/")) or rel in ARCHIVE_LINKERS:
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

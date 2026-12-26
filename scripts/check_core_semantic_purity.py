#!/usr/bin/env python3
"""Phase 4 Wave 0 CI Gate: `core-semantic-purity` (`docs/phase4-spec.md` §1.1 & §2.2).

Verifies that the shared MoonBit packages
never hardcode bare macOS kVK virtual keycode magic literals or platform-locked editing modifiers,
and that platform hosts do not re-declare pure types (`CursorKind`, `DispatchBatch`, `DispatchItem`).
"""

from __future__ import annotations

import argparse
import pathlib
import re

from repo_layout import SDK, package_id

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent

# The Web preview has a separate wasm-gc build and size gate.
PURE_PACKAGES = (
    SDK,
    f"{SDK}/vector",
    f"{SDK}/pdf",
    f"{SDK}/markdown",
    f"{SDK}/graphemes",
    f"{SDK}/codes",
    f"{SDK}/diff",
    f"{SDK}/grammars",
    f"{SDK}/compress",
    f"{SDK}/exr",
    f"{SDK}/wide",
    f"{SDK}/digest",
    f"{SDK}/tcp",
    f"{SDK}/richdoc",
    f"{SDK}/sheets",
    f"{SDK}/cmd/main",
    f"{SDK}/engine",
    f"{SDK}/host",
    f"{SDK}/host/menu_codec",
    f"{SDK}/host/clip_codec",
    f"{SDK}/host/dialog_codec",
    f"{SDK}/task",
    f"{SDK}/sound",
    f"{SDK}/hardware",
    f"{SDK}/services",
    f"{SDK}/services/links",
    f"{SDK}/services/launch",
    f"{SDK}/services/notify",
    f"{SDK}/services/clipboard",
    f"{SDK}/services/promises",
    f"{SDK}/services/store",
    f"{SDK}/services/files",
    f"{SDK}/services/process",
    f"{SDK}/services/secrets",
    f"{SDK}/services/machine",
    f"{SDK}/services/tray",
    f"{SDK}/services/recents",
    f"{SDK}/services/panels",
    f"{SDK}/services/indicators",
    f"{SDK}/services/settings",
    f"{SDK}/services/insets",
    f"{SDK}/services/history",
    f"{SDK}/services/gamepad",
    f"{SDK}/services/search",
    f"{SDK}/services/shrink",
    f"{SDK}/signal",
    f"{SDK}/signal_work",
    "tests/regression",
    "tests/microbench",
    f"{SDK}/signal_host",
    f"{SDK}/signal_desktop",
    f"{SDK}/signal_page",
    f"{SDK}/signal_persist",
    f"{SDK}/signal_inspector",
    f"{SDK}/signal_replay",
    f"{SDK}/runtime_abi",
    f"{SDK}/http",
    f"{SDK}/picture",
    f"{SDK}/updates",
    f"{SDK}/updates/prompt",
    f"{SDK}/workspace",
    f"{SDK}/extensions",
    f"{SDK}/filetree",
    f"{SDK}/streams",
    f"{SDK}/terminal",
    f"{SDK}/emoji",
    "apps/workbench_app",
    "apps/catalog",
    "apps/catalog/fonts",
    "apps/gallery_app",
    "apps/logviewer_app",
    "apps/explorer_app",
    "apps/peers_app",
    "examples/signal_min",
    f"{SDK}/dock/layout",
    f"{SDK}/dock/signal",
    f"{SDK}/widgets",
    f"{SDK}/words",
    f"{SDK}/testkit",
    f"{SDK}/faults",
    f"{SDK}/format",
    f"{SDK}/format/zone",
    *(f"{SDK}/format/{lang}" for lang in "es fr pt it nl ru ko ar he tr pl hi".split()),
    f"{SDK}/graphics",
    f"{SDK}/charts",
    f"{SDK}/timeline",
    f"{SDK}/math",
    f"{SDK}/nodegraph",
    f"{SDK}/diagram",
    f"{SDK}/effect",
    f"{SDK}/effect/samples",
    "tests/replay",
)

# Bare kVK magic literals that must ONLY appear as named constants in `packages/nativebit/engine/events.mbt`
FORBIDDEN_KVK_PATTERN = re.compile(
    r"\b(?:keycode|kc|payload)\s*(?:==|!=)\s*"
    r"(?:36|48|49|51|53|76|96|97|98|99|100|101|103|109|111|115|116|117|118|119|120|121|122|123|124|125|126)U\b"
)

FORBIDDEN_CHORD_KVK_PATTERN = re.compile(
    r"chord_key\s*\([^,\n]+,\s*"
    r"(?:36|48|49|51|53|76|96|97|98|99|100|101|103|109|111|115|116|117|118|119|120|121|122|123|124|125|126)U\s*\)"
)

FORBIDDEN_EDIT_META_PATTERN = re.compile(
    r"chord_char\s*\(\s*@engine\.mod_meta\s*,\s*'[acxv]'\s*\)"
)


def strip_line_comments(line: str) -> str:
    idx = line.find("//")
    return line[:idx] if idx != -1 else line


def check_pure_packages(packages: list[pathlib.Path]) -> list[str]:
    violations: list[str] = []

    for pdir in packages:
        if not (pdir / "moon.pkg").is_file():
            violations.append(f"missing package manifest: {pdir / 'moon.pkg'}")
            continue
        sources = pdir.glob("*.mbt") if pdir == REPO_ROOT / SDK else pdir.rglob("*.mbt")
        for path in sorted(sources):
            name = path.name
            if name.endswith(("_test.mbt", "_wbtest.mbt")):
                continue
            rel = path.relative_to(REPO_ROOT).as_posix() if path.is_relative_to(REPO_ROOT) else str(path)
            text = path.read_text(encoding="utf-8")
            for lineno, raw_line in enumerate(text.splitlines(), start=1):
                code = strip_line_comments(raw_line)
                if rel != "packages/nativebit/engine/events.mbt":
                    if FORBIDDEN_KVK_PATTERN.search(code):
                        violations.append(
                            f"{rel}:{lineno}: bare macOS kVK literal in keycode check (use @engine.vk_*)"
                        )
                    if FORBIDDEN_CHORD_KVK_PATTERN.search(code):
                        violations.append(
                            f"{rel}:{lineno}: bare macOS kVK literal in chord_key() (use @engine.vk_*)"
                        )
                if FORBIDDEN_EDIT_META_PATTERN.search(code):
                    violations.append(
                        f"{rel}:{lineno}: hardcoded mod_meta editing shortcut (use self.primary_mod)"
                    )

    return violations


def check_app(app: pathlib.Path) -> list[str]:
    violations = check_pure_packages([app])
    manifest = app / "moon.pkg"
    text = "\n".join(strip_line_comments(line) for line in manifest.read_text(encoding="utf-8").splitlines())
    for forbidden in ("native-stub", "cc-flags", "cc-link-flags", "stub-cc-flags",
                      "supported_targets", "z23cc/nativebit/platform/", "z23cc/nativebit_"):
        if forbidden in text:
            violations.append(f"{manifest}: {forbidden} is not allowed in a shared app")
    return violations


def check_paths() -> list[str]:
    # Checking '.' would include all native hosts. Select the root package by source file.
    return [pkg if pkg != SDK else f"{SDK}/nativebit.mbt" for pkg in PURE_PACKAGES]


def halves() -> dict[str, list[str]]:
    """Two parts that compile for about as long, because their tests have about the same size."""
    sizes = {pkg: sum(f.stat().st_size for f in (REPO_ROOT / pkg).glob("*test.mbt")) for pkg in PURE_PACKAGES}
    parts: dict[str, list[str]] = {"half1": [], "half2": []}
    for pkg in sorted(sizes, key=sizes.get, reverse=True):
        min(parts.values(), key=lambda part: sum(sizes[p] for p in part)).append(pkg)
    return {name: [package_id(pkg) for pkg in part] for name, part in parts.items()}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=pathlib.Path, help="also verify a generated consumer app package")
    parser.add_argument("--github-output", type=pathlib.Path, help="append the core check and test arguments")
    parser.add_argument("--list-pure-packages", action="store_true", help="print PURE_PACKAGES one per line and exit")
    parser.add_argument("--list-check-paths", action="store_true", help="print CI moon check paths one per line and exit")
    args = parser.parse_args()
    if args.list_pure_packages:
        for pkg in PURE_PACKAGES:
            print(pkg)
        return 0
    if args.list_check_paths:
        for path in check_paths():
            print(path)
        return 0
    violations = check_pure_packages([REPO_ROOT / pkg for pkg in PURE_PACKAGES])
    if args.app:
        violations.extend(check_app(args.app.resolve()))

    # Ensure platform packages do not duplicate pure host protocol types
    platform_dir = REPO_ROOT / SDK / "platform"
    if platform_dir.exists():
        for path in sorted(platform_dir.rglob("*.mbt")):
            rel = path.relative_to(REPO_ROOT).as_posix()
            text = path.read_text(encoding="utf-8")
            for lineno, raw_line in enumerate(text.splitlines(), start=1):
                code = strip_line_comments(raw_line)
                if re.search(r"\b(enum|struct)\s+(CursorKind|DispatchItem|DispatchBatch)\b", code):
                    violations.append(
                        f"{rel}:{lineno}: duplicated pure type declaration (must reuse @host.*)"
                    )

    if violations:
        print("CORE_SEMANTIC_PURITY_FAIL:")
        for v in violations:
            print(f"  - {v}")
        return 1

    if args.github_output:
        paths = check_paths()
        packages = [package_id(pkg) for pkg in PURE_PACKAGES]
        with args.github_output.open("a", encoding="utf-8") as stream:
            print("paths=" + " ".join(paths), file=stream)
            for name, part in ("tests", packages), *halves().items():
                print(f"{name}=" + " ".join(f"-p {pkg}" for pkg in part), file=stream)

    print("CORE_SEMANTIC_PURITY_PASS (pure packages free of bare kVK literals, hardcoded editing mod_meta, and duplicate host types)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""Phase 4 Wave 0 CI Gate: `core-semantic-purity` (`docs/phase4-spec.md` §1.1 & §2.2).

Verifies that pure MoonBit packages (`engine/`, `element/`, `base/`, `examples/workbench_app/`)
never hardcode bare macOS kVK virtual keycode magic literals or platform-locked editing modifiers,
and that platform hosts do not re-declare pure types (`CursorKind`, `DispatchBatch`, `DispatchItem`).
"""

from __future__ import annotations

import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent

PURE_DIRS = [
    REPO_ROOT / "engine",
    REPO_ROOT / "element",
    REPO_ROOT / "base",
    REPO_ROOT / "examples" / "workbench_app",
]

# Bare kVK magic literals that must ONLY appear as named constants in `engine/events.mbt`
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


def main() -> int:
    violations: list[str] = []

    for pdir in PURE_DIRS:
        if not pdir.exists():
            continue
        for path in sorted(pdir.rglob("*.mbt")):
            name = path.name
            if name.endswith("_test.mbt") or name.endswith("_wbtest.mbt"):
                continue
            rel = path.relative_to(REPO_ROOT).as_posix()
            text = path.read_text(encoding="utf-8")
            for lineno, raw_line in enumerate(text.splitlines(), start=1):
                code = strip_line_comments(raw_line)
                if rel != "engine/events.mbt":
                    if FORBIDDEN_KVK_PATTERN.search(code):
                        violations.append(
                            f"{rel}:{lineno}: bare macOS kVK literal in keycode check (use @engine.vk_*)"
                        )
                    if FORBIDDEN_CHORD_KVK_PATTERN.search(code):
                        violations.append(
                            f"{rel}:{lineno}: bare macOS kVK literal in chord_key() (use @engine.vk_*)"
                        )
                if rel == "element/runtime.mbt" and FORBIDDEN_EDIT_META_PATTERN.search(code):
                    violations.append(
                        f"{rel}:{lineno}: hardcoded mod_meta editing shortcut (use self.primary_mod)"
                    )

    # Ensure platform packages do not duplicate pure element types
    platform_dir = REPO_ROOT / "platform"
    if platform_dir.exists():
        for path in sorted(platform_dir.rglob("*.mbt")):
            rel = path.relative_to(REPO_ROOT).as_posix()
            text = path.read_text(encoding="utf-8")
            for lineno, raw_line in enumerate(text.splitlines(), start=1):
                code = strip_line_comments(raw_line)
                if re.search(r"\b(enum|struct)\s+(CursorKind|DispatchItem|DispatchBatch)\b", code):
                    violations.append(
                        f"{rel}:{lineno}: duplicated pure type declaration (must reuse @element.*)"
                    )

    if violations:
        print("CORE_SEMANTIC_PURITY_FAIL:")
        for v in violations:
            print(f"  - {v}")
        return 1

    print("CORE_SEMANTIC_PURITY_PASS (pure packages free of bare kVK literals, hardcoded editing mod_meta, and duplicate host types)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

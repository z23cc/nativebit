#!/usr/bin/env python3
import pathlib, re, sys

_REPO_ROOT = str(pathlib.Path(__file__).resolve().parent.parent)
if _REPO_ROOT not in sys.path:
    sys.path.insert(0, _REPO_ROOT)

from scripts.check_core_semantic_purity import PURE_PACKAGES

def strip_comments_preserve_strings(text: str) -> str:
    out = []
    i = 0
    n = len(text)
    in_str = False
    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] != "\n":
                i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)

forbidden_native_keys = ("native-stub", "cc-link-flags", "cc-flags", "stub-cc-flags")
pure_manifests = [
    (pathlib.Path(pkg) / "moon.pkg").as_posix()
    for pkg in (*PURE_PACKAGES, "examples/web_preview")
]

for path in pure_manifests:
    cleaned = strip_comments_preserve_strings(pathlib.Path(path).read_text(encoding="utf-8"))
    for key in forbidden_native_keys:
        if re.search(rf'(^|[\s{{,"]){re.escape(key)}([\s":=}}]|$)', cleaned):
            sys.exit(f"FORBIDDEN native key '{key}' found in {path}")

def extract_imports(path: str, *, test_only: tuple[str, ...] = ()) -> set[str]:
    cleaned = strip_comments_preserve_strings(pathlib.Path(path).read_text(encoding="utf-8"))
    out = set()
    i = 0
    n = len(cleaned)
    while i < n:
        # Skip top-level strings outside import blocks
        if cleaned[i] == '"':
            i += 1
            while i < n:
                if cleaned[i] == "\\" and i + 1 < n:
                    i += 2
                    continue
                if cleaned[i] == '"':
                    i += 1
                    break
                i += 1
            continue
        # Match keyword `import` at identifier boundary followed by `{`
        if cleaned.startswith("import", i):
            prev_ok = (i == 0) or not (cleaned[i - 1].isalnum() or cleaned[i - 1] == "_")
            j = i + 6
            next_ok = (j >= n) or not (cleaned[j].isalnum() or cleaned[j] == "_")
            if prev_ok and next_ok:
                while j < n and cleaned[j].isspace():
                    j += 1
                if j < n and cleaned[j] == "{":
                    block = set()
                    depth = 1
                    j += 1
                    while j < n and depth > 0:
                        c = cleaned[j]
                        if c == '"':
                            j += 1
                            start = j
                            buf = []
                            while j < n:
                                if cleaned[j] == "\\" and j + 1 < n:
                                    buf.append(cleaned[j : j + 2])
                                    j += 2
                                    continue
                                if cleaned[j] == '"':
                                    block.add("".join(buf))
                                    j += 1
                                    break
                                buf.append(cleaned[j])
                                j += 1
                            continue
                        elif c == "{":
                            depth += 1
                        elif c == "}":
                            depth -= 1
                        j += 1
                    if re.match(r'\s*for\s+"test"', cleaned[j:]):
                        block.difference_update(test_only)
                    out.update(block)
                    i = j
                    continue
        i += 1
    return out

for path in pure_manifests:
    for imp in extract_imports(path):
        if imp.startswith("z23cc/nativebit/platform/"):
            sys.exit(f"FORBIDDEN platform import '{imp}' in {path}")

wp_imports = extract_imports("examples/web_preview/moon.pkg")
wp_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine"}
if not wp_imports or (wp_imports - wp_allowed):
    sys.exit(f"examples/web_preview/moon.pkg imports {sorted(wp_imports)} violate whitelist {sorted(wp_allowed)}")

# Only the contrast test needs pow.
base_imports = extract_imports("base/moon.pkg", test_only=("moonbitlang/core/math",))
base_allowed = {
    "z23cc/nativebit",
    "z23cc/nativebit/engine",
    "z23cc/nativebit/element",
    "z23cc/nativebit/headless",
    "moonbitlang/core/json",
}
if not base_imports or (base_imports - base_allowed):
    sys.exit(f"base/moon.pkg imports {sorted(base_imports)} violate whitelist {sorted(base_allowed)}")

headless_imports = extract_imports("headless/moon.pkg")
headless_allowed = {"z23cc/nativebit/element", "z23cc/nativebit/engine"}
if not headless_imports or (headless_imports - headless_allowed):
    sys.exit(f"headless/moon.pkg imports {sorted(headless_imports)} violate whitelist {sorted(headless_allowed)}")

# The fine-grained frontend uses the retained kernel and shared host protocol.
signal_imports = extract_imports("signal/moon.pkg")
signal_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine", "z23cc/nativebit/host_protocol"}
if not signal_imports or (signal_imports - signal_allowed):
    sys.exit(f"signal/moon.pkg imports {sorted(signal_imports)} violate whitelist {sorted(signal_allowed)}")

# The Step B host ABI adds only the reactive frontend and JSON on top of that.
runtime_abi_imports = extract_imports("runtime_abi/moon.pkg")
runtime_abi_allowed = {
    "z23cc/nativebit",
    "z23cc/nativebit/engine",
    "z23cc/nativebit/signal",
    "moonbitlang/core/json",
}
if not runtime_abi_imports or (runtime_abi_imports - runtime_abi_allowed):
    sys.exit(f"runtime_abi/moon.pkg imports {sorted(runtime_abi_imports)} violate whitelist {sorted(runtime_abi_allowed)}")

host_protocol_imports = extract_imports("host_protocol/moon.pkg")
host_protocol_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine"}
if host_protocol_imports - host_protocol_allowed:
    sys.exit(f"host_protocol/moon.pkg imports {sorted(host_protocol_imports)} violate whitelist {sorted(host_protocol_allowed)}")

task_imports = extract_imports("task/moon.pkg")
if task_imports:
    sys.exit(f"task/moon.pkg must have no imports, found {sorted(task_imports)}")

for path in ("base/moon.pkg", "headless/moon.pkg", "signal/moon.pkg", "runtime_abi/moon.pkg",
             "host_protocol/moon.pkg", "task/moon.pkg"):
    cleaned = strip_comments_preserve_strings(pathlib.Path(path).read_text(encoding="utf-8"))
    if re.search(r'(^|[\s{,"])supported_targets([\s":=}]|$)', cleaned):
        sys.exit(f"FORBIDDEN supported_targets restriction in {path} (must compile on all 4 targets)")

for core_pkg in ("engine/moon.pkg", "element/moon.pkg"):
    core_imports = extract_imports(core_pkg)
    for imp in core_imports:
        if "json" in imp or imp == "z23cc/nativebit/base" or "async" in imp:
            sys.exit(f"FORBIDDEN import '{imp}' in {core_pkg}")

def strip_mbt_code(text: str) -> str:
    out = []
    i = 0
    n = len(text)
    interp_stack = []  # list of (kind, brace_depth) where kind in ('"', '$|')
    while i < n:
        ch = text[i]
        # Handle closing of active string interpolation expression \{ ... }
        if interp_stack and ch == "{":
            kind, depth = interp_stack[-1]
            interp_stack[-1] = (kind, depth + 1)
            out.append(ch)
            i += 1
            continue
        if interp_stack and ch == "}":
            kind, depth = interp_stack[-1]
            if depth == 0:
                interp_stack.pop()
                out.append(" ")
                i += 1
                # Resume outer string literal
                if kind == '"':
                    while i < n:
                        c = text[i]
                        if c == "\\" and i + 1 < n:
                            if text[i + 1] == "{":
                                interp_stack.append(('"', 0))
                                out.append(" ")
                                i += 2
                                break
                            i += 2
                            continue
                        if c == '"':
                            i += 1
                            break
                        if c == "\n":
                            out.append("\n")
                        i += 1
                else:  # '$|'
                    while i < n and text[i] != "\n":
                        if text[i] == "\\" and i + 1 < n:
                            if text[i + 1] == "{":
                                interp_stack.append(("$|", 0))
                                out.append(" ")
                                i += 2
                                break
                            i += 2
                            continue
                        i += 1
                continue
            else:
                interp_stack[-1] = (kind, depth - 1)
                out.append(ch)
                i += 1
                continue
        # Line comment //
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] != "\n":
                i += 1
            continue
        # Raw multiline string #|...
        if ch == "#" and i + 1 < n and text[i + 1] == "|":
            out.append(" ")
            i += 2
            while i < n and text[i] != "\n":
                i += 1
            continue
        # Interpolated multiline string $|...
        if ch == "$" and i + 1 < n and text[i + 1] == "|":
            out.append(" ")
            i += 2
            while i < n and text[i] != "\n":
                if text[i] == "\\" and i + 1 < n:
                    if text[i + 1] == "{":
                        interp_stack.append(("$|", 0))
                        out.append(" ")
                        i += 2
                        break
                    i += 2
                    continue
                i += 1
            continue
        # Char literal '...'
        if ch == "'":
            out.append(" ")
            i += 1
            while i < n:
                if text[i] == "\\" and i + 1 < n:
                    i += 2
                    continue
                if text[i] == "'":
                    i += 1
                    break
                if text[i] == "\n":
                    out.append("\n")
                    break
                i += 1
            continue
        # String literal "..."
        if ch == '"':
            out.append(" ")
            i += 1
            while i < n:
                c = text[i]
                if c == "\\" and i + 1 < n:
                    if text[i + 1] == "{":
                        interp_stack.append(('"', 0))
                        out.append(" ")
                        i += 2
                        break
                    i += 2
                    continue
                if c == '"':
                    i += 1
                    break
                if c == "\n":
                    out.append("\n")
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)

base_prod_files = sorted(
    p for p in pathlib.Path("base").rglob("*.mbt")
    if not p.name.endswith("_test.mbt") and not p.name.endswith("_wbtest.mbt")
)
if not base_prod_files:
    sys.exit("base/ has no production .mbt files")
for p in base_prod_files:
    code = strip_mbt_code(p.read_text(encoding="utf-8"))
    m = re.search(r"\b(Runtime|request_scroll)\b", code)
    if m:
        sys.exit(f"FORBIDDEN identifier '{m.group(1)}' in {p} (base/ must be pure controlled primitives)")

print("Package guardrails PASS:", {
    "web_preview": sorted(wp_imports),
    "base": sorted(base_imports),
    "headless": sorted(headless_imports),
    "signal": sorted(signal_imports),
    "runtime_abi": sorted(runtime_abi_imports),
    "host_protocol": sorted(host_protocol_imports),
    "task": sorted(task_imports),
    "base_prod_files": len(base_prod_files),
})

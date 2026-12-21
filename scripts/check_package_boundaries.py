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

def extract_imports(
    path: str,
    *,
    test_only: tuple[str, ...] = (),
    wbtest_only: tuple[str, ...] = (),
    production: bool = False,
) -> set[str]:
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
                    if production and re.match(r'\s*for\s+"(test|wbtest)"', cleaned[j:]):
                        block.clear()
                    if re.match(r'\s*for\s+"test"', cleaned[j:]):
                        block.difference_update(test_only)
                    if re.match(r'\s*for\s+"wbtest"', cleaned[j:]):
                        block.difference_update(wbtest_only)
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
signal_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine", "z23cc/nativebit/host"}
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

# The shared Signal desktop loop: the frontend, its bundle ABI and the host protocol only.
signal_host_imports = extract_imports(
    "signal_host/moon.pkg", wbtest_only=("z23cc/nativebit/signal_work",)
)
signal_host_allowed = {
    "z23cc/nativebit",
    "z23cc/nativebit/engine",
    "z23cc/nativebit/host",
    "z23cc/nativebit/signal",
    "z23cc/nativebit/runtime_abi",
}
if not signal_host_imports or (signal_host_imports - signal_host_allowed):
    sys.exit(f"signal_host/moon.pkg imports {sorted(signal_host_imports)} violate whitelist {sorted(signal_host_allowed)}")

# The Signal path never reaches the Elm runtime: no package these roots import in production,
# directly or transitively, may be `element`.
MODULE = "z23cc/nativebit"
ELEMENT = f"{MODULE}/element"
web_core_imports = extract_imports("platform/web_core/moon.pkg")
web_core_allowed = {MODULE, f"{MODULE}/engine", f"{MODULE}/host"}
if web_core_imports - web_core_allowed:
    sys.exit(f"platform/web_core/moon.pkg has unexpected imports: {sorted(web_core_imports - web_core_allowed)}")

SIGNAL_ROOTS = (
    "signal_work",
    "signal_host",
    "signal_desktop",
    "signal_persist",
    "signal_inspector",
    "signal_replay",
    "platform/web_core",
    "platform/web_signal",
    "examples/web_workbench",
    "platform/windows/core",
    "platform/windows/signal",
    "examples/signal_min",
    "examples/signal_min_win",
    "examples/peers_app",
    "examples/peers_win",
    "dock/layout",
    "dock/signal",
    "workspace",
    "platform/macos/workspace_store",
    "widgets",
    "examples/gallery_app",
    "examples/logviewer_app",
    "examples/explorer_app",
    "examples/workbench_app",
    "examples/workbench_win",
    "examples/web_probe",
    "examples/web_probe/browser",
    "examples/ios_probe",
    "examples/android_spike",
)
for root in SIGNAL_ROOTS:
    parents: dict[str, str | None] = {root: None}
    queue = [root]
    while queue:
        rel = queue.pop()
        for imp in sorted(extract_imports(f"{rel}/moon.pkg", production=True)):
            if imp == ELEMENT:
                chain = [rel]
                while (parent := parents[chain[-1]]) is not None:
                    chain.append(parent)
                sys.exit(f"Signal root {root} reaches element: {' <- '.join(['element', *chain])}")
            if imp == MODULE or not imp.startswith(f"{MODULE}/"):
                continue
            dep = imp.removeprefix(f"{MODULE}/")
            if dep not in parents and (pathlib.Path(dep) / "moon.pkg").is_file():
                parents[dep] = rel
                queue.append(dep)

# macOS still shares a package with its Elm host.
if ELEMENT in extract_imports("examples/workbench/moon.pkg"):
    sys.exit("examples/workbench/moon.pkg imports element")

dock_imports = extract_imports("dock/signal/moon.pkg")
dock_allowed = {MODULE, f"{MODULE}/engine", f"{MODULE}/signal", f"{MODULE}/widgets", f"{MODULE}/dock/layout"}
if dock_imports - dock_allowed:
    sys.exit(f"dock/signal/moon.pkg imports {sorted(dock_imports)} violate whitelist {sorted(dock_allowed)}")

host_imports = extract_imports("host/moon.pkg")
host_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine"}
if host_imports - host_allowed:
    sys.exit(f"host/moon.pkg imports {sorted(host_imports)} violate whitelist {sorted(host_allowed)}")

# The file dialog wire codec: the host types plus UTF-8, nothing else.
dialog_codec_imports = extract_imports("host/dialog_codec/moon.pkg")
dialog_codec_allowed = {"z23cc/nativebit/host", "moonbitlang/core/encoding/utf8"}
if not dialog_codec_imports or (dialog_codec_imports - dialog_codec_allowed):
    sys.exit(f"host/dialog_codec/moon.pkg imports {sorted(dialog_codec_imports)} violate whitelist {sorted(dialog_codec_allowed)}")

# The native menu wire codec: engine modifier constants plus UTF-8, nothing else.
menu_codec_imports = extract_imports("host/menu_codec/moon.pkg")
menu_codec_allowed = {"z23cc/nativebit/engine", "moonbitlang/core/encoding/utf8"}
if not menu_codec_imports or (menu_codec_imports - menu_codec_allowed):
    sys.exit(f"host/menu_codec/moon.pkg imports {sorted(menu_codec_imports)} violate whitelist {sorted(menu_codec_allowed)}")

task_imports = extract_imports("task/moon.pkg")
if task_imports:
    sys.exit(f"task/moon.pkg must have no imports, found {sorted(task_imports)}")

for path in ("base/moon.pkg", "headless/moon.pkg", "signal/moon.pkg", "signal_work/moon.pkg", "runtime_abi/moon.pkg",
             "signal_host/moon.pkg", "signal_desktop/moon.pkg", "signal_persist/moon.pkg", "signal_inspector/moon.pkg",
             "signal_replay/moon.pkg", "examples/signal_min/moon.pkg", "host/moon.pkg",
             "host/dialog_codec/moon.pkg", "host/menu_codec/moon.pkg", "task/moon.pkg"):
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
    "signal_host": sorted(signal_host_imports),
    "element_free_signal_roots": list(SIGNAL_ROOTS),
    "host": sorted(host_imports),
    "host/dialog_codec": sorted(dialog_codec_imports),
    "host/menu_codec": sorted(menu_codec_imports),
    "task": sorted(task_imports),
    "base_prod_files": len(base_prod_files),
})

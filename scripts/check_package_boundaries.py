#!/usr/bin/env python3
import os, pathlib, re, sys

from check_core_semantic_purity import PURE_PACKAGES
from repo_layout import LOCAL_DEPS, MODULES, SDK, source_root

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
    wbtest_only: tuple[str, ...] = (),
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

# The fine-grained frontend uses the retained kernel and shared host protocol.
signal_imports = extract_imports("packages/nativebit/signal/moon.pkg")
signal_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine", "z23cc/nativebit/host"}
if not signal_imports or (signal_imports - signal_allowed):
    sys.exit(f"packages/nativebit/signal/moon.pkg imports {sorted(signal_imports)} violate whitelist {sorted(signal_allowed)}")

# The Step B host ABI adds only the reactive frontend and JSON on top of that.
runtime_abi_imports = extract_imports("packages/nativebit/runtime_abi/moon.pkg")
runtime_abi_allowed = {
    "z23cc/nativebit",
    "z23cc/nativebit/engine",
    "z23cc/nativebit/signal",
    "moonbitlang/core/json",
}
if not runtime_abi_imports or (runtime_abi_imports - runtime_abi_allowed):
    sys.exit(f"packages/nativebit/runtime_abi/moon.pkg imports {sorted(runtime_abi_imports)} violate whitelist {sorted(runtime_abi_allowed)}")

# The shared Signal desktop loop: the frontend, its bundle ABI and the host protocol only.
signal_host_imports = extract_imports(
    "packages/nativebit/signal_host/moon.pkg", wbtest_only=("z23cc/nativebit/signal_work",)
)
signal_host_allowed = {
    "z23cc/nativebit",
    "z23cc/nativebit/engine",
    "z23cc/nativebit/host",
    "z23cc/nativebit/signal",
    "z23cc/nativebit/runtime_abi",
}
if not signal_host_imports or (signal_host_imports - signal_host_allowed):
    sys.exit(f"packages/nativebit/signal_host/moon.pkg imports {sorted(signal_host_imports)} violate whitelist {sorted(signal_host_allowed)}")

MODULE = "z23cc/nativebit"
# Check test imports too. A retired package may not be restored as a test dependency.
retired = {
    f"{MODULE}/{name}" for name in (
        "element", "base", "headless", "editor", "dock", "platform/desktop",
        "platform/windows", "platform/web",
    )
}
# Keep the checkout graph explicit, including dependencies used only by tests.
members = {("." if root == SDK else root): root for root in MODULES}
workspace = strip_comments_preserve_strings(pathlib.Path("moon.work").read_text(encoding="utf-8"))
if set(re.findall(r'"([^"]+)"', workspace)) != set(members):
    sys.exit("moon.work members differ from scripts/repo_layout.py")
local_imports = {}
for member, source in members.items():
    path = pathlib.Path(member) / "moon.mod"
    text = strip_comments_preserve_strings(path.read_text(encoding="utf-8"))
    name = re.search(r'(?m)^name\s*=\s*"([^"]+)"', text)
    source_dir = re.search(r'(?m)^source\s*=\s*"([^"]+)"', text)
    actual_root = path.parent / (source_dir[1] if source_dir else ".")
    if not name or name[1] != MODULES[source] or actual_root.as_posix() != source:
        sys.exit(f"{path} has unexpected module name or source directory")
    declared = {dep.split("@")[0] for dep in extract_imports(str(path))}
    local = declared.intersection(MODULES.values())
    allowed = {MODULES[dep] for dep in LOCAL_DEPS[source]}
    local_imports[source] = allowed | {MODULES[source]}
    if local != allowed:
        sys.exit(f"{path} local dependencies {sorted(local)} differ from {sorted(allowed)}")

for root, dirs, files in os.walk("."):
    dirs[:] = [d for d in dirs if not d.startswith(".") and d not in {"_build", "node_modules"}]
    for name in {"moon.pkg", "moon.pkg.in"}.intersection(files):
        manifest = pathlib.Path(root) / name
        imports = extract_imports(str(manifest))
        if name == "moon.pkg":
            allowed = local_imports[source_root(manifest.parent)]
            unexpected = {
                module for module in MODULES.values() if module not in allowed
                and any(imp == module or imp.startswith(module + "/") for imp in imports)
            }
            if unexpected:
                sys.exit(f"{manifest} imports forbidden modules {sorted(unexpected)}")
        forbidden = imports & retired
        if forbidden:
            sys.exit(f"{manifest} imports retired packages {sorted(forbidden)}")

web_core_imports = extract_imports("packages/nativebit/platform/web_core/moon.pkg")
web_core_allowed = {MODULE, f"{MODULE}/engine", f"{MODULE}/host"}
if web_core_imports - web_core_allowed:
    sys.exit(f"packages/nativebit/platform/web_core/moon.pkg has unexpected imports: {sorted(web_core_imports - web_core_allowed)}")

dock_imports = extract_imports("packages/nativebit/dock/signal/moon.pkg")
dock_allowed = {MODULE, f"{MODULE}/engine", f"{MODULE}/signal", f"{MODULE}/widgets", f"{MODULE}/dock/layout"}
if dock_imports - dock_allowed:
    sys.exit(f"packages/nativebit/dock/signal/moon.pkg imports {sorted(dock_imports)} violate whitelist {sorted(dock_allowed)}")

host_imports = extract_imports("packages/nativebit/host/moon.pkg")
host_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine"}
if host_imports - host_allowed:
    sys.exit(f"packages/nativebit/host/moon.pkg imports {sorted(host_imports)} violate whitelist {sorted(host_allowed)}")

# The file dialog wire codec: the host types plus UTF-8, nothing else.
dialog_codec_imports = extract_imports("packages/nativebit/host/dialog_codec/moon.pkg")
dialog_codec_allowed = {"z23cc/nativebit/host", "moonbitlang/core/encoding/utf8"}
if not dialog_codec_imports or (dialog_codec_imports - dialog_codec_allowed):
    sys.exit(f"packages/nativebit/host/dialog_codec/moon.pkg imports {sorted(dialog_codec_imports)} violate whitelist {sorted(dialog_codec_allowed)}")

# The native menu wire codec: engine modifier constants plus UTF-8, nothing else.
menu_codec_imports = extract_imports("packages/nativebit/host/menu_codec/moon.pkg")
menu_codec_allowed = {"z23cc/nativebit/engine", "moonbitlang/core/encoding/utf8"}
if not menu_codec_imports or (menu_codec_imports - menu_codec_allowed):
    sys.exit(f"packages/nativebit/host/menu_codec/moon.pkg imports {sorted(menu_codec_imports)} violate whitelist {sorted(menu_codec_allowed)}")

task_imports = extract_imports("packages/nativebit/task/moon.pkg")
if task_imports:
    sys.exit(f"packages/nativebit/task/moon.pkg must have no imports, found {sorted(task_imports)}")

for path in ("packages/nativebit/signal/moon.pkg", "packages/nativebit/signal_work/moon.pkg", "packages/nativebit/runtime_abi/moon.pkg",
             "packages/nativebit/signal_host/moon.pkg", "packages/nativebit/signal_desktop/moon.pkg", "packages/nativebit/signal_persist/moon.pkg", "packages/nativebit/signal_inspector/moon.pkg",
             "packages/nativebit/signal_replay/moon.pkg", "examples/signal_min/moon.pkg", "packages/nativebit/host/moon.pkg",
             "packages/nativebit/host/dialog_codec/moon.pkg", "packages/nativebit/host/menu_codec/moon.pkg", "packages/nativebit/task/moon.pkg"):
    cleaned = strip_comments_preserve_strings(pathlib.Path(path).read_text(encoding="utf-8"))
    if re.search(r'(^|[\s{,"])supported_targets([\s":=}]|$)', cleaned):
        sys.exit(f"FORBIDDEN supported_targets restriction in {path} (must compile on all 4 targets)")

for imp in extract_imports("packages/nativebit/engine/moon.pkg"):
    if "json" in imp or imp in retired or "async" in imp:
        sys.exit(f"FORBIDDEN import '{imp}' in packages/nativebit/engine/moon.pkg")

print("Package guardrails PASS:", {
    "web_preview": sorted(wp_imports),
    "signal": sorted(signal_imports),
    "runtime_abi": sorted(runtime_abi_imports),
    "signal_host": sorted(signal_host_imports),
    "host": sorted(host_imports),
    "host/dialog_codec": sorted(dialog_codec_imports),
    "host/menu_codec": sorted(menu_codec_imports),
    "task": sorted(task_imports),
})

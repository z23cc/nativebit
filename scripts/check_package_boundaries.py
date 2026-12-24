#!/usr/bin/env python3
import os, pathlib, re, sys

from check_core_semantic_purity import PURE_PACKAGES
from moon_manifest import extract_imports, strip_comments
from repo_layout import LOCAL_DEPS, MODULES, SDK, package_source, source_root

forbidden_native_keys = ("native-stub", "cc-link-flags", "cc-flags", "stub-cc-flags")
shared = set(PURE_PACKAGES)
for package in (*PURE_PACKAGES, "examples/web_preview"):
    path = pathlib.Path(package) / "moon.pkg"
    cleaned = strip_comments(path.read_text(encoding="utf-8"))
    if package in shared and re.search(r'(^|[\s{,"])supported_targets([\s":=}]|$)', cleaned):
        sys.exit(f"FORBIDDEN supported_targets restriction in {path} (must compile on all 4 targets)")
    for key in forbidden_native_keys:
        if re.search(rf'(^|[\s{{,"]){re.escape(key)}([\s":=}}]|$)', cleaned):
            sys.exit(f"FORBIDDEN native key '{key}' found in {path}")

    # Every local dependency must also run in the four-backend suite.
    for imp in extract_imports(path):
        if imp.startswith("z23cc/nativebit/platform/"):
            sys.exit(f"FORBIDDEN platform import '{imp}' in {path}")
        target = package_source(imp)
        if target is not None and target.as_posix() not in shared:
            sys.exit(f"{path} depends on {target.as_posix()} outside the four-backend package list")

wp_imports = extract_imports("examples/web_preview/moon.pkg")
wp_allowed = {"z23cc/nativebit", "z23cc/nativebit/engine"}
if not wp_imports or (wp_imports - wp_allowed):
    sys.exit(f"examples/web_preview/moon.pkg imports {sorted(wp_imports)} violate whitelist {sorted(wp_allowed)}")

# The fine-grained frontend uses the retained kernel and shared host protocol.
signal_imports = extract_imports("packages/nativebit/signal/moon.pkg")
signal_allowed = {
    "z23cc/nativebit",
    "z23cc/nativebit/effect",
    "z23cc/nativebit/engine",
    "z23cc/nativebit/graphemes",
    "z23cc/nativebit/host",
}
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
workspace = strip_comments(pathlib.Path("moon.work").read_text(encoding="utf-8"))
if set(re.findall(r'"([^"]+)"', workspace)) != set(members):
    sys.exit("moon.work members differ from scripts/repo_layout.py")
versions = {}
manifests = {}
local_imports = {}
for member, source in members.items():
    path = pathlib.Path(member) / "moon.mod"
    text = strip_comments(path.read_text(encoding="utf-8"))
    name = re.search(r'(?m)^name\s*=\s*"([^"]+)"', text)
    source_dir = re.search(r'(?m)^source\s*=\s*"([^"]+)"', text)
    actual_root = path.parent / (source_dir[1] if source_dir else ".")
    if not name or name[1] != MODULES[source] or actual_root.as_posix() != source:
        sys.exit(f"{path} has unexpected module name or source directory")
    version = re.search(r'(?m)^version\s*=\s*"([^"]+)"', text)
    if not version:
        sys.exit(f"{path} missing module version")
    versions[name[1]] = version[1]
    allowed = {MODULES[dep] for dep in LOCAL_DEPS[source]}
    manifests[path] = allowed
    local_imports[source] = allowed | {MODULES[source]}

# moon.work can resolve a local module even when a consumer still names an old release.
manifests[pathlib.Path("templates/counter/moon.mod.in")] = {MODULES[SDK]}
for path, allowed in manifests.items():
    imports = extract_imports(path)
    local = {dep.partition("@")[0] for dep in imports}.intersection(versions)
    if local != allowed:
        sys.exit(f"{path} local dependencies {sorted(local)} differ from {sorted(allowed)}")
    for dep in sorted(imports):
        module = dep.partition("@")[0]
        if module in local and dep != f"{module}@{versions[module]}":
            sys.exit(f"{path} must import {module}@{versions[module]}, found {dep}")

for root, dirs, files in os.walk("."):
    dirs[:] = [d for d in dirs if not d.startswith(".") and d not in {"_build", "node_modules"}]
    for name in {"moon.pkg", "moon.pkg.in"}.intersection(files):
        manifest = pathlib.Path(root) / name
        imports = extract_imports(str(manifest))
        if name == "moon.pkg":
            package = manifest.parent.as_posix()
            if (manifest.parent.is_relative_to(SDK)
                    and not manifest.parent.is_relative_to(SDK + "/platform")
                    and package not in shared):
                sys.exit(f"{package} missing from the four-backend package list")
            allowed = local_imports[source_root(manifest.parent)]
            unexpected = {
                module for module in MODULES.values() if module not in allowed
                and any(imp == module or imp.startswith(module + "/") for imp in imports)
            }
            if unexpected:
                sys.exit(f"{manifest} imports forbidden modules {sorted(unexpected)}")
        # The math font is 107 KB, and the diagrams are a parser and a layout. Only an app that shows
        # them may name these packages.
        for extra in ("math", "diagram"):
            if f"{MODULE}/{extra}" in imports and (
                    manifest.is_relative_to(SDK) or manifest.parent.as_posix() in
                    {"apps/web_workbench", "apps/workbench_app", "examples/web_preview"}):
                sys.exit(f"{manifest} links the {extra} package")
        forbidden = imports & retired
        if forbidden:
            sys.exit(f"{manifest} imports retired packages {sorted(forbidden)}")

web_core_imports = extract_imports("packages/nativebit/platform/web_core/moon.pkg")
web_core_allowed = {MODULE, f"{MODULE}/engine", f"{MODULE}/host"}
if web_core_imports - web_core_allowed:
    sys.exit(f"packages/nativebit/platform/web_core/moon.pkg has unexpected imports: {sorted(web_core_imports - web_core_allowed)}")

# The document model and the character boundaries are about text alone and know nothing of the UI.
for pure in ("markdown", "graphemes"):
    pure_path = f"{SDK}/{pure}/moon.pkg"
    for imp in extract_imports(pure_path):
        if package_source(imp) is not None:
            sys.exit(f"{pure_path} imports unexpected layer {imp}")
richdoc_path = f"{SDK}/richdoc/moon.pkg"
for imp in extract_imports(richdoc_path):
    if package_source(imp) is not None and imp not in {f"{MODULE}/markdown", f"{MODULE}/graphemes"}:
        sys.exit(f"{richdoc_path} imports unexpected layer {imp}")

# An effect is arithmetic. What shows it is Signal's.
for imp in extract_imports(f"{SDK}/effect/moon.pkg"):
    if package_source(imp) is not None and imp != MODULE:
        sys.exit(f"{SDK}/effect/moon.pkg imports unexpected layer {imp}")

for imp in extract_imports(f"{SDK}/wide/moon.pkg"):
    if package_source(imp) is not None and imp not in {MODULE, f"{MODULE}/engine", f"{MODULE}/signal", f"{MODULE}/exr"}:
        sys.exit(f"{SDK}/wide/moon.pkg imports unexpected layer {imp}")

widget_path = f"{SDK}/widgets/moon.pkg"
widget_models = {f"{MODULE}/grammars", f"{MODULE}/diff", f"{MODULE}/terminal"}
for model in widget_models:
    if extract_imports(f"{SDK}/{model.rsplit('/', 1)[1]}/moon.pkg") - {"moonbitlang/core/encoding/utf8"}:
        sys.exit(f"{model} must remain a standalone pure model")
widget_deps = {
    f"{MODULE}/wide",
    f"{MODULE}/pdf",
    MODULE,
    f"{MODULE}/effect",
    f"{MODULE}/engine",
    f"{MODULE}/graphemes",
    f"{MODULE}/signal",
    f"{MODULE}/markdown",
    f"{MODULE}/richdoc",
    f"{MODULE}/codes",
} | widget_models
for imp in extract_imports(widget_path):
    if package_source(imp) is not None and imp not in widget_deps:
        sys.exit(f"{widget_path} imports unexpected layer {imp}")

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

# The HTML formats of the system clipboards: UTF-8, nothing else.
clip_codec_imports = extract_imports("packages/nativebit/host/clip_codec/moon.pkg")
if clip_codec_imports != {"moonbitlang/core/encoding/utf8"}:
    sys.exit(f"packages/nativebit/host/clip_codec/moon.pkg must import only UTF-8, found {sorted(clip_codec_imports)}")

task_imports = extract_imports("packages/nativebit/task/moon.pkg")
if task_imports:
    sys.exit(f"packages/nativebit/task/moon.pkg must have no imports, found {sorted(task_imports)}")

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
    "host/clip_codec": sorted(clip_codec_imports),
    "task": sorted(task_imports),
})

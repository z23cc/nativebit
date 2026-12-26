#!/usr/bin/env python3
"""Build and verify the production wasm-gc workbench in Chrome or Playwright."""
import argparse
import functools
import gzip
import hashlib
import http.server
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import zipfile

from local_server import LocalServer
from repo_layout import package_id

ROOT = Path(__file__).resolve().parents[1]
APP = Path("apps/web_workbench")
JS = Path("platform/web/js")
ESBUILD = Path("bench/web/node_modules/.bin/esbuild")
KIT = Path("_build/dist/NativeBit-web-acceptance.zip")


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT)


def build_wasm():
    run("moon", "build", "--target", "wasm-gc", "--release", "--strip", APP)
    linked = Path("_build/wasm-gc/release/build") / package_id(APP) / "web_workbench.wasm"
    # Keep Moon's cached linker output intact on incremental builds.
    output = Path("_build/dist/web_workbench.wasm")
    (ROOT / output).parent.mkdir(parents=True, exist_ok=True)
    # Closed world: JS sees numbers, strings and functions, never a GC type, so types can be
    # refined and calls resolved. wasm-opt rejects the module if a type does reach the host.
    # GUFA follows values across calls, including the frame hooks reached through GC references.
    run("moon-wasm-opt", linked, "--closed-world", "-Os", "--gufa", "--converge",
        "--enable-gc", "--enable-reference-types", "--enable-multivalue",
        "--enable-bulk-memory", "--enable-sign-ext", "--enable-nontrapping-float-to-int",
        "-o", output)
    return output


def bundle_js():
    if not (ROOT / ESBUILD).exists():
        raise SystemExit("Missing esbuild; run `npm ci --prefix bench/web --ignore-scripts` first.")
    output = Path("_build/dist/app.mjs")
    run(ESBUILD, APP / "app.mjs", "--bundle", "--minify", "--format=esm", "--log-level=warning",
        f"--outfile={output}")
    return output


def budget(files):
    raw = compressed = 0
    print(f"{'asset':66} {'raw':>9} {'gzip':>9}", flush=True)
    for path in files:
        data = (ROOT / path).read_bytes()
        size = len(gzip.compress(data, compresslevel=9, mtime=0))
        print(f"{str(path):66} {len(data):9} {size:9}")
        raw += len(data)
        compressed += size
    print(f"{'total':66} {raw:9} {compressed:9}", flush=True)
    if raw > 600_000 or compressed > 240_000:
        raise SystemExit("Web workbench download budget exceeded")


def package_kit(root: Path, output: Path) -> None:
    # Archive the exact directory served to both engines, with fixed timestamps.
    files = {f"site/{p.relative_to(root).as_posix()}": p for p in root.rglob("*") if p.is_file()}
    files["LICENSE"] = ROOT / "LICENSE"
    files["README.md"] = ROOT / "docs/web-acceptance.md"
    sums = []
    with zipfile.ZipFile(output, "w") as archive:
        for name, source in sorted(files.items()):
            data = source.read_bytes()
            sums.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")
            archive.writestr(zipfile.ZipInfo(name), data, compress_type=zipfile.ZIP_DEFLATED)
        archive.writestr(zipfile.ZipInfo("SHA256SUMS"), "".join(sums))


def browser_test(site, runner, *, package=False):
    with tempfile.TemporaryDirectory(prefix="nativebit-workbench-") as directory:
        root = Path(directory)
        for path, source in site.items():
            dest = root / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / source, dest)
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
        with LocalServer(handler) as server:
            url = f"http://127.0.0.1:{server.server_port}/{APP}/index.html"
            if runner is None:
                print(f"Workbench ready for manual checks (Ctrl+C to stop): {url}", flush=True)
                try:
                    server.serve_forever()
                except KeyboardInterrupt:
                    pass
                return
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                run("node", runner, url)
            finally:
                server.shutdown()
                thread.join()
        if package:
            package_kit(root, ROOT / KIT)
            print(f"Web acceptance kit: {KIT}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-js-only", action="store_true")
    mode.add_argument("--cross-browser", action="store_true",
                      help="Run the pinned Chromium and WebKit checks from bench/web")
    mode.add_argument("--package", action="store_true",
                      help="Do the same, then package the tested site for Safari checks")
    mode.add_argument("--serve", action="store_true",
                      help="Serve release assets on localhost for Safari, IME and screen reader checks")
    mode.add_argument("--bench", action="store_true",
                      help="Measure fixed scrolling in foreground Chromium at DPR 1 and 2")
    args = parser.parse_args()
    modules = sorted(path.relative_to(ROOT) for path in (ROOT / JS).glob("*.mjs")
                     if not path.name.startswith("test_"))
    modules.append(APP / "app.mjs")
    for path in [*modules, APP / "e2e_chrome.mjs"]:
        run("node", "--check", path)
    run("node", JS / "test_web_js_unit.mjs")
    run("node", "--test", JS / "test_pictures.mjs")
    if args.check_js_only:
        return
    site = {
        APP / "web_workbench.wasm": build_wasm(),
        APP / "app.mjs": bundle_js(),
        APP / "index.html": APP / "index.html",
    }
    budget(site.values())
    run("moon", "test", "packages/nativebit/platform/web_core", "packages/nativebit/platform/web_signal", "--target", "wasm-gc")
    if args.bench or args.serve:
        browser_test(site, None if args.serve else "bench/web/scroll.mjs")
        return
    runner = APP / "e2e_chrome.mjs"
    if args.cross_browser or args.package:
        runner = "bench/web/verify.mjs"
        # render.mjs drives the host modules directly. The page itself loads only the bundle.
        site.update((path, path) for path in modules if path.parent == JS)
        for adapter in ("box_effects.mjs", "effects.mjs"):
            path = JS.parent / adapter
            site[path] = path
    browser_test(site, runner, package=args.package)
    print("WEB_WORKBENCH_GATE_PASS")


if __name__ == "__main__":
    main()

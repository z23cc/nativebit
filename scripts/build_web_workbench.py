#!/usr/bin/env python3
"""Build the production wasm-gc workbench and exercise the shipped modules in Chrome."""
import argparse
import functools
import gzip
import http.server
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
APP = Path("examples/web_workbench")
JS = Path("platform/web/js")


def run(*args):
    subprocess.run(args, check=True, cwd=ROOT)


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
    if raw > 600_000 or compressed > 225_000:
        raise SystemExit("Web workbench download budget exceeded")


def chrome_test(wasm, modules):
    with tempfile.TemporaryDirectory(prefix="nativebit-workbench-") as directory:
        root = Path(directory)
        for path in [*modules, APP / "index.html"]:
            dest = root / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / path, dest)
        shutil.copyfile(ROOT / wasm, root / APP / "web_workbench.wasm")
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=directory)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            thread = threading.Thread(target=server.serve_forever)
            thread.start()
            try:
                run("node", APP / "e2e_chrome.mjs",
                    f"http://127.0.0.1:{server.server_port}/{APP}/index.html")
            finally:
                server.shutdown()
                thread.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-js-only", action="store_true")
    args = parser.parse_args()
    modules = sorted(path.relative_to(ROOT) for path in (ROOT / JS).glob("*.mjs"))
    modules.append(APP / "app.mjs")
    for path in [*modules, APP / "e2e_chrome.mjs"]:
        run("node", "--check", path)
    run("node", JS / "test_web_js_unit.mjs")
    if args.check_js_only:
        budget(modules)
        return
    run("moon", "build", "--target", "wasm-gc", "--release", "--strip", APP)
    wasm = Path("_build/wasm-gc/release/build") / APP / "web_workbench.wasm"
    budget([wasm, *modules])
    run("moon", "test", "platform/web", "--target", "wasm-gc")
    chrome_test(wasm, modules)
    print("WEB_WORKBENCH_GATE_PASS")


if __name__ == "__main__":
    main()

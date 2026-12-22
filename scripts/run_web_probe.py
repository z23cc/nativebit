#!/usr/bin/env python3
"""Build and run the NativeBit Phase 4 Web probes with Node and headless Chrome."""

import functools
import http.server
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading

from repo_layout import package_id

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / "experiments/web_probe"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True, timeout=180)


def artifact(target, package=PROBE):
    run("moon", "build", "--target", target, "--release", "--strip", package.relative_to(ROOT))
    return ROOT / f"_build/{target}/release/build" / package_id(package.relative_to(ROOT)) / f"{package.name}.wasm"


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *_args):
        pass


def serve_fixture(browser_wasm, chrome):
    with tempfile.TemporaryDirectory(prefix="nativebit-web-probe-") as directory:
        for name in ("probe.html", "font_probe.mjs"):
            shutil.copy2(PROBE / name, directory)
        shutil.copy2(browser_wasm, directory)
        handler = functools.partial(QuietHandler, directory=directory)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            worker = threading.Thread(target=server.serve_forever)
            worker.start()
            try:
                url = f"http://127.0.0.1:{server.server_port}/probe.html"
                run("node", PROBE / "chromium_probe.mjs", chrome, url)
            finally:
                server.shutdown()
                worker.join()


def main():
    chrome = Path(os.environ.get("CHROME_PATH", CHROME))
    if not chrome.is_file():
        raise SystemExit(f"Chrome executable unavailable at {chrome}. Set CHROME_PATH.")
    gc = artifact("wasm-gc")
    linear = artifact("wasm")
    browser = artifact("wasm-gc", PROBE / "browser")
    run("node", PROBE / "packet_bench.mjs", gc, linear)
    serve_fixture(browser, chrome)


if __name__ == "__main__":
    main()

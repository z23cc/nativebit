"""Stage a real Wasm app, then open it in the pinned headless engines."""
from pathlib import Path
import functools
import os
import sys
import shutil
import subprocess
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

from local_server import LocalServer, SiteHandler
from dev_nativebit import WebPreview
import nativebit

ROOT = nativebit.SDK
PROBE = ROOT / "tests/history_web"


class Quiet(SiteHandler):
    def log_message(self, format, *args):
        pass


class HistoryTests(unittest.TestCase):
    def start(self, server):
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        return f"http://127.0.0.1:{server.server_port}"

    def test_history(self):
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp) / "Order"
            site = Path(tmp) / "site"
            nativebit.new(project, "counter")
            subprocess.run(["moon", "build", "--target", "wasm-gc", "--release", "--strip", "tests/history_web"],
                           cwd=ROOT, check=True)
            wasm = ROOT / "_build/wasm-gc/release/build/z23cc/nativebit_tests/history_web/history_web.wasm"
            web = project / "web"
            pristine = web.joinpath("index.html").read_bytes()
            unused = site.with_name("unused")
            nativebit.stage_web(unused, project, wasm)
            self.assertEqual(pristine, (unused / "index.html").read_bytes())
            self.assertFalse((unused / "js/history.mjs").exists())
            shutil.copyfile(PROBE / "app.mjs", web / "app.mjs")
            html = ('<!DOCTYPE html><html><head><meta charset="utf-8"><link rel="icon" href="data:,">'
                    '</head><body><canvas></canvas><button>Edit</button><script type="module" src="./app.mjs"></script>')
            (web / "index.html").write_text(html, encoding="utf-8")
            plain = site.with_name("plain")
            nativebit.stage_web(plain, project, wasm)
            self.assertIn('<base href="/">', (plain / "index.html").read_text())
            (web / "index.html").write_text(html.replace("<head>", '<head><base href="/app/">'), encoding="utf-8")
            nativebit.stage_web(site, project, wasm)
            self.assertEqual((site / "index.html").read_text().count("<base "), 1)
            for directory in (plain, site):
                shutil.copyfile(ROOT / "apps/catalog/fonts/Regular.ttf", directory / "regular.ttf")
                (directory / "away.html").write_text("<!doctype html><title>Away</title>")
                (directory / "control.html").write_text('<script>onpageshow=e=>window.restored=e.persisted</script>')
            def url(directory):
                return self.start(LocalServer(functools.partial(Quiet, directory=str(directory))))
            sub, root = url(site), url(plain)
            dev = WebPreview(site)
            dev.publish()
            for origin in (sub, self.start(dev)):
                def get(path):
                    req = urllib.request.Request(origin + "/app/" + path, headers={"Accept": "text/html"})
                    return urllib.request.urlopen(req, timeout=5).read()
                self.assertIn(b'<base href="/app/">', get("orders/42"))
                self.assertTrue(get("web.wasm").startswith(b"\x00asm"))
                for name in ["missing.mjs", "bad.wasm", "missing.ttf", "js/gone"]:
                    with self.assertRaises(urllib.error.HTTPError) as err:
                        get(name)
                    self.assertEqual(err.exception.code, 404)
                    err.exception.close()
            subprocess.run(["node", "bench/web/verify_history.mjs", sub, root], cwd=ROOT,
                           timeout=125, check=True)
            if sys.platform == "darwin" and os.environ.get("NATIVEBIT_BROWSER", "webkit") == "webkit":
                subprocess.run(["swift", PROBE / "cache.swift", sub], timeout=60, check=True)


if __name__ == "__main__":
    unittest.main()

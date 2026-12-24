#!/usr/bin/env python3
"""The counter template under `nativebit dev --target web` keeps its count
across the reload that follows a source edit (sessionStorage state), driven
in headless Chrome through the page's accessibility mirror."""

import json
import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def shutil_which(name):
    import shutil

    return shutil.which(name)


CHROME_CANDIDATES = (
    os.environ.get("CHROME_PATH"),
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    shutil_which("google-chrome"),
    shutil_which("chromium"),
    shutil_which("chromium-browser"),
)


DRIVER = """
import { existsSync } from "node:fs";
import { withChromePage } from %s;

const [chrome, url, flag] = process.argv.slice(2);
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

await withChromePage(chrome, async (call) => {
  await call("Page.enable");
  await call("Runtime.enable");
  await call("Page.navigate", { url });
  const evaluate = async (expression) => {
    const { result, exceptionDetails } = await call("Runtime.evaluate", {
      expression, awaitPromise: true, returnByValue: true,
    });
    if (exceptionDetails) throw new Error(exceptionDetails.exception?.description);
    return result.value;
  };
  const mirror = () => evaluate("document.querySelector('#mirror')?.innerHTML ?? ''");
  const until = async (what, test, timeout = 60000) => {
    const start = Date.now();
    for (;;) {
      if (await test()) return;
      if (Date.now() - start > timeout) throw new Error("timed out waiting for " + what);
      await sleep(200);
    }
  };
  await until("the counter at zero", async () => (await mirror()).includes("Clicks: 0"));
  const box = await evaluate(`(() => {
    const r = document.querySelector('#app').getBoundingClientRect();
    return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
  })()`);
  await call("Input.dispatchMouseEvent", { type: "mousePressed", x: box.x, y: box.y, button: "left", clickCount: 1 });
  await call("Input.dispatchMouseEvent", { type: "mouseReleased", x: box.x, y: box.y, button: "left", clickCount: 1 });
  await until("the counter at one", async () => (await mirror()).includes("Clicks: 1"));
  await evaluate("window.__probeMark = 1");
  console.log("CLICKED");
  await until("the edit flag", () => existsSync(flag), 30000);
  await sleep(800);
  await until("the reload", async () => (await evaluate("window.__probeMark")) === undefined);
  await until("the kept count", async () => (await mirror()).includes("Clicks: 1"));
  console.log("DEV_STATE_PASS");
}, 90_000);
"""


class DevStateTests(unittest.TestCase):
    def test_counter_keeps_its_count_across_a_dev_edit(self):
        chrome = next((c for c in CHROME_CANDIDATES if c and Path(c).exists()), None)
        if chrome is None:
            self.skipTest("no Chrome executable")
        with tempfile.TemporaryDirectory(prefix="nativebit-dev-state-") as tmp:
            root = Path(tmp)
            project = root / "Counter"
            new = subprocess.run(
                [sys.executable, "-B", str(ROOT / "scripts/nativebit.py"), "new", str(project),
                 "--template", "counter"],
                capture_output=True, text=True, timeout=300)
            self.assertEqual(new.returncode, 0, new.stdout + new.stderr)
            driver = root / "drive.mjs"
            driver.write_text(
                DRIVER % json.dumps(str(ROOT / "scripts/chrome_page.mjs")), encoding="utf-8")
            flag = root / "edited"
            log = (root / "dev.log").open("w", encoding="utf-8")
            dev = subprocess.Popen(
                [sys.executable, "-B", str(ROOT / "scripts/nativebit.py"), "dev", str(project),
                 "--target", "web"],
                stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
            node = None
            try:
                url = None
                deadline = time.time() + 240
                while time.time() < deadline:
                    log.flush()
                    match = re.search(r"http://127\.0\.0\.1:\d+/",
                                      (root / "dev.log").read_text(encoding="utf-8"))
                    if match:
                        url = match.group()
                        break
                    if dev.poll() is not None:
                        break
                    time.sleep(0.25)
                self.assertIsNotNone(url, (root / "dev.log").read_text(encoding="utf-8"))
                node = subprocess.Popen(
                    ["node", str(driver), chrome, url, str(flag)],
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
                assert node.stdout is not None
                seen = []
                while not seen or seen[-1].strip() != "CLICKED":
                    line = node.stdout.readline()
                    if line == "":
                        self.fail("driver ended before the click:\n" + "".join(seen))
                    seen.append(line)
                # The bridge writes within 500 ms of the click's frame; give
                # it a second, then edit a source file and let dev rebuild.
                time.sleep(1.0)
                source = project / "app/counter.mbt"
                source.write_text(source.read_text(encoding="utf-8") + "\n// dev-state edit\n",
                                  encoding="utf-8")
                flag.touch()
                rest = node.stdout.read()
                node.wait(timeout=180)
                self.assertEqual(node.returncode, 0, rest)
                self.assertIn("DEV_STATE_PASS", rest)
            finally:
                if node is not None and node.poll() is None:
                    node.kill()
                if dev.poll() is None:
                    os.killpg(dev.pid, 9)


if __name__ == "__main__":
    unittest.main()

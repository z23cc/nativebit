"""Build twice outside the checkout, then compare static and live Web frames."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import package_app

ROOT = Path(__file__).resolve().parents[1]
CLI = [sys.executable, "-B", ROOT / "scripts/nativebit.py"]


class FirstFrameTests(unittest.TestCase):
    def test_options(self):
        with patch.dict(os.environ, NATIVEBIT_CHROMIUM="/missing/browser"):
            for value in ("390", "-1x42", "", "9000x10", "0x0", "20x20,20x22"):
                with self.assertRaisesRegex(ValueError, "first-frame"):
                    package_app.first_frame_options(value)
            with self.assertRaisesRegex(ValueError, "NATIVEBIT_CHROMIUM"):
                package_app.first_frame_options("20x20")

    def test_browser_that_exits(self):
        with tempfile.TemporaryDirectory() as folder:
            site = Path(folder)
            (site / "js").mkdir()
            (site / "js/nb_web_host.mjs").touch()
            (site / "index.html").write_text("<head></head><canvas></canvas>")
            browser = site / "browser"
            browser.write_text("#!/bin/sh\necho No usable sandbox >&2\nexit 1\n")
            browser.chmod(0o755)
            result = subprocess.run(["node", ROOT / "scripts/first_frame.mjs", browser, site, "[[20,20]]"],
                                    text=True, capture_output=True, timeout=30)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("exited during capture\nNo usable sandbox", result.stderr)

    def test_package(self):
        with tempfile.TemporaryDirectory() as folder:
            dest = Path(folder)
            project = dest / "Article"
            subprocess.run([*CLI, "new", project], cwd=dest, check=True)
            app = project / "app/counter.mbt"
            source = app.read_text().replace(
                "let mint = @nb.Color::rgb(116, 241, 203)",
                "let mint = if dark() { @nb.Color::rgb(116,241,203) } else { @nb.Color::rgb(16,92,83) }",
            )
            source = source.replace("bg: ink,", "bg: if dark() { ink } else { @nb.Color::rgb(255,255,255) },")
            source = source.replace("driver.set_ax_hidden(node, true) |> ignore", """
    if key == 3UL { driver.set_ax_role(node, Some(Heading(2))) |> ignore }
    if key == 5UL {
      driver.set_ax_role(node, Some(Link)) |> ignore
      driver.set_ax_label(node, "https://example.org/guide") |> ignore
    }""")
            source = source.replace('Some(Button)', 'Some(Group)').replace('"CLICKS"', '"LAKE <Guide> & Trail"')
            source = source.replace('"Click to add one", 15.0, @nb.Color::rgb(209, 229, 232)', '"Read the guide", 15.0, mint')
            app.write_text(source + '\n///|\nfn dark() -> Bool = "host" "dark"\n')
            assets = project / "art"
            assets.mkdir()
            (assets / "ui.woff").write_bytes((ROOT / "apps/catalog/fonts/Regular.woff").read_bytes())
            (project / "nativebit.json").write_text('{"format":1,"assets":"art"}')
            entry = project / "web/app.mjs"
            setup = 'setup: page => connectStore(page, "nativebit-dev-state", { devOnly: true }),'
            script = entry.read_text()
            self.assertIn(setup, script)
            entry.write_text(script.replace("try {", 'await document.fonts.load("13px Article"); try {').replace(
                setup,
                '''setup(page) {
          page.shaper.setFontFamily(0, "Article");
          const store = connectStore(page, "nativebit-dev-state", { devOnly: true });
          store.imports.dark = () => Number(matchMedia("(prefers-color-scheme:dark)").matches);
          return store;
        },'''))
            html = project / "web/index.html"
            html.write_text(html.read_text().replace("<title>", '<base href="/guide/"><title>').replace("<main>", '<input id="outside" hidden aria-label="Search"><main>')
                            .replace("<style>", "<style> @font-face{font-family:Article;src:url(./assets/ui.woff)} #outside{position:fixed;left:0;top:0;z-index:5;width:4px;height:4px}"))
            pages = []
            for name in ("a", "b"):
                site = dest / name
                subprocess.run([*CLI, "package", project, "--target", "web", "--first-frame",
                                "390x844,960x720", "--out-dir", site], cwd=dest, check=True)
                pages.append((site / "index.html").read_bytes())
            self.assertEqual(*pages)
            self.assertIn(b"&lt;Guide&gt; &amp; Trail", pages[0])
            self.assertNotIn(b' style="', pages[0])
            self.assertIn(b"<h2 ", pages[0])
            self.assertEqual(pages[0].count(b"@font-face"), 1)
            self.assertIn(b"Article", pages[0].split(b"#nb-first", 1)[1])
            self.assertIn(b'href="https://example.org/guide"', pages[0])
            subprocess.run(["node", "bench/web/verify_first_frame.mjs", site], cwd=ROOT, check=True)


if __name__ == "__main__":
    unittest.main()

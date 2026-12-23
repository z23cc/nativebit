"""Run after bash scripts/build_macos_host.sh on macOS arm64 or x64."""

import json
import os
import platform
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


REPO = Path(__file__).resolve().parents[1]
STUDIO_PACKAGE = "z23cc/nativebit_apps/studio"
DEMO_SOURCE = b'fn main {\n  println("Hello, Studio!")\n}\n'
UNRELATED_CONTENT = b"Unrelated file\n"


@unittest.skipUnless(
    sys.platform == "darwin" and platform.machine() in {"arm64", "x86_64"},
    "requires macOS arm64 or x64",
)
class StudioSmokeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        build = subprocess.run(
            ["moon", "build", "--target", "native", "--deny-warn", "--output-json", "apps/studio"],
            cwd=REPO,
            capture_output=True,
            encoding="utf-8",
            timeout=180,
        )
        if build.returncode != 0:
            raise RuntimeError(f"Studio build failed ({build.returncode})\n{build.stdout}\n{build.stderr}")

        artifacts = []
        for line in build.stdout.splitlines():
            item = json.loads(line)
            if (
                item.get("$message_type") == "artifact"
                and item.get("package") == STUDIO_PACKAGE
                and item.get("target_backend") == "native"
            ):
                artifacts.append(item["path"])
        if len(artifacts) != 1:
            raise RuntimeError(f"Expected one native artifact for {STUDIO_PACKAGE}\n{build.stdout}")
        cls.binary = REPO / artifacts[0]
        if not cls.binary.is_file():
            raise RuntimeError(f"Studio build artifact is missing: {cls.binary}")

    def setUp(self):
        project_dir = tempfile.TemporaryDirectory(prefix="studio-project-")
        self.addCleanup(project_dir.cleanup)
        layout_dir = tempfile.TemporaryDirectory(prefix="studio-layout-")
        self.addCleanup(layout_dir.cleanup)

        self.root = Path(project_dir.name).resolve()
        self.layout = Path(layout_dir.name).resolve() / "layout.json"
        self.demo = self.root / "demo.mbt"
        self.demo.write_bytes(DEMO_SOURCE)
        (self.root / "moon.mod").write_text('name = "nativebit/studio_demo"\n', encoding="utf-8")
        (self.root / "moon.pkg").write_text('pkgtype(kind: "executable")\n', encoding="utf-8")
        subprocess.run(["moon", "check", "--target", "native", "--deny-warn"],
                       cwd=self.root, check=True, timeout=30)
        self.unrelated = self.root / "untouched.txt"
        self.unrelated.write_bytes(UNRELATED_CONTENT)

    def run_smoke(self, restored):
        result = subprocess.run(
            [self.binary, "--smoke"],
            cwd=REPO,
            env=dict(
                os.environ,
                NATIVEBIT_STUDIO_ROOT=str(self.root),
                NATIVEBIT_STUDIO_LAYOUT=str(self.layout),
            ),
            capture_output=True,
            encoding="utf-8",
            timeout=30,
        )
        output = f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}"
        self.assertEqual(result.returncode, 0, output)
        expected = f"STUDIO_PASS restored={str(restored).lower()}"
        self.assertIn(expected, result.stdout.splitlines(), output)
        self.assertEqual(self.demo.read_bytes(), DEMO_SOURCE, "demo source changed")
        self.assertEqual(self.unrelated.read_bytes(), UNRELATED_CONTENT, "unrelated file changed")

    def test_saves_and_restores_layout(self):
        self.assertFalse(self.layout.exists())
        self.run_smoke(restored=False)
        self.assertTrue(self.layout.is_file(), "Studio did not save a layout")
        self.assertTrue(self.layout.read_bytes(), "Studio saved an empty layout")
        self.run_smoke(restored=True)

    def test_preserves_malformed_layout(self):
        original = b"{malformed layout\n"
        self.layout.write_bytes(original)
        self.run_smoke(restored=False)
        self.assertEqual(self.layout.read_bytes(), original, "Studio overwrote the malformed layout")


if __name__ == "__main__":
    unittest.main()

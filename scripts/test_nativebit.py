"""Exercise the SDK CLI from a separate consumer directory."""

import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().with_name("nativebit.py")
WORKSPACE = b"members = []\n\n"
PROBE_OK = "NATIVEBIT_PROBE_OK"


class NativeBitTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.cwd = Path(directory.name) / "外部 工作目录"
        self.cwd.mkdir()
        self.project = self.cwd / "Counter 示例"

    def invoke(self, command, *, ok=True):
        workspace = self.project / "moon.work"
        result = subprocess.run(
            [sys.executable, str(CLI), command, self.project.name],
            cwd=self.cwd,
            env={**os.environ, "PYTHONUTF8": "1"},
            check=False,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=180,
        )
        output = result.stdout + result.stderr
        if command != "new":
            self.assertTrue(workspace.is_file(), output)
            self.assertEqual(workspace.read_bytes(), WORKSPACE)
        if ok:
            self.assertEqual(result.returncode, 0, output)
        else:
            self.assertNotEqual(result.returncode, 0, output)
        return result

    def new_project(self):
        self.invoke("new")
        self.assertFalse((self.project / "moon.work").exists())
        (self.project / "moon.work").write_bytes(WORKSPACE)

    def test_new_and_check_from_external_directory(self):
        self.new_project()
        module = (self.project / "moon.mod").read_text(encoding="utf-8")
        self.assertRegex(module, r'(?m)^\s*name\s*=\s*"outside/counter"\s*$')
        subprocess.run(
            [
                sys.executable,
                CLI.with_name("check_core_semantic_purity.py"),
                "--app",
                self.project / "app",
            ],
            cwd=self.cwd,
            check=True,
        )
        interface = self.project / "app" / "pkg.generated.mbti"
        interface.write_bytes(b"// existing interface\n")
        self.invoke("check")
        self.assertEqual(interface.read_bytes(), b"// existing interface\n")

    def test_new_preserves_existing_directory(self):
        self.project.mkdir()
        original = self.project / "original.txt"
        original.write_bytes(b"consumer data")

        self.invoke("new", ok=False)

        self.assertEqual(list(self.project.iterdir()), [original])
        self.assertEqual(original.read_bytes(), b"consumer data")

    def test_new_preserves_dangling_directory_symlink(self):
        target = self.cwd / "missing target"
        try:
            self.project.symlink_to(target.name, target_is_directory=True)
        except OSError as error:
            if sys.platform == "win32" and error.winerror == 1314:
                self.skipTest("Windows did not grant symlink creation permission")
            raise

        self.invoke("new", ok=False)

        self.assertTrue(self.project.is_symlink())
        self.assertEqual(self.project.readlink(), Path(target.name))
        self.assertFalse(target.exists())

    def test_check_rejects_wrong_sdk_version(self):
        self.new_project()
        manifest = self.project / "moon.mod"
        source, replacements = re.subn(
            r'("z23cc/nativebit@\d+\.\d+\.)(\d+)(?=")',
            lambda match: f"{match[1]}{int(match[2]) + 1}",
            manifest.read_text(encoding="utf-8"),
        )
        self.assertEqual(replacements, 1)
        manifest.write_text(source, encoding="utf-8")

        self.invoke("check", ok=False)

    def test_check_rejects_zero_tests(self):
        self.new_project()
        (self.project / "app" / "counter_wbtest.mbt").unlink()

        self.invoke("check", ok=False)
        self.assertFalse((self.project / "app" / "pkg.generated.mbti").exists())

    def test_probe_uses_current_source(self):
        self.new_project()
        if sys.platform != "darwin":
            result = self.invoke("probe", ok=False)
            self.assertNotIn(PROBE_OK, result.stdout)
            return

        result = self.invoke("probe")
        self.assertRegex(result.stdout, rf"\b{PROBE_OK} count=1\b")

        app = self.project / "app" / "counter.mbt"
        source = app.read_text(encoding="utf-8")
        self.assertIn("count + 1", source)
        updated = source.replace("count + 1", "count + 2", 1)
        app.write_text(updated, encoding="utf-8")

        result = self.invoke("probe")
        self.assertRegex(result.stdout, rf"\b{PROBE_OK} count=2\b")

        app.write_text(updated + "\n///|\nfn broken(\n", encoding="utf-8")
        result = self.invoke("probe", ok=False)
        self.assertNotIn(PROBE_OK, result.stdout)

    def test_run_rejects_legacy_project_without_marker(self):
        self.new_project()
        (self.project / "nativebit.json").unlink()

        result = self.invoke("run", ok=False)
        output = result.stdout + result.stderr
        self.assertIn("nativebit.json", output)
        self.assertNotIn(PROBE_OK, output)

    def test_run_rejects_invalid_size(self):
        self.new_project()
        if sys.platform == "darwin":
            entry = self.project / "macos" / "main.mbt"
            source = entry.read_text(encoding="utf-8")
            self.assertEqual(source.count("width=480"), 1)
            entry.write_text(source.replace("width=480", "width=0"), encoding="utf-8")
            expected = "InvalidWindowSize(0, 320)"
        else:
            expected = "run requires macOS"

        result = self.invoke("run", ok=False)
        output = result.stdout + result.stderr
        self.assertIn(expected, output)
        self.assertNotIn("NATIVEBIT_WINDOW_CLOSED", output)


if __name__ == "__main__":
    unittest.main()

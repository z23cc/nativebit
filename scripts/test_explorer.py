"""Exercise the Explorer starter from a separate consumer directory."""

import json
import os
import sys
import unittest
from pathlib import Path

if __package__:
    from . import test_nativebit
else:
    import test_nativebit


class ExplorerTests(unittest.TestCase):
    def setUp(self):
        self.consumer = test_nativebit.NativeBitTests()
        self.addCleanup(self.consumer.doCleanups)
        self.consumer.setUp()
        self.project = self.consumer.cwd / "Explorer 示例"
        self.consumer.project = self.project

    def new_project(self, template="explorer"):
        self.consumer.new_project("--template", template)

    def test_new_generates_explorer(self):
        self.new_project()
        files = {path.relative_to(self.project) for path in self.project.rglob("*") if path.is_file()}
        entries = ("macos/main.mbt", "windows/main.mbt", "web/main.mbt")
        required = (
            "moon.mod",
            "nativebit.json",
            "app/moon.pkg",
            "app/explorer.mbt",
            "app/desktop_files.mbt",
            "app/p65_import_wbtest.mbt",
            "app/p66_files_wbtest.mbt",
            "desktop/moon.pkg",
            "desktop/desktop.mbt",
            "desktop/explorer_file.c",
            "desktop/explorer_prefs.c",
            "desktop/preferences.mbt",
            "desktop/preferences_wbtest.mbt",
            "desktop/session.mbt",
            "desktop/session_wbtest.mbt",
            "macos/moon.pkg",
            "macos/probe.mbt",
            "windows/moon.pkg",
            "windows/probe.mbt",
            "web/moon.pkg",
            "web/index.html",
            "web/app.mjs",
            "web/commands.mbt",
            "web/files.mjs",
            "web/files-worker.mjs",
            "web/files.mbt",
            *entries,
        )
        self.assertEqual({Path(path) for path in required} - files, set())
        self.assertFalse(any(path.suffix == ".mbti" for path in files))
        module = (self.project / "moon.mod").read_text(encoding="utf-8")
        self.assertRegex(module, r'(?m)^\s*name\s*=\s*"outside/explorer"\s*$')
        marker = json.loads((self.project / "nativebit.json").read_text(encoding="utf-8"))
        self.assertEqual(marker, {"format": 1})
        for path in sorted(files):
            self.assertNotIn(b"@@NB_", (self.project / path).read_bytes(), str(path))
        for entry in entries:
            with self.subTest(entry=entry):
                source = (self.project / entry).read_text(encoding="utf-8")
                self.assertRegex(source, r"\bnbax_v4\s*=\s*true\b")
                self.assertNotRegex(source, r"\bnbax_v[23]\s*=\s*true\b")

    def test_desktop_entry_wires_file_inbox_and_session_source(self):
        self.new_project()
        for target in ("macos", "windows"):
            with self.subTest(target=target):
                source = (self.project / target / "main.mbt").read_text(encoding="utf-8")
                self.assertIn("@desktop.start()", source)
                self.assertIn("@host.FileInbox::new()", source)
                self.assertIn("@element.WindowSource::new(", source)
                self.assertRegex(
                    source,
                    r"launch\.events\(\s*state\s*,\s*\(\)\s*=>\s*files\.choose\(\)\s*,"
                    r"\s*\(\)\s*=>\s*files\.take\(\)",
                )
                self.assertRegex(source, r"\bactive\s*=\s*\(\)\s*=>\s*launch\.active\(\)")
                self.assertRegex(source, r"[(,]\s*files(?:~\s*[,)]|\s*=)")
                self.assertRegex(source, r"[(,]\s*source(?:~\s*[,)]|\s*=)")
                self.assertRegex(source, r"(?m)^\s*defer\s+launch\.dispose\(\)")

    def test_check_from_external_directory(self):
        self.new_project()
        self.consumer.invoke("check")

    def test_open_rejects_invalid_invocations(self):
        result = self.consumer.invoke(
            "new", "--template", "explorer", "--open", "文档 示例.txt", ok=False
        )
        self.assert_open_usage_error(result)
        self.assertFalse(self.project.exists())

        self.project.mkdir()
        (self.project / "moon.work").write_bytes(test_nativebit.WORKSPACE)
        too_many_files = [arg for index in range(9) for arg in ("--open", f"file-{index}.txt")]
        for command, args in (
            ("check", ("--open", "file.txt")),
            ("probe", ("--open", "file.txt")),
            ("run", ("--target", "web", "--open", "file.txt")),
            ("run", too_many_files),
        ):
            with self.subTest(command=command, args=args):
                result = self.consumer.invoke(command, *args, ok=False)
                self.assert_open_usage_error(result)

    def assert_open_usage_error(self, result):
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("--open requires desktop run and accepts at most eight files", result.stderr)

    @unittest.skipUnless(sys.platform in {"darwin", "win32"}, "requires a desktop CLI target")
    def test_open_requires_explorer_desktop_entry(self):
        self.new_project("counter")
        eight_files = [arg for index in range(8) for arg in ("--open", f"file-{index}.txt")]
        result = self.consumer.invoke("run", *eight_files, ok=False)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("--open requires the Explorer desktop entry point", result.stderr)

    @unittest.skipUnless(os.environ.get("NATIVEBIT_TEST_WEB") == "1", "set NATIVEBIT_TEST_WEB=1")
    @unittest.skipUnless(os.name == "posix", "Web CLI shutdown test requires POSIX SIGINT")
    def test_web_explorer(self):
        self.new_project()
        private_app_paths = tuple(
            f"app/{path.name}" for path in sorted((self.project / "app").iterdir()) if path.is_file()
        )
        self.consumer.verify_web_project("explorer", private_app_paths)


if __name__ == "__main__":
    unittest.main()

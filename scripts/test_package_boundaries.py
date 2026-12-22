"""Exercise the repository guards against isolated manifest changes."""

from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from moon_manifest import extract_imports, strip_comments

ROOT = Path(__file__).resolve().parents[1]


class PackageBoundaries(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        manifests = subprocess.check_output(
            ["git", "ls-files", "moon.work", "*moon.mod", "*moon.mod.in", "*moon.pkg", "*moon.pkg.in"],
            cwd=ROOT, text=True,
        )
        for path in manifests.splitlines():
            target = self.root / path
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / path, target)

    def check(self, failure=None):
        result = subprocess.run(
            [sys.executable, "-B", ROOT / "scripts/check_package_boundaries.py"],
            cwd=self.root, capture_output=True, text=True,
        )
        if failure is None:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(failure, result.stderr)

    def add_import(self, package, block):
        path = self.root / package / "moon.pkg"
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a", encoding="utf-8") as file:
            file.write(f"\n{block}\n")

    def test_existing_workspace(self):
        self.check()

    def test_workspace_override_cannot_hide_stale_versions(self):
        for source, dependency in (
            ("apps/moon.mod", "z23cc/nativebit"),
            ("bench/moon.mod", "z23cc/nativebit_runtime"),
            ("templates/counter/moon.mod.in", "z23cc/nativebit"),
        ):
            with self.subTest(source=source):
                path = self.root / source
                original = path.read_text(encoding="utf-8")
                changed, count = re.subn(
                    rf'"{re.escape(dependency)}@[^"]+"', f'"{dependency}@999.0.0"', original
                )
                self.assertEqual(count, 1)
                path.write_text(changed, encoding="utf-8")
                try:
                    self.check(f"{source} must import {dependency}@")
                finally:
                    path.write_text(original, encoding="utf-8")

    def test_unlisted_helper_cannot_bridge_to_a_host(self):
        self.add_import("apps/helper", 'import { "z23cc/nativebit/platform/macos", }')
        self.add_import("apps/logviewer_app", 'import { "z23cc/nativebit_apps/helper", }')
        self.check("apps/helper")

    def test_new_shared_sdk_package_needs_four_backend_coverage(self):
        self.add_import("packages/nativebit/extra", 'import { "z23cc/nativebit", }')
        self.check("packages/nativebit/extra")

    def test_shared_package_cannot_opt_out_of_a_backend(self):
        self.add_import("packages/nativebit/widgets", 'supported_targets = "wasm-gc"')
        self.check("supported_targets")

    def test_test_imports_obey_module_boundaries(self):
        self.add_import("packages/nativebit/platform/macos",
                        'import { "z23cc/nativebit_apps/studio", } for "test"')
        self.check("forbidden modules")

    def test_whitebox_exception_does_not_extend_to_production(self):
        self.add_import("packages/nativebit/signal_host",
                        'import { "z23cc/nativebit/signal_work", }')
        self.check("signal_host/moon.pkg")

    def test_widgets_cannot_reach_the_runtime(self):
        self.add_import("packages/nativebit/widgets", 'import { "z23cc/nativebit/runtime_abi", }')
        self.check("widgets/moon.pkg")

    def test_runtime_follows_production_edges_only(self):
        scripts = self.root / "scripts"
        scripts.mkdir()
        for name in ("repo_layout.py", "moon_manifest.py", "check_js_runtime_isolation.py"):
            shutil.copyfile(ROOT / "scripts" / name, scripts / name)
        cmd = [sys.executable, "-B", scripts / "check_js_runtime_isolation.py"]
        self.add_import("apps/peers", 'import { "z23cc/nativebit_apps/helper", }')
        quickjs = 'import { "z23cc/nativebit_runtime/quickjs", }'
        self.add_import("apps/helper", quickjs + ' for "test"')
        result = subprocess.run(cmd, cwd=self.root, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.add_import("apps/helper", quickjs)
        result = subprocess.run(cmd, cwd=self.root, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("apps/helper <- apps/peers", result.stderr)

    def test_quoted_strings_comments_and_aliases(self):
        manifest = self.root / "moon.pkg"
        manifest.write_text(
            r'options(note: "import { \"ignored\" } https://example.com")' + "\n"
            '// import { "ignored" }\n'
            'import { "sdk/base" @base, } // comment\n'
            'import { "sdk/white", } for "wbtest"\n'
            'import { "sdk/black", } for "test"\n',
            encoding="utf-8",
        )
        self.assertIn("https://example.com", strip_comments(manifest.read_text()))
        self.assertEqual(extract_imports(manifest), {"sdk/base", "sdk/white", "sdk/black"})
        self.assertEqual(extract_imports(manifest, production_only=True), {"sdk/base"})
        self.assertEqual(extract_imports(manifest, wbtest_only=("sdk/white",)),
                         {"sdk/base", "sdk/black"})

    def test_unclosed_import_fails_the_check(self):
        manifest = self.root / "moon.pkg"
        manifest.write_text('import { "sdk/base",', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "unterminated"):
            extract_imports(manifest)


if __name__ == "__main__":
    unittest.main()

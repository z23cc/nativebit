"""Check the portable Safari workbench kit without starting a browser."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_web_workbench as build


class WorkbenchKitTests(unittest.TestCase):
    def test_only_staged_files_and_instructions_are_packaged(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stage = root / "staged"
            assets = {
                build.APP / "index.html": b"index",
                build.APP / "web_workbench.wasm": b"optimized",
                build.JS / "host.mjs": b"module",
            }
            for path, data in assets.items():
                (stage / path).parent.mkdir(parents=True, exist_ok=True)
                (stage / path).write_bytes(data)
            (root / "test_runner.mjs").write_bytes(b"not served")
            kit = root / "site.zip"
            build.package_kit(stage, kit)
            original = kit.read_bytes()
            build.package_kit(stage, kit)
            self.assertEqual(kit.read_bytes(), original)
            with zipfile.ZipFile(kit) as archive:
                names = {f"site/{path.as_posix()}" for path in assets} | {"LICENSE", "README.md"}
                self.assertCountEqual(archive.namelist(), [*names, "SHA256SUMS"])
                for path, data in assets.items():
                    self.assertEqual(archive.read(f"site/{path.as_posix()}"), data)
                sums = "".join(f"{hashlib.sha256(archive.read(name)).hexdigest()}  {name}\n"
                               for name in sorted(names))
                self.assertEqual(archive.read("SHA256SUMS").decode(), sums)

    def test_failed_browser_check_never_packages_the_site(self):
        with tempfile.TemporaryDirectory() as tmp:
            wasm = Path(tmp) / "optimized.wasm"
            wasm.write_bytes(b"wasm")
            site = {build.APP / "web_workbench.wasm": wasm,
                    build.APP / "index.html": build.APP / "index.html"}
            with patch.object(build, "run", side_effect=subprocess.CalledProcessError(1, "node")), \
                    patch.object(build, "package_kit") as package:
                with self.assertRaises(subprocess.CalledProcessError):
                    build.browser_test(site, "verify.mjs", package=True)
                package.assert_not_called()


if __name__ == "__main__":
    unittest.main()

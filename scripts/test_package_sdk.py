"""Verify an SDK ZIP and rebuild a consumer from its read-only contents."""

import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
PACKAGER = ROOT / "scripts" / "package_sdk.py"
MANIFEST = "nativebit-sdk.json"
TEMPLATE = "templates/counter/moon.mod.in"
RESOURCE = "templates/counter/app/counter.mbt.in"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def invoke(script, *args, cwd, prefix=()):
    flags = ["-I", "-X", "utf8"] if script.suffix == ".pyz" else ["-B"]
    return subprocess.run(
        [*prefix, sys.executable, *flags, str(script), *args],
        cwd=cwd,
        env={**os.environ, "PYTHONUTF8": "1"},
        capture_output=True,
        encoding="utf-8",
        errors="replace",
        check=False,
        timeout=180,
    )


def snapshot(root):
    return {
        path.relative_to(root): digest(path.read_bytes()) if path.is_file() else None
        for path in root.rglob("*")
    }


class PackageSdkTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        result = invoke(PACKAGER, cwd=ROOT)
        if result.returncode or not result.stdout.strip():
            raise AssertionError(result.stdout + result.stderr)
        cls.built = Path(result.stdout.strip().splitlines()[-1])
        if not cls.built.is_absolute():
            raise AssertionError(f"packager did not print an absolute path: {result.stdout}")
        cls.bundle = Path(directory.name) / cls.built.name
        shutil.copyfile(cls.built, cls.bundle)
        cls.installer = cls.bundle.with_name("install-sdk.pyz")
        shutil.copyfile(cls.built.with_name(cls.installer.name), cls.installer)

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.scratch = Path(directory.name) / "外部 消费"
        self.scratch.mkdir()

    def assert_success(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def variant(self, name, changes):
        folder = self.scratch / name
        folder.mkdir()
        path = folder / self.bundle.name
        with ZipFile(self.bundle) as original, ZipFile(path, "w") as modified:
            for entry in original.infolist():
                data = (
                    changes[entry.filename] if entry.filename in changes else original.read(entry)
                )
                if data is not None:
                    modified.writestr(entry, data)
        return path

    def test_valid_package(self):
        version = re.search(
            r'(?m)^[ \t]*version\s*=\s*"([^"]+)"',
            (ROOT / "moon.mod").read_text(encoding="utf-8"),
        )
        if version is None:
            self.fail("SDK moon.mod has no version")
        self.assertEqual(
            self.built.resolve(),
            ROOT / "_build" / "dist" / f"nativebit-sdk-{version[1]}.zip",
        )
        with ZipFile(self.bundle) as archive:
            manifest = json.loads(archive.read(MANIFEST))
            self.assertEqual(manifest["format"], 1)
            self.assertEqual(manifest["module"], "z23cc/nativebit")
            self.assertEqual(manifest["version"], version[1])
            self.assertCountEqual(manifest["targets"], ["macos", "windows-x64", "web", "linux-x64"])
            entries = [entry for entry in archive.infolist() if not entry.is_dir()]
            names = {entry.filename for entry in entries}
            self.assertEqual(len(entries), len(names))
            self.assertTrue({"LICENSE", "moon.mod", TEMPLATE, RESOURCE}.issubset(names))
            self.assertIn("templates/counter/web/main.mbt.in", names)
            self.assertIn("templates/explorer/web/files.mjs.in", names)
            self.assertIn("templates/explorer/desktop/explorer_file.c.in", names)
            required = {
                *(
                    f"templates/counter/{path}.in"
                    for path in (
                        "macos/moon.pkg", "macos/main.mbt",
                        "windows/moon.pkg", "windows/main.mbt",
                        "web/moon.pkg", "web/main.mbt", "web/app.mjs", "web/index.html",
                    )
                ),
                # The counter template brings its own probes.
                *(f"templates/counter/{leaf}/probe.mbt.in" for leaf in ("macos", "windows")),
                "templates/explorer/desktop/explorer_prefs.c.in",
                "templates/explorer/desktop/preferences.mbt.in",
                "templates/explorer/desktop/preferences_wbtest.mbt.in",
                "templates/explorer/desktop/session.mbt.in",
                "templates/explorer/desktop/session_wbtest.mbt.in",
                "templates/explorer/web/files-worker.mjs.in",
                "templates/explorer/desktop/window.mbt.in",
                "packages/nativebit/signal/app_input.mbt",
                "packages/nativebit/platform/web_signal/entry.mbt",
                "packages/nativebit/platform/web_signal/post.mbt",
                "apps/explorer_app/app.mbt",
                "apps/explorer_app/desktop_files.mbt",
                "apps/explorer_app/import_wbtest.mbt",
                "apps/explorer_app/desktop_wbtest.mbt",
            }
            self.assertEqual(required - names, set())
            hashes = {
                entry.filename: digest(archive.read(entry))
                for entry in entries
                if entry.filename != MANIFEST
            }
            self.assertEqual(manifest["sha256"], hashes)

        before = self.bundle.read_bytes()
        modified_at = self.bundle.stat().st_mtime_ns
        self.assert_success(invoke(PACKAGER, "--verify", str(self.bundle), cwd=self.scratch))
        self.assertEqual(self.bundle.read_bytes(), before)
        self.assertEqual(self.bundle.stat().st_mtime_ns, modified_at)

    def test_verify_rejects_tampered_or_missing_resource(self):
        with ZipFile(self.bundle) as archive:
            resource = archive.read(RESOURCE)
        for name, changed in (("tampered", resource + b"\n// changed\n"), ("missing", None)):
            with self.subTest(name=name):
                path = self.variant(name, {RESOURCE: changed})
                result = invoke(PACKAGER, "--verify", str(path), cwd=self.scratch)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_verify_rejects_template_version_mismatch_with_valid_hash(self):
        with ZipFile(self.bundle) as archive:
            manifest = json.loads(archive.read(MANIFEST))
            template = archive.read(TEMPLATE)
        dependency = f'"{manifest["module"]}@{manifest["version"]}"'.encode()
        self.assertEqual(template.count(dependency), 1)
        other_version = "999.0.0" if manifest["version"] != "999.0.0" else "998.0.0"
        changed = template.replace(dependency, f'"{manifest["module"]}@{other_version}"'.encode())
        manifest["sha256"][TEMPLATE] = digest(changed)
        path = self.variant(
            "wrong-version", {TEMPLATE: changed, MANIFEST: json.dumps(manifest).encode()}
        )

        result = invoke(PACKAGER, "--verify", str(path), cwd=self.scratch)
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_install_relocates_pinned_sdk_and_preserves_lock(self):
        sdk = self.scratch / "SDK"
        cli = sdk / "scripts/nativebit.py"
        project = self.scratch / "Counter"
        lock = project / "nativebit.lock"
        fingerprint = digest(self.bundle.read_bytes())
        result = invoke(self.installer, self.bundle, sdk, "--sha256", fingerprint, cwd=self.scratch)
        self.assert_success(result)
        self.assertIn(fingerprint, result.stdout)
        self.assert_success(invoke(cli, "new", project, cwd=self.scratch))
        self.assert_success(invoke(cli, "pin", project, cwd=self.scratch))
        original = lock.read_bytes()
        restored = self.scratch / "SDK 副本"
        result = invoke(self.installer, self.bundle, restored, "--lock", lock, cwd=self.scratch)
        self.assert_success(result)
        self.assertIn(json.loads(original)["sha256"], result.stdout)
        self.assertEqual(snapshot(restored), snapshot(sdk))
        self.assertEqual(lock.read_bytes(), original)

    def test_install_failure_never_publishes_a_partial_sdk(self):
        damaged = self.variant("damaged", {RESOURCE: b"changed"})
        dest = self.scratch / "SDK"
        lock = self.scratch / "nativebit.lock"
        with ZipFile(self.bundle) as archive:
            manifest = json.loads(archive.read(MANIFEST))
        record = {key: manifest[key] for key in ("format", "module", "version")}
        lock.write_text(json.dumps({**record, "sha256": "0" * 64}), encoding="utf-8")
        for bundle, args, error in (
            (damaged, [], "manifest mismatch"),
            (self.bundle, ["--sha256", "0" * 64], "SHA-256 mismatch"),
            (self.bundle, ["--lock", "absent.lock"], "missing lock"),
            (self.bundle, ["--lock", lock], "snapshot does not match"),
        ):
            with self.subTest(error=error):
                before = snapshot(self.scratch)
                result = invoke(self.installer, bundle, dest, *args, cwd=self.scratch)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(error, result.stderr)
                self.assertEqual(snapshot(self.scratch), before)
        dest.mkdir()
        result = invoke(self.installer, self.bundle, dest, cwd=self.scratch)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("already exists", result.stderr)
        self.assertEqual(list(dest.iterdir()), [])

    def test_rebuild_from_unpacked_read_only_sdk(self):
        prefix = []
        sandbox = shutil.which("sandbox-exec") if sys.platform == "darwin" else None
        if sandbox:
            prefix = [sandbox, "-p", "(version 1)(allow default)(deny network*)"]
        else:
            print("SDK consumer rebuild: offline mode is not enforced", flush=True)

        sdk = self.scratch / "SDK 解包"
        self.assert_success(invoke(self.installer, self.bundle, sdk, cwd=self.scratch, prefix=prefix))
        before = snapshot(sdk)
        for path in [sdk, *sdk.rglob("*")]:
            mode = stat.S_IMODE(path.stat().st_mode)
            self.addCleanup(path.chmod, mode)
            path.chmod(mode & ~0o222)

        cli = sdk / "scripts" / "nativebit.py"
        project = self.scratch / "Counter 示例"
        self.assert_success(invoke(cli, "new", str(project), cwd=self.scratch, prefix=prefix))
        self.assert_success(invoke(cli, "check", str(project), cwd=self.scratch, prefix=prefix))
        if sys.platform == "darwin":
            result = invoke(cli, "probe", str(project), cwd=self.scratch, prefix=prefix)
            self.assert_success(result)
            self.assertRegex(result.stdout, r"\bNATIVEBIT_PROBE_OK count=1\b")

        gallery = self.scratch / "Gallery 示例"
        self.assert_success(
            invoke(
                cli, "new", str(gallery), "--template", "gallery", cwd=self.scratch, prefix=prefix
            )
        )
        app_files = sorted(path for path in (gallery / "app").iterdir() if path.is_file())
        self.assertTrue(app_files)
        for path in app_files:
            self.assertTrue(path.stat().st_mode & stat.S_IWUSR, str(path))
        self.assert_success(invoke(cli, "check", str(gallery), cwd=self.scratch, prefix=prefix))

        logviewer = self.scratch / "LogViewer 示例"
        self.assert_success(
            invoke(
                cli,
                "new",
                str(logviewer),
                "--template",
                "logviewer",
                cwd=self.scratch,
                prefix=prefix,
            )
        )
        self.assert_success(invoke(cli, "check", str(logviewer), cwd=self.scratch, prefix=prefix))
        explorer = self.scratch / "Explorer 示例"
        self.assert_success(
            invoke(cli, "new", str(explorer), "--template", "explorer", cwd=self.scratch, prefix=prefix)
        )
        self.assert_success(invoke(cli, "check", str(explorer), cwd=self.scratch, prefix=prefix))
        site = self.scratch / "Explorer Web"
        self.assert_success(
            invoke(
                sdk / "scripts/package_app.py", str(explorer), "--target", "web",
                "--out-dir", str(site), cwd=self.scratch, prefix=prefix,
            )
        )
        for name in ("files.mjs", "files-worker.mjs"):
            with self.subTest(name=name):
                packaged = site / name
                self.assertTrue(packaged.is_file(), f"missing packaged file: {name}")
                self.assertEqual(packaged.read_bytes(), (explorer / "web" / name).read_bytes())
        self.assertGreater((site / "web.wasm").stat().st_size, 0)
        self.assertEqual(snapshot(sdk), before)


if __name__ == "__main__":
    unittest.main()

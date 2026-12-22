"""Exercise collection without network access or executing any downloaded files."""

import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile, ZipInfo

import collect_preview as preview
import package_sdk

COMMIT = "1" * 40


def zipped(files):
    buffer = io.BytesIO()
    with ZipFile(buffer, "w") as archive:
        for name, data in files.items():
            archive.writestr(ZipInfo(name), data)
    return buffer.getvalue()


def checked(files):
    return {**files, "SHA256SUMS": preview.sums(files)}


class PreviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = Path(__file__).resolve().parents[1]
        cls.sdk = {name: (root / name).read_bytes() for name in
                   package_sdk.REQUIRED | {"scripts/install_sdk.py"}}
        with ZipFile(io.BytesIO(zipped(cls.sdk))) as archive:
            manifest = package_sdk.describe(archive)
        cls.sdk[preview.MANIFEST] = json.dumps(manifest).encode()
        cls.sdk_name = f"nativebit-sdk-{manifest['version']}.zip"
        cls.installer = {name: cls.sdk["scripts/" + name] for name in
                         ("nativebit.py", "package_sdk.py", "sdk_snapshot.py")}
        cls.installer["__main__.py"] = cls.sdk["scripts/install_sdk.py"]

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)
        self.run_metadata = dict(id=72, head_sha=COMMIT, head_branch="main", event="push",
                        path=".github/workflows/stable_check.yml", status="completed",
                        conclusion="success")
        self.source = {self.sdk_name: zipped(self.sdk), "install-sdk.pyz": zipped(self.installer)}
        self.kits = {name: {key: b"fixture" for key in keys} for name, keys in preview.KITS.items()}
        self.kits[preview.MAC]["BUILD.txt"] = f"commit {COMMIT}\n".encode()
        self.items = []
        self.downloads = {}
        self.upload(preview.SOURCE, checked(self.source))
        for name, files in self.kits.items():
            self.upload_kit(name, checked(files))

    def upload(self, name, files):
        data = zipped(files)
        index = (preview.SOURCE, *preview.KITS).index(name)
        item = dict(id=index + 1, name=name, expired=False, digest="sha256:" + preview.digest(data),
                    workflow_run=dict(id=72, head_sha=COMMIT))
        self.items[index:index + 1] = [item]
        self.downloads[f"artifacts/{index + 1}/zip"] = data

    def upload_kit(self, name, files):
        self.upload(name, {name + ".zip": zipped(files)})

    def collect(self):
        replies = {
            "runs/72": json.dumps(self.run_metadata).encode(),
            "runs/72/artifacts?per_page=100": json.dumps({"artifacts": self.items}).encode(),
            **self.downloads,
        }
        with patch.object(preview, "api", side_effect=replies.__getitem__):
            return preview.collect(72, COMMIT, self.out)

    def test_repeatable_collection_keeps_manual_checks_open(self):
        data = self.collect().read_bytes()
        self.assertEqual(data, self.collect().read_bytes())
        files = preview.read_files(data)
        self.assertEqual(files.pop("SHA256SUMS"), preview.sums(files))
        self.assertEqual(files[self.sdk_name], self.source[self.sdk_name])
        report = json.loads(files["preview.json"])
        self.assertEqual(report["commit"], COMMIT)
        self.assertEqual(len(report["artifacts"]), 4)
        self.assertIn("macos-voiceover-ime", report["manual_required"])
        for name, kit in self.kits.items():
            self.assertEqual(preview.read_files(files[name + ".zip"]), checked(kit))

    def test_forms_identify_the_device_kit_not_its_github_wrapper(self):
        files = preview.read_files(self.collect().read_bytes())
        kits = {"windows-x64": preview.WINDOWS, "safari-macos": preview.WEB,
                "safari-ios-ipados": preview.WEB, "macos-voiceover-ime": preview.MAC}
        self.assertEqual(json.loads(files["preview.json"])["manual_required"], list(kits))
        for area, kit in kits.items():
            form = files[f"manual/{area}.md"].decode()
            self.assertIn(COMMIT, form)
            self.assertIn("https://github.com/z23cc/nativebit/actions/runs/72", form)
            self.assertIn(kit + ".zip", form)
            self.assertIn(preview.digest(files[kit + ".zip"]), form)
            self.assertIn("| 结论及异常复现步骤 | 未测 |", form)

    def test_macos_workbench_must_match_the_build_record(self):
        kit = self.kits[preview.MAC]
        kit["NativeBit-Workbench"] = b"workbench"
        self.upload_kit(preview.MAC, checked(kit))
        with self.assertRaisesRegex(ValueError, "unexpected"):
            self.collect()
        kit["BUILD.txt"] += b"workbench NativeBit-Workbench\n"
        self.upload_kit(preview.MAC, checked(kit))
        files = preview.read_files(self.collect().read_bytes())
        self.assertEqual(preview.read_files(files[preview.MAC + ".zip"]), checked(kit))
        del kit["NativeBit-Workbench"]
        self.upload_kit(preview.MAC, checked(kit))
        with self.assertRaisesRegex(ValueError, "missing"):
            self.collect()

    def test_requires_successful_main_push_at_expected_commit(self):
        for key, value in dict(status="in_progress", conclusion="failure", event="pull_request",
                               head_branch="other", head_sha="2" * 40, path="other.yml").items():
            with self.subTest(key=key), patch.dict(self.run_metadata, {key: value}):
                with self.assertRaisesRegex(ValueError, key):
                    self.collect()
        self.assertFalse(list(self.out.iterdir()))

    def test_rejects_missing_duplicate_expired_or_mixed_artifacts(self):
        last = self.items.pop()
        with self.assertRaisesRegex(ValueError, "one unexpired"):
            self.collect()
        self.items.extend([last, last])
        with self.assertRaisesRegex(ValueError, "one unexpired"):
            self.collect()
        self.items.pop()
        with patch.dict(last, expired=True), self.assertRaisesRegex(ValueError, "unexpired"):
            self.collect()
        for key, value in (("id", 71), ("head_sha", "2" * 40)):
            with patch.dict(last["workflow_run"], {key: value}), self.assertRaisesRegex(ValueError, "different"):
                self.collect()

    def test_outer_digest_and_inner_checksums_are_independent(self):
        with patch.dict(self.items[0], digest="sha256:" + "0" * 64):
            with self.assertRaisesRegex(ValueError, "GitHub artifact digest"):
                self.collect()
        kit = checked(self.kits[preview.WINDOWS])
        kit["focus_probe.exe"] = b"changed"
        self.upload_kit(preview.WINDOWS, kit)
        with self.assertRaisesRegex(ValueError, "SHA256SUMS"):
            self.collect()

    def test_incomplete_kit_cannot_replace_good_output(self):
        path = self.collect()
        previous = path.read_bytes()
        kit = self.kits[preview.WEB]
        del kit["site/apps/web_workbench/web_workbench.wasm"]
        self.upload_kit(preview.WEB, checked(kit))
        with self.assertRaisesRegex(ValueError, "missing"):
            self.collect()
        self.assertEqual(path.read_bytes(), previous)

    def test_rejects_dirty_macos_build_even_with_valid_checksums(self):
        self.kits[preview.MAC]["BUILD.txt"] = f"commit {COMMIT}-dirty\n".encode()
        self.upload_kit(preview.MAC, checked(self.kits[preview.MAC]))
        with self.assertRaisesRegex(ValueError, "macOS build"):
            self.collect()

    def test_checks_sdk_manifest_and_matches_installer_sources(self):
        bad = {**self.sdk, "LICENSE": b"changed"}
        self.upload(preview.SOURCE, checked({**self.source, self.sdk_name: zipped(bad)}))
        with self.assertRaisesRegex(ValueError, "SDK manifest"):
            self.collect()
        self.source["install-sdk.pyz"] = zipped({**self.installer, "__main__.py": b"other"})
        self.upload(preview.SOURCE, checked(self.source))
        with self.assertRaisesRegex(ValueError, "installer"):
            self.collect()


if __name__ == "__main__":
    unittest.main()

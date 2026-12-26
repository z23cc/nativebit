"""Android-only admission and signed payload invariants, no SDK or devices required."""

import hashlib
import json
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path
from types import SimpleNamespace

import android_admission as gate
import android_toolchain as tools
from test_build_android_text_spike import passing_result
from test_device_evidence import passing_android

COMMIT = "c" * 40


def library(abi, executable_alignment=16384):
    data = bytearray(64 + 4 * 56)
    data[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<HH", data, 16, 3, tools.MACHINES[abi])
    struct.pack_into("<Q", data, 32, 64)
    struct.pack_into("<HH", data, 54, 56, 4)
    for index, flags in enumerate((4, 5, 6, 6)):
        struct.pack_into("<II6Q", data, 64 + index * 56, 1, flags, 0, 0, 0, 1, 1,
                         executable_alignment if flags == 5 else 16384)
    return data


def phone(family, manifest):
    data = passing_android(family)
    data["props"].update({"ro.build.version.sdk": "36", "ro.build.version.release": "16",
                          "ro.build.fingerprint": family})
    for key in ("cli", "apk"):
        data[key] = data[key].replace('gpu="', 'abi=arm64-v8a min_api=36 sdk=36 gpu="')
    result = passing_result(36)
    result.update(run_token="b" * 32, abi="arm64-v8a", fingerprint=family)
    result["mixed_segments"]["hit"]["grapheme_centers"] = 28
    probes = manifest["probes"]
    data.update(page_size=4096, captured_at="2026-12-26T00:00:00Z",
                apk_sha256=probes["window"]["sha256"],
                build={"commit": COMMIT, "apk": probes["window"]},
                text=dict(device=data["device"], result=result, commit=COMMIT,
                          apk_sha256=probes["text"]["sha256"]))
    return data


class AndroidAdmissionTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.manifest: dict = {"lock": tools.LOCK, "commit": COMMIT, "cli": {}, "probes": {}}
        for abi in tools.MACHINES:
            cli = self.root / f"cli-{abi}"
            cli.write_bytes(library(abi))
            self.manifest["cli"][abi] = gate.window.sha256(cli)
        for role, module in gate.PROBES.items():
            apk = self.root / module.APK_NAME
            hashes = {}
            with zipfile.ZipFile(apk, "w") as archive:
                for abi in tools.MACHINES:
                    lib = library(abi)
                    hashes[abi] = hashlib.sha256(lib).hexdigest()
                    archive.writestr(f"lib/{abi}/{module.LIB_NAME}", lib)
            self.manifest["probes"][role] = dict(sha256=gate.window.sha256(apk), libraries=hashes)
        self.args = SimpleNamespace(adreno=self.root / "a.json", mali=self.root / "m.json")
        self.args.mali.write_text(json.dumps(phone("mali", self.manifest)))

    def check(self, data):
        self.args.adreno.write_text(json.dumps(data))
        return gate.verdict(self.args, self.manifest)

    def test_two_devices_no_ios(self):
        gate.verify_bundle(self.root, self.manifest, COMMIT)
        data = phone("adreno", self.manifest)
        self.assertEqual(self.check(data)["status"], "passed")
        self.args.mali = None
        report = self.check(data)
        self.assertEqual(report["status"], "blocked")
        self.assertEqual(report["checks"]["adreno"]["status"], "passed")

    def test_reject_wrong_build_device_or_missing_evidence(self):
        for path, value in (
            ("props.ro.build.version.sdk", "34"), ("props.ro.kernel.qemu", "1"),
            ("build.commit", None), ("build.commit", COMMIT + "-dirty"),
            ("text.commit", "d" * 40), ("text.apk_sha256", "f" * 64),
            ("text.result.sdk", 34), ("text.device", "other"), ("text.result.fingerprint", ""),
            ("text.result.mixed_segments.hit.grapheme_centers", 0), ("page_size", 0),
            ("lifecycle_cycles", 9), ("require_physical_gpu", False),
        ):
            with self.subTest(path=path, value=value):
                data = phone("adreno", self.manifest)
                obj, key = data, path
                if path.startswith("props."):
                    obj, key = data["props"], path[6:]
                else:
                    while "." in key:
                        field, key = key.split(".", 1)
                        obj = obj[field]
                obj[key] = value
                self.assertEqual(self.check(data)["checks"]["adreno"]["status"], "failed")

    def test_reject_spoofed_model_and_consistent_but_wrong_digest(self):
        data = phone("adreno", self.manifest)
        for field in ("cli", "apk"):
            data[field] = data[field].replace("Adreno 730", "SwiftShader")
        self.assertEqual(self.check(data)["status"], "blocked")
        data = phone("adreno", self.manifest)
        data["build"]["apk"] = {"sha256": "d" * 64}
        data["apk_sha256"] = "d" * 64
        self.assertEqual(self.check(data)["status"], "blocked")

    def test_reject_substituted_artifact(self):
        (self.root / gate.text.APK_NAME).write_bytes(b"another apk")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            gate.verify_bundle(self.root, self.manifest, COMMIT)

    def test_reject_extra_so_even_if_apk_hash_matches(self):
        apk = self.root / gate.window.APK_NAME
        with zipfile.ZipFile(apk, "a") as archive:
            archive.writestr("lib/arm64-v8a/extra.so", b"bad")
        self.manifest["probes"]["window"]["sha256"] = gate.window.sha256(apk)
        with self.assertRaisesRegex(ValueError, "library set"):
            gate.verify_bundle(self.root, self.manifest, COMMIT)

    def test_every_load_including_executable(self):
        for abi in tools.MACHINES:
            self.assertEqual(tools.load_alignments(library(abi), abi), [16384] * 4)
            with self.assertRaisesRegex(ValueError, r"PT_LOAD\[1\]"):
                tools.load_alignments(library(abi, 4096), abi)

    def test_signed_manifest_versions(self):
        badges = "package: name='sample' compileSdkVersion='36'\nminSdkVersion:'36'\ntargetSdkVersion:'36'\n"
        tools.verify_sdk(badges)
        for key in ("compileSdkVersion=", "minSdkVersion:", "targetSdkVersion:"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                tools.verify_sdk(badges.replace(key + "'36'", key + "'35'"))


if __name__ == "__main__":
    unittest.main()

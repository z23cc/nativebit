"""Exercise the offline device evidence CLI with synthetic probe records."""

import io
import json
import subprocess
import sys
import unittest
from contextlib import redirect_stdout
from datetime import datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace

SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))
import build_android_spike as android
from test_android_lifecycle import event
from test_check_ios_admission import passing_run


def passing_android(family, cycles=10):
    vendor, device_id, model = {
        "adreno": ("0x5143", "0x07030001", "Adreno 730"),
        "mali": ("0x13b5", "0x92020010", "Mali G-Example"),
    }[family]
    gpu = {"vk_vendor": vendor, "vk_device": device_id}
    rows = [event(1, **gpu)]
    for generation in range(2, 2 + 4 * cycles, 4):
        rows.extend([
            event(generation, "800x400", "bbb", **gpu),
            event(generation + 1, **gpu),
            event(generation + 2, "0x0", "0"),
            event(generation + 3, **gpu),
        ])
    lines = iter(rows)

    def shell(command, *_args, **_kwargs):
        if command == "pidof":
            return SimpleNamespace(stdout="17")
        if command == "run-as":
            return SimpleNamespace(stdout=next(lines))
        if command != "am":
            raise AssertionError(command)

    with redirect_stdout(io.StringIO()):
        events = android.run_lifecycle(shell, cycles, "45", require_gpu=True)
    self_test = (
        f'gpu="{model}" type=integrated vendor={vendor} device_id={device_id} ts=64b/1.000ns '
        "fx_gpu_us=150.1 wb_f0=2160x1440/gpu_us113.1/rgba_fnv123 "
        "wb_f1=2160x1440/gpu_us52.2/rgba_fnvabc"
    )
    return {
        "status": "passed",
        "device": f"test-{family}",
        "props": {
            "ro.product.model": f"{family} test phone",
            "ro.build.version.release": "14",
            "ro.build.version.sdk": "34",
            "ro.product.cpu.abi": "arm64-v8a",
            "ro.hardware.vulkan": family,
            "ro.kernel.qemu": "",
        },
        "cli": f"ANDROID_VULKAN_CLI_OK {self_test}",
        "apk": f"ANDROID_APK_SELFTEST_OK session=45 {self_test}",
        "alive": True,
        "apk_sha256": "a" * 64,
        "lifecycle_cycles": cycles,
        "require_physical_gpu": True,
        "gpu": android.summarize_gpu(events),
        "window_events": events,
    }


class DeviceEvidenceTests(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def write_android(self, summary, name="adreno.json"):
        path = self.folder / name
        path.write_text(json.dumps(summary), encoding="utf-8")
        return path

    def write_ios(self, count=3):
        path = self.folder / "ios.jsonl"
        lines = [f"IOS_ADMISSION_RUN {json.dumps(passing_run(index))}"
                 for index in range(1, count + 1)]
        path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        return path

    def assert_gate(self, expected, *, expected_commit=None, **sources):
        command = [sys.executable, str(SCRIPTS / "check_device_evidence.py")]
        if expected_commit:
            command.extend(["--expected-commit", expected_commit])
        for name, path in sources.items():
            command.extend([f"--{name.replace('_', '-')}", str(path)])
        result = subprocess.run(command, capture_output=True, text=True, timeout=15, check=False)
        statuses = {"android_adreno": "blocked", "android_mali": "blocked", "ios": "blocked"}
        statuses.update(expected)
        passed = all(status == "passed" for status in statuses.values())
        self.assertEqual(result.returncode, 0 if passed else 1, result.stdout + result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual(report["status"], "passed" if passed else "blocked")
        generated = datetime.fromisoformat(report["generated_at"])
        self.assertEqual(generated.utcoffset(), timedelta(0))
        for name, status in statuses.items():
            with self.subTest(check=name):
                check = report["checks"][name]
                self.assertEqual(check["status"], status, check)
                self.assertEqual(check["source"], str(sources[name]) if name in sources else None)
                self.assertIsInstance(check["reasons"], list)
                if status != "passed":
                    self.assertTrue(check["reasons"], check)
        for platform in ("windows", "safari"):
            self.assertEqual(report["manual_checks"][platform]["status"], "manual_required")
        return report["checks"]

    def test_no_inputs_are_blocked(self):
        self.assert_gate({})

    def test_valid_adreno_and_ios_with_missing_mali_are_blocked(self):
        self.assert_gate(
            {"android_adreno": "passed", "ios": "passed"},
            android_adreno=self.write_android(passing_android("adreno")),
            android_mali=self.folder / "missing-mali.json",
            ios=self.write_ios(),
        )

    def test_rejects_emulator_and_wrong_gpu_family(self):
        emulated = passing_android("adreno")
        emulated["props"]["ro.kernel.qemu"] = "1"
        mali = passing_android("mali")
        vendor_mismatch = dict(mali, gpu=dict(mali["gpu"], family="adreno"))
        variants = [("qemu", emulated), ("mali", mali), ("mislabeled mali", vendor_mismatch)]
        for label, summary in variants:
            with self.subTest(evidence=label):
                self.assert_gate({"android_adreno": "failed"}, android_adreno=self.write_android(summary))

    def test_rejects_incomplete_android_runtime_evidence(self):
        valid = passing_android("adreno")
        events = valid["window_events"]
        untimed_events = events[:-1] + [dict(events[-1], f1_gpu_us="NA")]
        for label, summary in (
            ("nine cycles", passing_android("adreno", cycles=9)),
            ("physical GPU check disabled", dict(valid, require_physical_gpu=False)),
            ("missing checkpoints", dict(valid, window_events=[])),
            ("untimed window", dict(valid, window_events=untimed_events)),
            ("untimed CLI", dict(valid, cli=valid["cli"].replace("fx_gpu_us=150.1", "fx_gpu_us=NA"))),
        ):
            with self.subTest(evidence=label):
                self.assert_gate({"android_adreno": "failed"}, android_adreno=self.write_android(summary))

    def test_rejects_replayed_android_window_generations(self):
        adreno = passing_android("adreno")
        events = adreno["window_events"]
        mali = self.write_android(passing_android("mali"), name="mali.json")
        ios = self.write_ios()
        for label, replayed in (
            ("repeated cycles", events[:1] + events[1:5] * 10),
            ("duplicate background generation", events[:3] + [
                dict(events[3], generation=events[2]["generation"])
            ] + events[4:]),
        ):
            with self.subTest(evidence=label):
                checks = self.assert_gate(
                    {"android_adreno": "failed", "android_mali": "passed", "ios": "passed"},
                    android_adreno=self.write_android(dict(adreno, window_events=replayed)),
                    android_mali=mali,
                    ios=ios,
                )
                self.assertIn("generation", checks["android_adreno"]["reasons"][0])

    def test_rechecks_saved_activity_and_pixelcopy_including_background(self):
        for index, change in (
            (1, {"pid": "18"}), (3, {"session": "46"}), (4, {"failures": "1"}),
            (3, {"surface": "400x800"}), (3, {"presented": "2"}),
            (4, {"presented": "1"}), (4, {"detail": "rgb_range_0"}),
            (1, {"sample": "aaa"}), (4, {"sample": "ccc"}),
            (1, {"stage": "portrait"}), (4, {"surface": "800x400", "view": "800x400",
                                           "frame": "800x400", "sample": "bbb"}),
        ):
            with self.subTest(index=index, change=change):
                run = passing_android("adreno")
                run["window_events"][index].update(change)
                self.assert_gate({"android_adreno": "failed"}, android_adreno=self.write_android(run))

    def test_rejects_mixed_self_tests_and_window_trace(self):
        run = passing_android("mali")
        for key, before, after in (
            ("apk", "session=45", "session=46"),
            ("cli", "vendor=0x13b5", "vendor=0x5143"),
            ("apk", "device_id=0x92020010", "device_id=0x92020011"),
        ):
            with self.subTest(key=key, before=before):
                mixed = {**run, key: run[key].replace(before, after)}
                self.assert_gate({"android_mali": "failed"}, android_mali=self.write_android(mixed))

    def test_reports_failed_android_probe_reason(self):
        reason = "FAIL: restored: ANDROID_WINDOW_FAIL generation=45"
        report = self.write_android({
            "status": "failed",
            "device": "test-adreno",
            "apk_sha256": "a" * 64,
            "requested_cycles": 10,
            "require_physical_gpu": True,
            "reason": reason,
        })
        checks = self.assert_gate(
            {"android_adreno": "failed", "android_mali": "passed", "ios": "passed"},
            android_adreno=report,
            android_mali=self.write_android(passing_android("mali"), name="mali.json"),
            ios=self.write_ios(),
        )
        self.assertIn(reason, "\n".join(checks["android_adreno"]["reasons"]))

    def test_rejects_ios_session_without_three_consecutive_passes(self):
        checks = self.assert_gate({"ios": "failed"}, ios=self.write_ios(count=2))
        self.assertFalse(checks["ios"]["verdict"]["pass"])

    def test_rejects_malformed_ios_jsonl(self):
        path = self.write_ios()
        with path.open("a", encoding="utf-8") as output:
            output.write("IOS_ADMISSION_RUN {\n")
        self.assert_gate({"ios": "failed"}, ios=path)

    def test_pinned_device_runs_report_utc_and_reject_mixed_revisions(self):
        sha = "a" * 40
        adreno = passing_android("adreno")
        adreno.update(captured_at="2026-12-22T09:00:00+08:00",
                      build={"commit": sha, "apk": {"sha256": adreno["apk_sha256"]}})
        ios = self.write_ios()
        session = [dict(passing_run(i), captured_at=f"2026-12-22T01:00:0{i}Z") for i in range(1, 4)]
        ios.write_text("".join(json.dumps(r) + "\n" for r in session))
        sources = dict(android_adreno=self.write_android(adreno), ios=ios,
                       android_mali=self.write_android(passing_android("mali"), name="legacy.json"))
        statuses = {"android_adreno": "passed", "android_mali": "failed", "ios": "passed"}
        checks = self.assert_gate(statuses, expected_commit=sha, **sources)
        self.assertEqual(checks["android_adreno"]["captured_at"], "2026-12-22T01:00:00+00:00")
        self.assertEqual(checks["ios"]["captured_at"], "2026-12-22T01:00:03+00:00")
        self.assertIn("expected commit", checks["android_mali"]["reasons"][0])
        self.assert_gate(dict.fromkeys(statuses, "failed"), expected_commit="b" * 40, **sources)
        mali = passing_android("mali")
        mali["build"] = adreno["build"]
        sources["android_mali"] = self.write_android(mali, name="mali.json")
        self.assert_gate(dict.fromkeys(statuses, "passed"), expected_commit=sha, **sources)
        adreno["build"]["commit"] += "-dirty"
        self.assert_gate({"android_adreno": "failed"}, expected_commit=sha,
                         android_adreno=self.write_android(adreno))

    def test_mismatched_apk_or_invalid_collection_time_fails_offline(self):
        run = passing_android("adreno")
        for changes in ({"build": {"apk": {"sha256": "b" * 64}}},
                        {"captured_at": "2026-12-22T01:00:00"}, {"captured_at": "invalid"}):
            with self.subTest(changes=changes):
                self.assert_gate({"android_adreno": "failed"},
                                 android_adreno=self.write_android(dict(run, **changes)))

    def test_all_three_pass_without_manual_results(self):
        checks = self.assert_gate(
            {"android_adreno": "passed", "android_mali": "passed", "ios": "passed"},
            android_adreno=self.write_android(passing_android("adreno")),
            android_mali=self.write_android(passing_android("mali", cycles=11), name="mali.json"),
            ios=self.write_ios(),
        )
        self.assertTrue(checks["ios"]["verdict"]["pass"])


if __name__ == "__main__":
    unittest.main()

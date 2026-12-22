"""Exercise the Android lifecycle acceptance checks without adb or an installed SDK."""

import argparse
from contextlib import redirect_stderr, redirect_stdout
import io
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_android_spike as spike


def event(generation, size="400x800", sample="aaa", **overrides):
    released = size == "0x0"
    state = "DESTROYED" if released else "OK"
    fields = dict(view=size, frame=size, ime=0, alpha="255/255")
    if not released:
        fields.update(vk_generation=generation, vk_vendor="0x13b5", vk_device="0x92020010",
                      vk_type="integrated", ts="64b/1.000ns", f0_gpu_us=812.5, f0_cpu_us=1900.0,
                      f1_gpu_us=640.2, f1_cpu_us=1500.0, transform="identity",
                      supported_transforms="0x1ff", transfer_dst=1, usage="0x9f", requested_usage="0x6",
                      swap_format="R8G8B8A8_UNORM", suboptimal="0/0")
    fields.update(overrides)
    evidence = "".join(f" {key}={value}" for key, value in fields.items() if value is not None)
    return (f"ANDROID_WINDOW_{state} session=45 generation={generation} surface={size} "
            f"presented={0 if released else 2} sample={sample} failures=0"
            f" density=2.625 dpi=420 scale=2{evidence} detail=rgb_range_667\n")


def lifecycle_rows(**gpu_fields):
    return [event(1, **gpu_fields), event(2, "800x400", "bbb", **gpu_fields), event(3, **gpu_fields),
            event(4, "0x0", "0"), event(5, **gpu_fields)]


def replay(rows, pids=("17",) * 6, *, require_gpu=False):
    lines = iter(rows)
    processes = iter(pids)

    def shell(command, *_args, **_kwargs):
        if command == "pidof":
            return SimpleNamespace(stdout=next(processes))
        if command == "run-as":
            return SimpleNamespace(stdout=next(lines))
        if command != "am":
            raise AssertionError(command)

    with patch.object(spike.time, "sleep"), redirect_stdout(io.StringIO()):
        return spike.run_lifecycle(shell, 1, "45", require_gpu=require_gpu)


class AndroidLifecycleTests(unittest.TestCase):
    def setUp(self):
        self.rows = lifecycle_rows()

    def test_waits_for_new_generation_and_expected_orientation(self):
        rows = self.rows[:1] + [event(1, "800x400", "bad"), event(2)] + self.rows[1:]
        events = replay(rows)
        self.assertEqual([e["stage"] for e in events],
                         ["initial", "landscape", "portrait", "background", "restored"])
        self.assertEqual(events[1]["sample"], "bbb")

    def test_landscape_start_returns_to_landscape_after_restore(self):
        rows = [event(1, "800x400", "bbb"), event(3), event(5, "800x400", "bbb"),
                event(8, "0x0", "0"), event(11, "800x400", "bbb")]
        self.assertEqual([e["stage"] for e in replay(rows)],
                         ["initial", "portrait", "landscape", "background", "restored"])

    def test_rejects_stale_pixels_wrong_count_and_failed_previous_generation(self):
        for index, source, replacement in [
            (1, "bbb", "aaa"), (2, "aaa", "ccc"), (3, "presented=0", "presented=1"),
            (4, "rgb_range_667", "rgb_range_0"), (4, "presented=2", "presented=1"),
            (4, "failures=0", "failures=1"), (4, "session=45", "session=90"),
        ]:
            rows = self.rows.copy()
            rows[index] = rows[index].replace(source, replacement)
            with self.subTest(replacement=replacement), self.assertRaises(SystemExit):
                replay(rows)

    def test_rejects_restarted_process(self):
        with self.assertRaisesRegex(SystemExit, "process restarted"):
            replay(self.rows, ("17",) * 5 + ("18",))

    def test_rejects_black_pixel_copy_on_restore(self):
        failed = (
            "ANDROID_WINDOW_FAIL session=45 generation=88 surface=1440x2808 "
            "presented=2 sample=67de0001 failures=1 density=2.625 dpi=420 scale=2 "
            "view=1440x2808 frame=1440x2808 ime=0 alpha=0/0 detail=rgb_range_0\n"
        )
        rows = self.rows[:3] + [event(87, "0x0", "0"), failed]
        with self.assertRaisesRegex(SystemExit, r"^FAIL: restored: ANDROID_WINDOW_FAIL .*rgb_range_0$"):
            replay(rows)

    def test_rejects_stale_geometry_on_restore(self):
        for field in ("view", "frame"):
            restored = event(88, "1440x2808", **{field: "1440x1775"})
            rows = self.rows[:3] + [event(87, "0x0", "0"), restored]
            with self.subTest(field=field), self.assertRaisesRegex(
                    SystemExit, r"restored GPU evidence \(geometry\)"):
                replay(rows)

    def test_accepts_settled_restore_after_unreported_generation(self):
        background = event(87, "0x0", "0")
        restored = event(89, "1440x1775", ime=1033)
        rows = self.rows[:3] + [background, background, restored]
        events = replay(rows)
        self.assertEqual([(e["stage"], e["generation"]) for e in events[-2:]],
                         [("background", 87), ("restored", 89)])
        self.assertEqual(events[-1]["surface"], "1440x1775")

    def test_rejects_bad_or_missing_alpha(self):
        for alpha, problem in [("255", "alpha"), ("0/0", "alpha"), ("127/9", "alpha"),
                               ("0/256", "alpha"), (None, "malformed")]:
            rows = self.rows[:-1] + [event(5, alpha=alpha)]
            with self.subTest(alpha=alpha), self.assertRaisesRegex(
                    SystemExit, rf"restored GPU evidence \({problem}\)"):
                replay(rows)

    def test_untimed_lifecycle_is_accepted_without_physical_gpu_gate(self):
        rows = lifecycle_rows(vk_vendor="0x5143", ts="NA:valid_bits0",
                              f0_gpu_us="NA", f1_gpu_us="NA")
        summary = spike.summarize_gpu(replay(rows))
        self.assertEqual(summary["family"], "adreno")
        self.assertEqual(summary["timestamps"], "NA:valid_bits0")
        self.assertEqual(summary["timed_frames"], 0)
        self.assertEqual(summary["gpu_us"], "NA")
        with self.assertRaisesRegex(SystemExit, r"initial GPU evidence \(physical_gpu\)"):
            replay(rows, require_gpu=True)

    def test_rejects_mixed_gpu_timings_on_restored_window(self):
        for ts, f0, f1, problem in [("NA:valid_bits0", "NA", 640.2, "f1_gpu_us"),
                                    ("64b/1.000ns", 812.5, "NA", "f1_gpu_us")]:
            rows = self.rows[:-1] + [event(5, ts=ts, f0_gpu_us=f0, f1_gpu_us=f1)]
            with self.subTest(ts=ts), self.assertRaisesRegex(
                    SystemExit, rf"restored GPU evidence \({problem}\)"):
                replay(rows)

    def test_rejects_invalid_window_evidence_after_rotation(self):
        for evidence, problem in [
            ({"vk_generation": 1}, "vk_generation"),
            ({"transfer_dst": 0}, "surface"),
            ({"usage": "0x4"}, "usage"),
            ({"requested_usage": "0x2"}, "usage"),
            ({"usage": "0x2", "requested_usage": "0x6"}, "usage"),
            ({"swap_format": None}, "malformed"),
            ({"transform": "unknown"}, "surface"),
        ]:
            rows = self.rows.copy()
            rows[1] = event(2, "800x400", "bbb", **evidence)
            with self.subTest(evidence=evidence), self.assertRaisesRegex(
                    SystemExit, rf"landscape GPU evidence \({problem}\)"):
                replay(rows)

    def test_transfer_only_surface_does_not_request_sampling(self):
        self.assertEqual(len(replay(lifecycle_rows(usage="0x2", requested_usage="0x2"))), 5)

    def test_rejects_vulkan_device_change_mid_run(self):
        for evidence in [{"vk_vendor": "0x5143"}, {"vk_device": "0x92020011"}]:
            rows = self.rows.copy()
            rows[2] = event(3, **evidence)
            with self.subTest(evidence=evidence), self.assertRaisesRegex(
                    SystemExit, "Vulkan device changed during portrait"):
                replay(rows)

    def test_summarizes_timed_lifecycle(self):
        self.rows[1] = event(2, "800x400", "bbb", f0_gpu_us=200, transform="rotate90",
                             suboptimal="1/2")
        self.rows[-1] = event(5, f0_gpu_us=1000, suboptimal="2/0")
        summary = spike.summarize_gpu(replay(self.rows, require_gpu=True))
        self.assertEqual(summary, {
            "vendor": "0x13b5", "device": "0x92020010", "type": "integrated", "family": "mali",
            "timestamps": "64b/1.000ns", "density": "2.625", "dpi": "420",
            "timed_frames": 8, "gpu_us": {"min": 200.0, "median": 640.2, "max": 1000.0},
            "transforms": ["identity", "rotate90"], "suboptimal_acquire": 3, "suboptimal_present": 2,
        })


class DeviceReportTests(unittest.TestCase):
    def test_new_device_run_invalidates_previous_pass_before_build(self):
        with (TemporaryDirectory() as tmp, patch.object(spike, "OUT", Path(tmp)),
              patch.object(spike, "check_toolchain", side_effect=SystemExit("build failed"))):
            path = Path(tmp) / "emu_summary.json"
            path.write_text('{"status":"passed"}')
            for mode in ("--build-only", "--run-emu"):
                with patch.object(sys, "argv", ["spike", mode]), self.assertRaisesRegex(
                        SystemExit, "build failed"):
                    spike.main()
                self.assertEqual(path.exists(), mode == "--build-only")

    def test_failure_replaces_previous_pass_and_keeps_first_generation(self):
        args = argparse.Namespace(serial="emulator-5556", lifecycle=100, require_physical_gpu=False)
        reason = "FAIL: restored: ANDROID_WINDOW_FAIL generation=1809 sample=67de0001 alpha=0/0"
        tools = Mock(spec=spike.Tools)
        with (TemporaryDirectory() as tmp, patch.object(spike, "OUT", Path(tmp)),
              patch.object(spike, "run_emu", side_effect=[{"device": args.serial}, SystemExit(reason)])):
            path = Path(tmp) / "emu_summary.json"
            build = {"commit": "a" * 40, "abis": [], "apk": {"sha256": "first"}}
            spike.record_emu(tools, build, args)
            original = path.read_bytes()
            self.assertEqual(json.loads(path.read_text())["status"], "passed")
            with self.assertRaises(SystemExit) as error:
                spike.record_emu(tools, dict(build, apk={"sha256": "second"}), args)
            self.assertEqual(str(error.exception), reason)
            report = json.loads(path.read_text())
            self.assertEqual(report["status"], "failed")
            self.assertEqual(report["reason"], reason)
            self.assertEqual(report["apk_sha256"], "second")
            self.assertEqual(report["requested_cycles"], 100)
            self.assertEqual(report["build"]["apk"]["sha256"], "second")
            self.assertEqual(report["build"]["commit"], build["commit"])
            self.assertTrue(report["captured_at"].endswith("+00:00"))
            self.assertCountEqual([p.read_bytes() for p in (Path(tmp) / "runs").glob("*.json")],
                                  [original, path.read_bytes()])


class PhysicalGpuGateTests(unittest.TestCase):
    def test_rejects_software_or_untimed_self_test(self):
        for name, kind, ts in [
            ("SwiftShader Device (LLVM)", "cpu", "NA:valid_bits0"),
            ("SwiftShader Device (LLVM)", "cpu", "64b/1.000ns"),
            ("Mali G-Example", "integrated", "NA:valid_bits0"),
        ]:
            line = f'ANDROID_VULKAN_CLI_OK gpu="{name}" type={kind} ts={ts}'
            with self.subTest(kind=kind, ts=ts), self.assertRaisesRegex(
                    SystemExit, f"type={kind} ts="):
                spike.require_physical_gpu(line, "CLI")

    def test_accepts_integrated_gpu_self_test(self):
        line = ('ANDROID_APK_SELFTEST_OK session=45 vk_type=cpu gpu="Mali G-Example" '
                'type=integrated vendor=0x13b5 device_id=0x92020010 ts=64b/1.000ns fx_gpu_us=150.1 '
                'wb_f0=2160x1440/gpu_us113.1/rgba_fnv123 wb_f1=2160x1440/gpu_us52.2/rgba_fnvabc')
        spike.require_physical_gpu(line, "APK self-test")
        for measured in ("150.1", "113.1", "52.2"):
            with self.subTest(measured=measured), self.assertRaisesRegex(SystemExit, "GPU time"):
                spike.require_physical_gpu(line.replace(measured, "NA"), "CLI")

    def test_lifecycle_timestamp_capability_is_stable(self):
        rows = lifecycle_rows()
        rows[-1] = event(5, ts="NA:valid_bits0", f0_gpu_us="NA", f1_gpu_us="NA")
        with self.assertRaisesRegex(SystemExit, "Vulkan device changed"):
            replay(rows)

    def test_gate_requires_run_emu(self):
        stderr = io.StringIO()
        with (patch.object(sys, "argv", ["build_android_spike.py", "--require-physical-gpu"]),
              patch.object(spike, "PATCH_LOCK") as lock, redirect_stderr(stderr),
              self.assertRaises(SystemExit) as error):
            spike.main()
        self.assertEqual(error.exception.code, 2)
        self.assertIn("--require-physical-gpu needs --run-emu", stderr.getvalue())
        lock.read_text.assert_not_called()


if __name__ == "__main__":
    unittest.main()

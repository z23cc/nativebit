"""Cross-platform checks for the Windows acceptance kit. No desktop or GPU needed."""

from __future__ import annotations

from contextlib import redirect_stderr, redirect_stdout
import hashlib
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import call, patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_windows_host as build
import windows_acceptance as win


def result(engine="nativebit", workload="W2", scale=2):
    w, h, count, progress = win.WORKLOADS[workload]
    return dict(engine=engine, workload=workload, width_px=w * scale, height_px=h * scale,
                scale=scale, warp=False, gpu_compositing="enabled", electron_version="35.0.0",
                samples_ms=[10.0] * count, progress=progress, launch_to_marker_ms=20.0)


def idle_result(engine="nativebit", scale=2):
    data = dict(engine=engine, workload="W1", width_px=1080 * scale, height_px=700 * scale,
                scale=scale)
    if engine == "electron":
        data.update(electron_version="35.0.0", gpu_compositing="enabled")
    else:
        data.update(warp=False, idle_ticks=0, idle_submits=0, encodes_delta=0,
                    counts_before=dict.fromkeys(win.COUNTERS, 1),
                    counts_after=dict.fromkeys(win.COUNTERS, 1))
    return data


class FocusTests(unittest.TestCase):
    first = "FOCUS_PROBE focus=workbench workbench_dpi=96 edit_dpi=96 monitor=DISPLAY1\n"
    edit = "FOCUS_PROBE focus=edit workbench_dpi=96 edit_dpi=96 monitor=DISPLAY1\n"
    second = "FOCUS_PROBE focus=workbench workbench_dpi=144 edit_dpi=96 monitor=DISPLAY2\n"

    def test_focus_requires_two_displays_and_return_to_workbench(self):
        with tempfile.TemporaryDirectory() as tmp:
            trace = Path(tmp) / "focus.log"
            for rows, reason in [
                (self.first + self.edit + self.first, "distinct displays"),
                (self.first + self.edit + self.second.replace("DISPLAY2", "DISPLAY1"), "distinct displays"),
                (self.first + self.edit + self.second.replace("144", "0"), "distinct displays"),
                (self.first + self.second + self.edit, "focus sequence"),
                (self.first + self.edit.replace("edit_dpi=96", "edit_dpi=0") + self.second, "focus sequence"),
                (self.first + self.edit.replace("focus=edit", "focus=other") + self.second, "focus sequence"),
                (self.first + "FOCUS_END\nFOCUS_BEGIN\n" + self.edit + self.second, "Malformed"),
            ]:
                with self.subTest(rows=rows), self.assertRaisesRegex(ValueError, reason):
                    trace.write_text("FOCUS_BEGIN\n" + rows + "FOCUS_END\n", encoding="ascii")
                    win.check_focus_log(trace)

    def test_capture_and_replay_without_a_windows_desktop(self):
        popen = subprocess.Popen
        rows = self.first + self.edit + self.second
        for exit_code in (0, 2):
            with self.subTest(exit_code=exit_code), tempfile.TemporaryDirectory() as tmp:
                def launch(command, **kwargs):
                    code = "pass" if len(command) == 1 else f"print({rows!r}, end=''); raise SystemExit({exit_code})"
                    return popen([sys.executable, "-c", code], **kwargs)

                with (patch.object(Path, "cwd", return_value=Path(tmp)),
                      patch.object(win.subprocess, "Popen", side_effect=launch),
                      redirect_stdout(io.StringIO())):
                    self.assertEqual(win.focus_probe(Path("test.exe"), Path("probe.exe")), exit_code)
                trace, = Path(tmp).glob("focus-*.log")
                if exit_code:
                    with self.assertRaisesRegex(ValueError, "Incomplete"):
                        win.check_focus_log(trace)
                else:
                    with patch.object(sys, "argv", ["test", "--check-focus-log", str(trace)]):
                        self.assertEqual(win.main(), 0)


class AcceptanceTests(unittest.TestCase):
    def test_offline_dxgi_checks_every_record_and_resets_on_failure(self):
        first = ("NB_DXGI frame=10 gen=1 metrics=2 width=800 height=600 scale=1.000 warp=0 "
                 "present=00000000 last_hr=00000000 last=8 stats_hr=00000000 count=7\n")
        second = first.replace("frame=10", "frame=11").replace("count=7", "count=8")
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "dxgi.log"
            for rows, message in (
                (first + second, "advancing counts=1"),
                (first + second.replace("gen=1", "gen=2"), "No advancing"),
                (first + second.replace("stats_hr=00000000", "stats_hr=887A000B") + second,
                 "No advancing"),
                (first + second.replace("warp=0", "warp=1"), "WARP"),
                (first + second + "NB_DXGI count=10\n", "invalid NB_DXGI"),
                (first + second.replace("count=8", "count=8 count=9"), "invalid NB_DXGI"),
                (first + second.replace("count=8", "count=4294967296"), "invalid NB_DXGI"),
            ):
                with self.subTest(rows=rows):
                    path.write_text("startup\n" + rows, encoding="ascii")
                    run = subprocess.run([sys.executable, "-B", win.__file__, "--check-present-log",
                                          str(path)], capture_output=True, text=True)
                    self.assertEqual(run.returncode, 0 if rows == first + second else 1, run.stderr)
                    self.assertIn(message, run.stdout + run.stderr)
                    self.assertNotIn("Traceback", run.stderr)

    def test_dxgi_progress_requires_stable_generation_and_hardware(self):
        def trace(warp, generation, count):
            return (f"NB_DXGI warp={warp} gen=1 metrics={generation} count={count} "
                    "present=00000000 last_hr=00000000 stats_hr=00000000\n").encode()

        with tempfile.TemporaryDirectory() as tmp:
            for warp, generation, count in ((0, 1, 8), (1, 1, 8), (0, 2, 8), (0, 1, 7)):
                rows = trace(0, 1, 7) + trace(warp, generation, count)

                def write_trace(*args, **kwargs):
                    kwargs["stdout"].write(rows)

                with patch.object(win.subprocess, "run", side_effect=write_trace):
                    if (warp, generation, count) == (0, 1, 8):
                        win.present_probe(Path("test.exe"), Path(tmp))
                    else:
                        with self.assertRaises(RuntimeError):
                            win.present_probe(Path("test.exe"), Path(tmp))

    def test_marker_excludes_shutdown(self):
        code = """import time
print('BENCH_JSON:{"workload":"W0"}', flush=True)
time.sleep(0.25)
"""
        start = time.perf_counter()
        data = win.measure([sys.executable, "-c", code])
        elapsed = (time.perf_counter() - start) * 1000
        self.assertGreater(elapsed - data["launch_to_marker_ms"], 150)

    def test_reject_failed_missing_and_duplicate_markers(self):
        marker = "print('BENCH_JSON:{}', flush=True)\n"
        for code in ("pass", marker * 2, marker + "raise SystemExit(1)"):
            with self.subTest(code=code), self.assertRaises(RuntimeError):
                win.measure([sys.executable, "-c", code])

    def test_reject_bad_samples_and_software_rendering(self):
        for engine, changes in (
            ("nativebit", {"warp": True}), ("nativebit", {"warp": None}),
            ("electron", {"gpu_compositing": "disabled_software"}),
            ("electron", {"electron_version": "34.0.0"}),
            ("nativebit", {"progress": 4000}), ("electron", {"progress": -1}),
            ("nativebit", {"samples_ms": [1] * 239}), ("electron", {"samples_ms": [0] * 240}),
            ("nativebit", {"samples_ms": [float("nan")] * 240}),
        ):
            with self.subTest(engine=engine, field=list(changes)), self.assertRaises(ValueError):
                win.validate(result(engine) | changes, engine, "W2")

    def test_w5_checks_physical_size_and_scale_across_runs(self):
        clamped = result("electron", "W5") | {"width_px": 4112, "height_px": 2580}
        with self.assertRaises(ValueError):
            win.validate(clamped, "electron", "W5")
        for scale in (1.5, 2):
            rows = [result(engine, "W5", scale) for engine in ("nativebit", "electron")]
            with patch.object(win, "measure", side_effect=rows):
                report = win.compare(Path("n"), Path("e"), "W5", 1)
                self.assertEqual(report["w5_5k"], scale == 2)
        with patch.object(win, "measure", side_effect=[result(), result("electron", scale=1.5)]):
            with self.assertRaisesRegex(ValueError, "viewport changed"):
                win.compare(Path("n"), Path("e"), "W2", 1)

    def test_pair_order_and_pooled_percentiles(self):
        rows = [result(engine, "W0") | {"launch_to_marker_ms": ms}
                for engine, ms in (("nativebit", 10), ("electron", 30), ("electron", 40), ("nativebit", 20))]
        with patch.object(win, "measure", side_effect=rows):
            report = win.compare(Path("n"), Path("e"), "W0", 2)
        self.assertEqual(report["pooled"]["nativebit"]["p95_ms"], 20)
        self.assertEqual(report["pooled"]["electron"]["p50_ms"], 30)

    def test_warp_must_not_emit_measurements(self):
        with patch.object(build.subprocess, "run", return_value=subprocess.CompletedProcess(
                [], 0, stdout=b"WIN_BENCH_SMOKE_PASS\nBENCH_JSON:{}\n")):
            with self.assertRaises(RuntimeError):
                build.verify_workloads(Path("NativeBit.exe"))

    def test_matching_input_bytes_produce_identical_kit_and_hashes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            exe, probe = root / "app", root / "probe"
            exe.write_bytes(b"fixture")
            probe.write_bytes(b"focus")
            paths = [root / "a.zip", root / "b.zip"]
            for path in paths:
                build.package_kit(exe, probe, path)
            self.assertEqual(paths[0].read_bytes(), paths[1].read_bytes())
            with zipfile.ZipFile(paths[0]) as archive:
                self.assertEqual(archive.read("NativeBit.exe"), exe.read_bytes())
                self.assertEqual(archive.read("focus_probe.exe"), probe.read_bytes())
                self.assertIn("bench/electron-baseline/preload.js", archive.namelist())
                self.assertFalse(any("node_modules" in name for name in archive.namelist()))
                sums = archive.read("SHA256SUMS").decode().splitlines()
                self.assertEqual(len(sums), len(archive.namelist()) - 1)
                for line in sums:
                    digest, name = line.split("  ")
                    self.assertEqual(hashlib.sha256(archive.read(name)).hexdigest(), digest)
                archive.extractall(root)
            subprocess.run([sys.executable, root / "scripts/windows_acceptance.py", "--help"],
                           cwd=root, check=True, stdout=subprocess.PIPE)


class IdleTrackerTests(unittest.TestCase):
    def test_cpu_baselines_and_working_set_across_child_lifetimes(self):
        mib = 1024 * 1024
        rows = iter([
            {10: (10_000_000, 3 * mib), 11: (20_000_000, mib)},
            {10: (12_000_000, 4 * mib), 11: (23_000_000, mib), 12: (5_000_000, 2 * mib)},
            {10: (14_000_000, 2 * mib)},
        ])
        times = iter([1_000_000_000, 1_250_000_000, 1_500_000_000])

        def read(root):
            self.assertEqual(root, 10)
            return next(rows)

        tracker = win.IdleTracker(10, reader=read, clock=lambda: next(times))
        for _ in range(3):
            self.assertTrue(tracker.sample())
        self.assertEqual(tracker.summary(), {
            "sampled_ms": 500.0,
            "samples": 3,
            "process_tree_count_max": 3,
            "process_tree_cpu_ms": 12.0,
            "process_tree_idle_cpu_pct": 2.4,
            "working_set_peak_mib": 7.0,
            "working_set_last_mib": 2.0,
            "gpu": "N/A",
        })

    def test_missing_root_does_not_count_as_a_sample(self):
        rows = iter([{10: (100, 100)}, {11: (200, 200)}])
        times = iter([1, 2])
        tracker = win.IdleTracker(10, reader=lambda _: next(rows), clock=lambda: next(times))
        with self.assertRaisesRegex(RuntimeError, "0 usable samples"):
            tracker.summary()
        self.assertTrue(tracker.sample())
        self.assertFalse(tracker.sample())
        with self.assertRaisesRegex(RuntimeError, "1 usable samples"):
            tracker.summary()


class IdleAcceptanceTests(unittest.TestCase):
    def test_measure_idle_merges_child_report_with_samples(self):
        code = """import os
from pathlib import Path
import sys
import time
print('BENCH_IDLE_READY', flush=True)
done = Path(sys.argv[1])
deadline = time.monotonic() + 5
while not done.exists():
    if time.monotonic() >= deadline:
        raise SystemExit("sampler did not collect two samples")
    time.sleep(0.01)
print(f'BENCH_JSON:{{"pid":{os.getpid()},"workload":"W1"}}', flush=True)
"""
        sampled_pids = []
        with tempfile.TemporaryDirectory() as tmp:
            done = Path(tmp) / "sampled"

            def read(pid):
                sampled_pids.append(pid)
                if len(sampled_pids) == 2:
                    done.touch()
                return {pid: (1_000_000 * len(sampled_pids), 2 * 1024 * 1024)}

            with redirect_stderr(io.StringIO()):
                report = win.measure_idle([sys.executable, "-c", code, str(done)], 1000,
                                          reader=read, interval=0.01)
        self.assertEqual(report["workload"], "W1")
        self.assertGreaterEqual(report["samples"], 2)
        self.assertEqual(sampled_pids, [report["pid"]] * report["samples"])
        self.assertEqual(report["process_tree_cpu_ms"], report["samples"] - 1)
        self.assertEqual(report["working_set_last_mib"], 2.0)

    def test_measure_idle_rejects_exit_before_ready(self):
        code = "print('BENCH_JSON:{}', flush=True)"
        with self.assertRaisesRegex(RuntimeError, "exited before BENCH_IDLE_READY"):
            win.measure_idle([sys.executable, "-c", code], 400,
                             reader=lambda _: self.fail("sampled before readiness"))

    def test_measure_idle_rejects_failed_exit_and_wrong_marker_count(self):
        ready = "print('BENCH_IDLE_READY', flush=True)\n"
        marker = "print('BENCH_JSON:{}', flush=True)\n"
        for tail, error in (
            (marker + "raise SystemExit(3)", "exited 3, expected one BENCH_JSON, got 1"),
            ("", "exited 0, expected one BENCH_JSON, got 0"),
            (marker * 2, "exited 0, expected one BENCH_JSON, got 2"),
        ):
            with self.subTest(tail=tail), redirect_stderr(io.StringIO()):
                with self.assertRaisesRegex(RuntimeError, error):
                    win.measure_idle([sys.executable, "-c", ready + tail], 400,
                                     reader=lambda pid: {pid: (0, 0)})

    def test_validate_idle_requires_hardware_and_nonnegative_integer_activity(self):
        win.validate_idle(idle_result(), "nativebit")
        for warp in (True, None):
            with self.subTest(warp=warp), self.assertRaisesRegex(ValueError, "hardware"):
                win.validate_idle(idle_result() | {"warp": warp}, "nativebit")
        for name in ("idle_ticks", "idle_submits", "encodes_delta"):
            for value in (False, -1):
                with self.subTest(name=name, value=value), self.assertRaisesRegex(ValueError, name):
                    win.validate_idle(idle_result() | {name: value}, "nativebit")

    def test_validate_idle_requires_exact_counter_keys(self):
        for name in ("counts_before", "counts_after"):
            for missing in (True, False):
                row = idle_result()
                if missing:
                    del row[name]["atlas_mono_pages"]
                else:
                    row[name]["extra"] = 0
                with self.subTest(name=name, missing=missing), self.assertRaisesRegex(ValueError, name):
                    win.validate_idle(row, "nativebit")
        row = idle_result()
        row["counts_before"]["atlas_mono_pages"] = True
        with self.assertRaisesRegex(ValueError, "counts_before"):
            win.validate_idle(row, "nativebit")

    def test_validate_idle_reuses_environment_gate(self):
        row = idle_result("electron")
        self.assertEqual(win.validate_idle(row, "electron"), (2160, 1400, 2))
        for field in ("engine", "workload"):
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "expected electron W1"):
                win.validate_idle(row | {field: "wrong"}, "electron")
        for changes in ({"gpu_compositing": "disabled_software"}, {"gpu_compositing": None},
                        {"electron_version": "34.0.0"}):
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, "GPU compositing"):
                win.validate_idle(row | changes, "electron")
        # An Electron W1 report without the Windows viewport payload is not comparable.
        bare = {"engine": "electron", "workload": "W1", "idle_ms": 1000}
        with self.assertRaises(ValueError):
            win.validate_idle(bare, "electron")
        for engine in ("nativebit", "electron"):
            for changes in ({"scale": None}, {"scale": 0}, {"width_px": 1080},
                            {"height_px": None}):
                with self.subTest(engine=engine, changes=changes), \
                        self.assertRaisesRegex(ValueError, "DIP"):
                    win.validate_idle(idle_result(engine) | changes, engine)

    def test_compare_idle_rejects_mixed_scale_between_engines(self):
        sampled = {"process_tree_idle_cpu_pct": 1, "working_set_peak_mib": 1}
        rows = [idle_result("nativebit", 1) | sampled, idle_result("electron", 2) | sampled]
        with patch.object(win, "measure_idle", side_effect=rows):
            with redirect_stdout(io.StringIO()), self.assertRaisesRegex(ValueError, "viewport changed"):
                win.compare_idle(Path("n"), Path("e"), 1000, 1)
        rows = [idle_result() | sampled,
                idle_result("electron") | sampled | {"gpu_compositing": "disabled_software"}]
        with patch.object(win, "measure_idle", side_effect=rows):
            with redirect_stdout(io.StringIO()), self.assertRaisesRegex(ValueError, "GPU"):
                win.compare_idle(Path("n"), Path("e"), 1000, 1)

    def test_compare_idle_alternates_pairs_and_reports_medians(self):
        rows = [idle_result(engine) | {"process_tree_idle_cpu_pct": cpu, "working_set_peak_mib": ws}
                for engine, cpu, ws in (("nativebit", 5, 20), ("electron", 9, 200),
                                        ("electron", 3, 100), ("nativebit", 1, 40))]
        with patch.object(win, "measure_idle", side_effect=rows) as measure:
            with redirect_stdout(io.StringIO()):
                report = win.compare_idle(Path("n"), Path("e"), 1000, 2)
        native = call(["n", "--bench-live", "W1", "--idle-ms", "1000"], 1000)
        electron = call(["e", str(win.PEER), "--workload", "W1", "--idle-ms", "1000",
                         "--windows-bench"], 1000)
        self.assertEqual(measure.call_args_list, [native, electron, electron, native])
        self.assertEqual(report["workload"], "W1")
        self.assertEqual(report["idle_ms"], 1000)
        self.assertEqual(report["viewport_px_scale"], (2160, 1400, 2))
        self.assertEqual(report["runs"], rows)
        self.assertEqual(report["median"], {
            "nativebit": {"cpu_pct": 3, "ws_peak_mib": 30},
            "electron": {"cpu_pct": 6, "ws_peak_mib": 150},
        })


if __name__ == "__main__":
    unittest.main()

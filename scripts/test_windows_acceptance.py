"""Cross-platform checks for the Windows acceptance kit. No desktop or GPU needed."""

from __future__ import annotations

import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_windows_host as build
import windows_acceptance as win


def result(engine="nativebit", workload="W2", scale=2):
    w, h, count, progress = win.WORKLOADS[workload]
    return dict(engine=engine, workload=workload, width_px=w * scale, height_px=h * scale,
                scale=scale, warp=False, gpu_compositing="enabled", electron_version="35.0.0",
                samples_ms=[10.0] * count, progress=progress, launch_to_marker_ms=20.0)


class AcceptanceTests(unittest.TestCase):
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


if __name__ == "__main__":
    unittest.main()

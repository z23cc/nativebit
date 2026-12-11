#!/usr/bin/env python3
"""Unit tests for bench/run_bench.py accounting & endpoint invariants (zero external deps)."""

from __future__ import annotations

import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_bench  # noqa: E402


class BenchRunnerTests(unittest.TestCase):
    def test_nearest_rank_percentile(self) -> None:
        vals = [10.0, 20.0, 30.0, 40.0, 50.0, 60.0, 70.0, 80.0, 90.0, 100.0]
        self.assertEqual(run_bench.nearest_rank_percentile(vals, 50), 50.0)
        self.assertEqual(run_bench.nearest_rank_percentile(vals, 90), 90.0)
        self.assertEqual(run_bench.nearest_rank_percentile(vals, 95), 100.0)

    def test_electron_w0_stops_at_first_paint_not_exit(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            fake = Path(td) / "fake_electron.sh"
            fake.write_text(
                "#!/bin/sh\n"
                'printf \'BENCH_JSON:{"workload":"W0","engine":"electron","electron_version":"35.0.0","chromium_version":"134.0","entry_to_first_paint_ms":5.0}\\n\'\n'
                "sleep 0.5\n",
                encoding="utf-8",
            )
            fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
            t0 = time.monotonic()
            res = run_bench.run_electron_w0(str(fake), n_runs=3)
            wall_ms = (time.monotonic() - t0) * 1000.0
            # Must NOT include the 500ms post-paint shutdown delay (even if run 1 pays OS first-exec scan).
            self.assertLess(res["spawn_to_first_paint_p50_ms"], 150.0)
            self.assertLess(res["spawn_to_first_paint_min_ms"], 100.0)
            # Total wall time includes all 3 x 500ms shutdown waits (~1500ms), proving sleep occurred post-stop.
            self.assertGreaterEqual(wall_ms, 1400.0)

    def test_native_w0_rejects_unpresented_timeout(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            fake = Path(td) / "fake_wb.py"
            fake.write_text(
                f"#!{sys.executable}\n"
                "import sys\n"
                'print(\'BENCH_JSON:{"workload":"W0","accepted":true,"presented":false,"spawn_to_first_present_ms":null}\', flush=True)\n'
                "sys.exit(1)\n",
                encoding="utf-8",
            )
            fake.chmod(fake.stat().st_mode | stat.S_IEXEC)
            with self.assertRaises(RuntimeError):
                run_bench.run_live_w0(n_runs=2, bin_path=fake)

    @unittest.skipUnless(sys.platform == "darwin", "macOS proc_pid_rusage test")
    def test_process_tree_accounts_for_exited_worker_cpu(self) -> None:
        # Parent spawns a worker that burns >= 100ms CPU and exits before the final sample.
        script = (
            "import subprocess, sys, time\n"
            "p = subprocess.Popen([sys.executable, '-c', "
            "'import time; t0=time.process_time(); "
            "x=0\\nwhile time.process_time()-t0 < 0.12: x=(x*3+1)&0xffff'])\n"
            "print('READY', flush=True)\n"
            "p.wait()\n"
            "print('DONE_CHILD', flush=True)\n"
            "time.sleep(0.25)\n"
        )
        with subprocess.Popen(
            [sys.executable, "-c", script],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        ) as proc:
            assert proc.stdout is not None
            self.assertIn("READY", proc.stdout.readline())
            tracker = run_bench.ProcessTreeTracker(proc.pid)
            tracker.sample()
            self.assertIn("DONE_CHILD", proc.stdout.readline())
            tracker.sample()
            proc.wait(timeout=5)
        summary = tracker.summary()
        # Must capture the exited worker's >= 120ms CPU (not drop to 0)!
        self.assertGreaterEqual(summary["process_tree_cpu_ms"], 80.0)


if __name__ == "__main__":
    unittest.main()

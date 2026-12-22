#!/usr/bin/env python3
"""Unit tests for bench/run_bench.py accounting, endpoints, and comparisons."""

from __future__ import annotations

import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from typing import Any
from unittest.mock import patch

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


def compare_sample(workload: str, **metrics: Any) -> dict[str, Any]:
    frames = {"W2": 240, "W8": 600, "W3": 120, "W5": 60, "W6": 60}[workload]
    return {
        "valid": True,
        "frames": frames,
        "accepted": frames,
        "node_counts": [100] * frames,
        "text_digests": [f"text-{frame}" for frame in range(frames)],
        "normalized_nbfp_digests": [f"packet-{frame}" for frame in range(frames)],
        "shape_calls": frames,
        "glyph_hits": frames * 2,
        "overlay_digests": [f"overlay-{frame}" for frame in range(frames)],
        "cpu_p95_ms": 10,
        "elapsed_p95_ms": 10,
        "cpu_p99_ms": 12,
        "elapsed_p99_ms": 12,
        **(run_bench.W6_HARD_METRICS if workload == "W6" else {}),
        **metrics,
    }


def tsx_sample(workload: str, **metrics: Any) -> dict[str, Any]:
    frames = run_bench.COMPARE_FRAMES[workload]
    calls = run_bench.COMPARE_TSX_HANDLER_CALLS[workload]
    return compare_sample(
        workload,
        app_handler_calls=[calls] * frames,
        js_entries=[2 * calls] * frames,
        **metrics,
    )


def compare_samples(workload: str) -> dict[str, list[dict[str, Any]]]:
    return {
        "signal": [compare_sample(workload) for _ in range(3)],
        "tsx": [tsx_sample(workload) for _ in range(3)],
    }


class BenchCompareTests(unittest.TestCase):
    def test_w2_uses_p95_medians_and_accepts_equality(self) -> None:
        samples = compare_samples("W2")
        for sample, cpu, elapsed in zip(samples["signal"], (8, 20, 10), (4, 8, 6)):
            sample.update(cpu_p95_ms=cpu, elapsed_p95_ms=elapsed)
        for sample, cpu, elapsed in zip(samples["tsx"], (100, 5, 10), (5, 7, 3)):
            sample.update(cpu_p95_ms=cpu, elapsed_p95_ms=elapsed, cpu_p99_ms=120)

        result = run_bench.compare_verdict("W2", samples, 3)

        self.assertEqual(result["signal"]["status"], "reference")
        self.assertEqual(result["tsx"]["status"], "pass")
        self.assertEqual(result["tsx"]["medians"]["cpu_p99_ms"], 120)
        self.assertEqual(result["tsx"]["gates"], {
            "cpu_p95_ms": {"reference": 10, "actual": 10, "pass": True},
            "elapsed_p95_ms": {"reference": 6, "actual": 5, "pass": True},
        })

    def test_paired_deltas_preserve_round_order_without_changing_the_gate(self) -> None:
        samples = compare_samples("W2")
        for sample, cpu in zip(samples["signal"], (1, 10, 11)):
            sample["cpu_p95_ms"] = cpu
        for sample, cpu in zip(samples["tsx"], (2, 11, 4)):
            sample["cpu_p95_ms"] = cpu

        tsx = run_bench.compare_verdict("W2", samples, 3)["tsx"]

        self.assertEqual(tsx["status"], "pass")
        self.assertEqual(tsx["paired"]["cpu_p95_ms"], {
            "median_delta_ms": 1, "faster": 1, "tied": 0, "slower": 2,
        })
        self.assertEqual(tsx["paired"]["elapsed_p95_ms"], {
            "median_delta_ms": 0, "faster": 0, "tied": 3, "slower": 0,
        })

    def test_w8_fails_on_either_p99_regression(self) -> None:
        keys = ("cpu_p99_ms", "elapsed_p99_ms")
        for slower in keys:
            with self.subTest(slower=slower):
                samples = compare_samples("W8")
                for sample in samples["tsx"]:
                    sample[slower] = 13
                    sample.update(cpu_p95_ms=9, elapsed_p95_ms=9)

                tsx = run_bench.compare_verdict("W8", samples, 3)["tsx"]

                self.assertEqual(tsx["status"], "fail")
                self.assertEqual(tsx["gates"], {
                    key: {"reference": 12, "actual": 13 if key == slower else 12, "pass": key != slower}
                    for key in keys
                })

    def test_node_tolerance_is_inclusive_in_both_directions(self) -> None:
        for nodes, status in [(95, "pass"), (105, "pass"), (94, "invalid"), (106, "invalid")]:
            with self.subTest(nodes=nodes):
                samples = compare_samples("W2")
                samples["tsx"][2]["node_counts"][-1] = nodes

                tsx = run_bench.compare_verdict("W2", samples, 3)["tsx"]

                self.assertEqual(tsx["status"], status)
                if status == "invalid":
                    self.assertEqual(tsx["errors"], [
                        f"round 3: frame 240: {nodes} scene nodes vs 100 in Signal (limit 5%)",
                    ])

    def test_text_mismatch_invalidates_faster_sample(self) -> None:
        samples = compare_samples("W2")
        for sample in samples["tsx"]:
            sample.update(cpu_p95_ms=1, elapsed_p95_ms=1)
        samples["tsx"][1]["text_digests"][16] = "wrong-text"

        result = run_bench.compare_verdict("W2", samples, 3)

        self.assertEqual(result["signal"]["status"], "reference")
        self.assertEqual(result["tsx"]["status"], "invalid")
        self.assertEqual(result["tsx"]["errors"], ["round 2: frame 17: visible text digest differs"])
        self.assertNotIn("gates", result["tsx"])
        self.assertNotIn("paired", result["tsx"])

    def test_compare_mode_alternates_each_round_and_skips_unavailable_tsx(self) -> None:
        def sample(workload: str, implementation: str, _env: dict[str, str]) -> dict[str, Any]:
            if implementation == "tsx":
                return {"status": "unavailable"} if workload == "W8" else tsx_sample(workload)
            return compare_sample(workload)

        sha = "0123456789abcdef0123456789abcdef01234567"
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(run_bench.subprocess, "run"),
            patch.object(run_bench, "collect_disclosure", return_value={}),
            patch.object(run_bench, "cmd_output", side_effect=["bun-version", sha, " M bench/run_bench.py"]),
            patch.object(run_bench, "run_compare_sample", side_effect=sample) as run_sample,
            patch("builtins.print"),
        ):
            output = Path(tmp) / "compare.json"
            self.assertEqual(run_bench.run_compare_mode(output, ["W2", "W8"], 3), 0)
            report = json.loads(output.read_text(encoding="utf-8"))

        self.assertEqual([call.args[:2] for call in run_sample.call_args_list], [
            *(("W2", implementation) for implementation in ("signal", "tsx", "tsx", "signal", "signal", "tsx")),
            *(("W8", implementation) for implementation in ("signal", "tsx", "signal", "signal")),
        ])
        self.assertEqual(report["verdict"], "incomplete")
        self.assertEqual(report["disclosure"]["git_sha"], "0123456-dirty")
        self.assertEqual(report["commit_shas"], {"signal": f"{sha}-dirty", "tsx": f"{sha}-dirty"})
        self.assertEqual(report["round_orders"], {
            "W2": [["signal", "tsx"], ["tsx", "signal"], ["signal", "tsx"]],
            "W8": [["signal"], ["signal"], ["signal"]],
        })
        self.assertEqual(report["workloads"]["W2"]["signal"]["status"], "reference")
        self.assertEqual(report["workloads"]["W2"]["tsx"]["status"], "pass")
        self.assertEqual(report["workloads"]["W8"]["signal"]["status"], "reference")
        self.assertEqual(report["workloads"]["W8"]["tsx"]["status"], "unavailable")

    def test_w3_and_w5_use_their_own_p95_metric(self) -> None:
        for workload, gate in (("W3", "elapsed_p95_ms"), ("W5", "cpu_p95_ms")):
            with self.subTest(workload=workload):
                samples = compare_samples(workload)
                for sample in samples["tsx"]:
                    sample.update(cpu_p95_ms=11, elapsed_p95_ms=11)
                    sample[gate] = 10
                tsx = run_bench.compare_verdict(workload, samples, 3)["tsx"]
                self.assertEqual(tsx["status"], "pass")
                self.assertEqual(tuple(tsx["gates"]), (gate,))

    def test_w6_requires_ime_invariants_in_each_round_even_when_faster(self) -> None:
        for metric, bad in (
            ("discard_ime", 1),
            ("marked_preserved", False),
            ("ime_l1a_l4_dispatches", 1),
        ):
            with self.subTest(metric=metric):
                samples = compare_samples("W6")
                for sample in samples["tsx"]:
                    sample.update(elapsed_p95_ms=1)
                samples["tsx"][1][metric] = bad
                tsx = run_bench.compare_verdict("W6", samples, 3)["tsx"]
                self.assertEqual(tsx["status"], "fail")
                self.assertFalse(tsx["hard_gates"][metric]["pass"])
                self.assertTrue(tsx["gates"]["elapsed_p95_ms"]["pass"])

    def test_editor_overlay_mismatch_invalidates_identical_scene_summaries(self) -> None:
        samples = compare_samples("W5")
        samples["tsx"][1]["overlay_digests"][0] = "caret-missing"
        tsx = run_bench.compare_verdict("W5", samples, 3)["tsx"]
        self.assertEqual(tsx["status"], "invalid")
        self.assertEqual(tsx["errors"], ["round 2: frame 1: text overlay digest differs"])

    def test_tsx_zero_entry_gate_rejects_even_one_entry_without_handler_calls(self) -> None:
        for workload in ("W2", "W3", "W5", "W6"):
            with self.subTest(workload=workload):
                frames = run_bench.COMPARE_FRAMES[workload]
                samples = compare_samples(workload)
                self.assertEqual(run_bench.compare_verdict(workload, samples, 3)["tsx"]["status"], "pass")

                samples["tsx"][1]["js_entries"][-1] = 7
                tsx = run_bench.compare_verdict(workload, samples, 3)["tsx"]
                self.assertEqual(tsx["status"], "invalid")
                self.assertEqual(tsx["errors"], [f"round 2: frame {frames}: 7 JS entries, expected 0"])
                self.assertNotIn("gates", tsx)

    def test_normalized_packet_mismatch_invalidates_faster_sample(self) -> None:
        for workload in run_bench.COMPARE_FRAMES:
            for change in ("zero DrawShape", "scale 1.0", "extra quad", "wrong clear color"):
                with self.subTest(workload=workload, change=change):
                    samples = compare_samples(workload)
                    sample = samples["tsx"][1]
                    sample.update(dict.fromkeys(run_bench.COMPARE_GATES[workload], 1))
                    sample["normalized_nbfp_digests"][-1] = change

                    tsx = run_bench.compare_verdict(workload, samples, 3)["tsx"]
                    self.assertEqual(tsx["status"], "invalid")
                    self.assertEqual(tsx["errors"], [
                        f"round 2: frame {sample['frames']}: normalized NBFP digest differs",
                    ])

    def test_shape_counters_must_match_for_each_sample(self) -> None:
        for metric in ("shape_calls", "glyph_hits"):
            with self.subTest(metric=metric):
                samples = compare_samples("W2")
                samples["tsx"][1][metric] = 0
                tsx = run_bench.compare_verdict("W2", samples, 3)["tsx"]
                self.assertEqual(tsx["status"], "invalid")
                self.assertEqual(tsx["errors"], [
                    f"round 2: {metric}: 0 vs {samples['signal'][1][metric]} in Signal",
                ])

    def test_missing_packet_or_counter_data_invalidates_sample(self) -> None:
        for field in ("normalized_nbfp_digests", "shape_calls", "glyph_hits"):
            with self.subTest(field=field):
                samples = compare_samples("W8")
                del samples["tsx"][0][field]
                self.assertEqual(run_bench.compare_verdict("W8", samples, 3)["tsx"]["status"], "invalid")

    def test_compare_cli_defaults_to_all_five_workloads_and_three_rounds(self) -> None:
        with patch.object(sys, "argv", ["run_bench.py", "--mode", "compare"]), patch.object(
            run_bench, "run_compare_mode", return_value=0
        ) as compare:
            self.assertEqual(run_bench.main(), 0)
        self.assertEqual(compare.call_args.args[1:], (["W2", "W3", "W5", "W6", "W8"], 3))

    def test_tsx_enforces_app_handler_calls_and_reports_w8_js_entries(self) -> None:
        for workload, expected in [("W2", 0), ("W8", 1)]:
            frames = run_bench.COMPARE_FRAMES[workload]
            with self.subTest(workload=workload):
                samples = compare_samples(workload)
                self.assertEqual(run_bench.compare_verdict(workload, samples, 3)["tsx"]["status"], "pass")

                samples["tsx"][1]["app_handler_calls"][9] = expected + 1
                tsx = run_bench.compare_verdict(workload, samples, 3)["tsx"]
                self.assertEqual(tsx["status"], "invalid")
                self.assertEqual(tsx["errors"], [
                    f"round 2: frame 10: {expected + 1} app handler calls, expected {expected}",
                ])

                del samples["tsx"][2]["app_handler_calls"]
                self.assertIn(
                    f"round 3: expected {frames} app handler call counts",
                    run_bench.compare_verdict(workload, samples, 3)["tsx"]["errors"],
                )

    def test_compare_sample_timeout_invalidates_round(self) -> None:
        with patch.object(run_bench.subprocess, "run", side_effect=subprocess.TimeoutExpired("bench_gate", 120)) as run:
            timed_out = run_bench.run_compare_sample("W2", "tsx", {})

        self.assertEqual(run.call_args.kwargs["timeout"], 120)
        samples = compare_samples("W2")
        samples["tsx"][1] = timed_out
        tsx = run_bench.compare_verdict("W2", samples, 3)["tsx"]
        self.assertEqual(tsx["status"], "invalid")
        self.assertEqual(tsx["errors"], ["round 2: bench_gate timed out after 120s"])


if __name__ == "__main__":
    unittest.main()

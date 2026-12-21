#!/usr/bin/env python3
"""Headless tests for the macOS Log Viewer soak harness."""

from __future__ import annotations

import json
import os
import stat
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path
from typing import Any
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import mac_logviewer  # noqa: E402


class CycleMainTests(unittest.TestCase):
    ENTRY_START = (
        "///|\n"
        "fn main {\n"
        "  let app = @app.counter_app()\n"
        "  let init = 0\n"
        "  if @env.args().contains(\"--probe\") {\n"
        "    probe(app)\n"
        "  } else {\n"
    )
    ENTRY_END = "  }\n}\n"
    RUN_BODY = (
        " catch {\n"
        "      err => {\n"
        "        println(@debug.to_string(err))\n"
        "        @env.exit(1)\n"
        "      }\n"
        "    }\n"
        '    println("NATIVEBIT_WINDOW_CLOSED")\n'
    )

    def assert_cycled(self, call: str) -> None:
        body = call + self.RUN_BODY
        self.assertEqual(
            mac_logviewer.cycle_main(self.ENTRY_START + body + self.ENTRY_END, 7),
            self.ENTRY_START
            + "    for _cycle = 0; _cycle < 7; _cycle = _cycle + 1 {\n"
            + textwrap.indent(body, "  ")
            + "    }\n"
            + self.ENTRY_END,
        )

    def test_wraps_run_call_catch_and_close_marker(self) -> None:
        self.assert_cycled('    @host.run(app, init, title="Counter", width=480, height=320)')

    def test_wraps_run_with_commands_call_catch_and_close_marker(self) -> None:
        self.assert_cycled(
            "    @host.run_with_commands(\n"
            "      app, init, @app.commands(),\n"
            '      title="Log Viewer", width=800, height=600,\n'
            "    )"
        )

    def test_signal_counter_reloads_app_each_cycle_and_leaves_probe_alone(self) -> None:
        sdk = mac_logviewer.load_nativebit(Path(__file__).resolve().parents[1])
        source = sdk.template_files("counter")[Path("macos/main.mbt")].decode("utf-8")
        helper, main = source.split("fn main {", 1)
        self.assertIn('let app = @app.Counter::load(platform="macos")', helper)
        body = "    run()" + self.RUN_BODY
        self.assertTrue(main.endswith("    probe()\n  } else {\n" + body + self.ENTRY_END))

        loop = (
            "    for _cycle = 0; _cycle < 7; _cycle = _cycle + 1 {\n"
            + textwrap.indent(body, "  ")
            + "    }\n"
        )
        self.assertEqual(mac_logviewer.cycle_main(source, 7), source.replace(body, loop))

    def test_rejects_missing_call_or_marker(self) -> None:
        for body in ('    println("NATIVEBIT_WINDOW_CLOSED")\n', "    @host.run(app, init)\n"):
            with self.subTest(body=body):
                with self.assertRaises(ValueError):
                    mac_logviewer.cycle_main(self.ENTRY_START + body + self.ENTRY_END, 7)


INTERVAL_MS = 60_000
MIB = 2**20


def soak_records(
    count: int = 30,
    *,
    mode: str = "idle",
    stop: bool = True,
    exit_: bool = True,
    **series: list[int],
) -> list[dict[str, Any]]:
    """Raw app records as the harness stores them: start, `count` samples, stop, exit.

    Flat by default; scroll mode advances scroll events and accepted frames every interval.
    `series` overrides one field per sample (`rss_mib` sets the attached rusage).
    """
    scrolling = mode == "scroll"
    records: list[dict[str, Any]] = [
        {"phase": "start", "seq": 0, "t_ms": 300, "host_ns": 300 * 10**6, "submits": 1,
         "accepted": 1, "scroll_events": 0, "in_flight": 1, "glyph_cache": 20, "live_nodes": -1,
         "usage": {"cpu_ns": 0, "rss_bytes": 90 * MIB, "phys_footprint_bytes": 50 * MIB}},
    ]
    for i in range(1, count + 1):
        record: dict[str, Any] = {
            "phase": "sample", "seq": i, "t_ms": i * INTERVAL_MS, "host_ns": i * INTERVAL_MS * 10**6,
            "submits": 1 + (50 * i if scrolling else 0), "accepted": 1 + (50 * i if scrolling else 0),
            "scroll_events": 50 * i if scrolling else 0, "in_flight": 0, "glyph_cache": 20,
            "live_nodes": -1, "gpu_total_ns": 0,
        }
        record.update({k: v[i - 1] for k, v in series.items() if k != "rss_mib"})
        rss = series["rss_mib"][i - 1] if "rss_mib" in series else 90
        record["usage"] = {"cpu_ns": i * 10**6, "rss_bytes": rss * MIB, "phys_footprint_bytes": 50 * MIB}
        records.append(record)
    end = count * INTERVAL_MS + INTERVAL_MS // 2
    if stop:
        records.append(dict(records[-1], phase="stop", seq=count + 1, t_ms=end))
    if exit_:
        records.append(dict(records[-1], phase="exit", seq=count + 2, t_ms=end))
    return records


class SoakVerdictTests(unittest.TestCase):
    def verdict(self, records: list[dict[str, Any]], mode: str = "idle", expected: int = 30) -> dict[str, Any]:
        samples = mac_logviewer.samples_from_records(records)
        return mac_logviewer.soak_verdict(samples, records, mode, expected, INTERVAL_MS)

    def test_growth_requires_accumulation_beyond_tolerance(self) -> None:
        cases: tuple[tuple[list[float], float, bool], ...] = (
            ([90, 90, 90, 90], 8, False),
            ([90, 94, 98], 8, False),
            ([90, 94, 99], 8, True),
            ([90, 96, 89, 102], 8, False),
            # A single late spike is occupancy, not accumulation.
            ([0] * 29 + [1], 0, False),
            ([float(i) for i in range(30)], 0, True),
            ([0] * 20 + [1] * 10, 0, True),
        )
        for series, tolerance, expected in cases:
            with self.subTest(series=series):
                self.assertEqual(mac_logviewer.growth(series, tolerance), expected)

    def test_floor_rises_only_when_a_gauge_never_drains(self) -> None:
        self.assertFalse(mac_logviewer.floor_rises([0] * 29 + [1]))
        self.assertFalse(mac_logviewer.floor_rises([0, 2, 1, 0, 3] * 6))
        self.assertTrue(mac_logviewer.floor_rises([0] * 10 + [1] * 20))

    def test_flat_full_length_run_passes(self) -> None:
        self.assertEqual(self.verdict(soak_records()), {"warmup_samples": 5, "ok": True, "issues": []})

    def test_scroll_with_progress_every_interval_passes(self) -> None:
        verdict = self.verdict(soak_records(mode="scroll"), mode="scroll")
        self.assertEqual(verdict, {"warmup_samples": 5, "ok": True, "issues": []})

    def test_early_exit_without_samples_fails(self) -> None:
        verdict = self.verdict(soak_records(0))
        self.assertFalse(verdict["ok"])
        self.assertEqual(verdict["issues"], ["ran 0 of 30 sample intervals"])

    def test_short_run_fails(self) -> None:
        self.assertIn("ran 12 of 30 sample intervals", self.verdict(soak_records(12))["issues"])

    def test_repeated_or_late_telemetry_fails(self) -> None:
        records = soak_records()
        # Interval 8 reused the previous record; interval 20 arrived two periods late.
        records[8] = dict(records[7], host_ns=records[8]["host_ns"])
        records[20]["t_ms"] += INTERVAL_MS
        verdict = self.verdict(records)
        # The repeat also breaks continuity for the next record; the late one leaves no gap after it.
        self.assertEqual(
            verdict["issues"],
            ["4 sample intervals without fresh on-time telemetry (seq [7, 9, 20, 21])"],
        )

    def test_stalled_scroll_and_frozen_submissions_fail(self) -> None:
        # The review's run: 30 samples, scroll events stuck at 10, one accepted frame.
        stuck = soak_records(mode="scroll", scroll_events=[10] * 30, accepted=[1] * 30, submits=[1] * 30)
        verdict = self.verdict(stuck, mode="scroll")
        self.assertFalse(verdict["ok"])
        self.assertEqual(
            verdict["issues"],
            [
                "no new scroll events in 29 of 30 scroll intervals",
                "no new accepted frames in 30 of 30 scroll intervals",
            ],
        )

    def test_occlusion_is_reported_without_excusing_a_stalled_interval(self) -> None:
        records = soak_records(mode="scroll")
        records[8]["occluded"] = True
        records[8]["accepted"] = records[7]["accepted"]
        verdict = self.verdict(records, mode="scroll")
        self.assertFalse(verdict["ok"])
        self.assertEqual(verdict["occluded_samples"], [8])
        self.assertEqual(verdict["issues"], ["no new accepted frames in 1 of 30 scroll intervals"])

    def test_scroll_without_events_fails(self) -> None:
        verdict = self.verdict(soak_records(), mode="scroll")
        self.assertEqual(verdict["issues"], ["no synthetic scroll event reached the window"])

    def test_sustained_rss_growth_fails(self) -> None:
        rss = [90] * 5 + [90 + i for i in range(25)]
        self.assertEqual(self.verdict(soak_records(rss_mib=rss))["issues"], ["rss_mib grows 90.0 -> 114.0"])

    def test_counter_growth_after_warmup_fails(self) -> None:
        cache = [20] * 10 + [21] * 10 + [22] * 10
        self.assertEqual(self.verdict(soak_records(glyph_cache=cache))["issues"], ["glyph_cache grows 20 -> 22"])

    def test_transient_in_flight_passes_and_undrained_in_flight_fails(self) -> None:
        self.assertTrue(self.verdict(soak_records(in_flight=[0] * 29 + [1]))["ok"])
        self.assertTrue(self.verdict(soak_records(in_flight=[0, 1, 2, 0, 1] * 6))["ok"])
        verdict = self.verdict(soak_records(in_flight=[0] * 10 + [1] * 20))
        self.assertEqual(verdict["issues"], ["in_flight never drains: floor 0 -> 1"])

    def test_unavailable_live_nodes_are_ignored(self) -> None:
        self.assertTrue(self.verdict(soak_records(live_nodes=[-1] * 15 + [16] * 15))["ok"])

    def test_idle_submits_after_warmup_fail(self) -> None:
        submits = [1] * 28 + [2, 3]
        verdict = self.verdict(soak_records(submits=submits))
        self.assertEqual(verdict["issues"], ["idle window submitted 2 frames after warm-up"])

    def test_missing_stop_and_exit_fail(self) -> None:
        verdict = self.verdict(soak_records(stop=False, exit_=False))
        self.assertEqual(
            verdict["issues"],
            [
                "missing stop record (run loop did not finish)",
                "missing exit record (window did not close cleanly)",
            ],
        )

    def test_samples_pair_each_record_with_its_own_usage(self) -> None:
        samples = mac_logviewer.samples_from_records(soak_records(3, mode="scroll"))
        self.assertEqual([s["app_seq"] for s in samples], [1, 2, 3])
        self.assertTrue(all(s["fresh"] for s in samples))
        self.assertEqual([s["d_scroll_events"] for s in samples], [50, 50, 50])
        self.assertEqual(samples[1]["cpu_pct"], round(100.0 * 10**6 / (INTERVAL_MS * 10**6), 3))


class RecomputeTests(unittest.TestCase):
    def test_last_exit_zero_cannot_hide_sustained_growth(self) -> None:
        exits = [
            {"phase": "exit", "in_flight": 0, "live_nswindows": 0,
             "rss_bytes": 90 * MIB, "phys_footprint_bytes": (50 + i) * MIB}
            for i in range(100)
        ]
        exits[-1]["phys_footprint_bytes"] = 0
        verdict = mac_logviewer.windows_verdict(exits, 100, 0)
        self.assertFalse(verdict["ok"])
        self.assertEqual(verdict["missing_memory_samples"], {"phys_footprint_bytes": 1})
        self.assertIn(f"phys_footprint_bytes grows {60 * MIB} -> {148 * MIB} across windows", verdict["issues"])
        for record in exits[:-1]:
            record["phys_footprint_bytes"] = 50 * MIB
        self.assertTrue(mac_logviewer.windows_verdict(exits, 100, 0)["ok"])

    def test_soak_zero_readings_do_not_move_the_baseline_or_mask_growth(self) -> None:
        for rss, ok in (([90] * 30, True), (list(range(90, 120)), False)):
            rss[5] = rss[-1] = 0
            records = soak_records(rss_mib=rss)
            samples = mac_logviewer.samples_from_records(records)
            verdict = mac_logviewer.soak_verdict(samples, records, "idle", 30, INTERVAL_MS)
            self.assertEqual(verdict["ok"], ok)
            self.assertEqual(verdict["missing_memory_samples"], {"rss_mib": 2})

    def test_missing_usage_field_does_not_discard_the_other_metric(self) -> None:
        records = soak_records()
        del records[-3]["usage"]["rss_bytes"]
        samples = mac_logviewer.samples_from_records(records)
        self.assertEqual(samples[-1]["phys_footprint_mib"], 50.0)
        verdict = mac_logviewer.soak_verdict(samples, records, "idle", 30, INTERVAL_MS)
        self.assertTrue(verdict["ok"])
        self.assertEqual(verdict["missing_memory_samples"], {"rss_mib": 1})

    def test_missing_memory_cannot_certify_a_window_series(self) -> None:
        exits = [{"phase": "exit", "in_flight": 0, "live_nswindows": 0,
                  "rss_bytes": None, "phys_footprint_bytes": 0} for _ in range(100)]
        verdict = mac_logviewer.windows_verdict(exits, 100, None)
        self.assertFalse(verdict["ok"])
        self.assertEqual(verdict["missing_memory_samples"], {"rss_bytes": 90, "phys_footprint_bytes": 90})

    def test_build_only_is_not_a_completed_soak(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "build.json"
            path.write_text('{"modes": {}}', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "no recorded modes"):
                mac_logviewer.recompute(path, None, 30, 60, 100)

    def test_process_readings_keep_their_minute_when_the_app_seq_lags(self) -> None:
        records = soak_records(2, in_flight=[1, 0])
        for record in records:
            record.pop("usage", None)
        legacy = [{"minute": i, "app_seq": i - 1, "rss_mib": 100 + i} for i in (1, 2)]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "legacy.json"
            path.write_text(json.dumps({"modes": {"idle": {"records": records, "samples": legacy}}}))
            samples = mac_logviewer.recompute(path, None, 2, 60, 1)["idle"]["samples"]
            self.assertEqual([(s["in_flight"], s["rss_mib"]) for s in samples], [(1, 101), (0, 102)])

    def test_final_teardown_requires_a_drained_gpu_and_no_native_window(self) -> None:
        record = {"phase": "exit", "in_flight": 0, "live_nswindows": 0}
        self.assertTrue(mac_logviewer.windows_verdict([record], 1, 0)["ok"])
        for key in ("in_flight", "live_nswindows"):
            self.assertFalse(mac_logviewer.windows_verdict([{**record, key: 1}], 1, 0)["ok"])

    def test_recomputes_result_json_and_raw_log(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stuck = soak_records(mode="scroll", scroll_events=[10] * 30, accepted=[1] * 30)
            result = {
                "config": {"minutes": 30, "interval_s": 60, "windows": 2},
                "modes": {
                    "scroll": {"exit_code": 0, "records": stuck, "samples": []},
                    "windows": {"exit_code": 0, "cycles": [{"live_windows": 0}]},
                },
            }
            path = root / "result.json"
            path.write_text(json.dumps(result), encoding="utf-8")
            out = mac_logviewer.recompute(path, None, 1, 1, 1)
            self.assertFalse(out["scroll"]["verdict"]["ok"])
            self.assertEqual(out["windows"]["verdict"]["issues"], ["1 of 2 windows closed"])

            log = root / "idle.log"
            lines = ["launched"] + [
                mac_logviewer.TELEMETRY_PREFIX + json.dumps({k: v for k, v in r.items() if k != "usage"})
                for r in soak_records(0)
            ]
            log.write_text("\n".join(lines) + "\n", encoding="utf-8")
            verdict = mac_logviewer.recompute(log, None, 30, 60, 1)["idle"]["verdict"]
            self.assertEqual(verdict["issues"], ["ran 0 of 30 sample intervals"])


FAKE_APP = """\
import json
import os
import time

interval_ms = int(os.environ["NATIVEBIT_TELEMETRY_MS"])
close_ms = int(os.environ["NATIVEBIT_BENCH_CLOSE_MS"])
scroll = int(os.environ.get("NATIVEBIT_BENCH_SCROLL", "0"))


def emit(phase, seq, elapsed_ms, live_windows, scroll_events):
    closed = phase == "exit"
    print("NATIVEBIT_TELEMETRY " + json.dumps({
        "v": 1,
        "phase": phase,
        "seq": seq,
        "t_ms": elapsed_ms,
        "app_windows": 0 if closed else 1,
        "live_windows": live_windows,
        "in_flight": 0,
        "live_nodes": -1,
        "submits": 1 + scroll_events,
        "accepted": 1 + scroll_events,
        "gpu_total_ns": 1000 * scroll_events,
        "scroll_events": scroll_events,
    }), flush=True)


print("fake app launched", flush=True)
print("NATIVEBIT_TELEMETRY {", flush=True)
for cycle in range(cycles):
    start = time.monotonic()
    remaining_windows = cycle if leak else 0
    emit("start", 0, 0, remaining_windows + 1, 0)
    seq = 1
    for elapsed_ms in range(interval_ms, close_ms, interval_ms):
        time.sleep(max(0, start + elapsed_ms / 1000 - time.monotonic()))
        emit("sample", seq, elapsed_ms, remaining_windows + 1, seq if scroll else 0)
        seq += 1
    time.sleep(max(0, start + close_ms / 1000 - time.monotonic()))
    scroll_events = seq - 1 if scroll else 0
    emit("stop", seq, close_ms, remaining_windows + 1, scroll_events)
    if not (omit_last_exit and cycle == cycles - 1):
        emit("exit", seq + 1, close_ms, remaining_windows, scroll_events)
"""


class AppProcessTests(unittest.TestCase):
    def setUp(self) -> None:
        tempdir = tempfile.TemporaryDirectory()
        self.addCleanup(tempdir.cleanup)
        self.project = Path(tempdir.name)

    def fake_app(self, *, cycles: int = 1, leak: bool = False, omit_last_exit: bool = False) -> Path:
        binary = self.project / "fake_app.py"
        binary.write_text(
            f"#!{sys.executable}\ncycles = {cycles}\nleak = {leak!r}\n"
            f"omit_last_exit = {omit_last_exit!r}\n" + FAKE_APP,
            encoding="utf-8",
        )
        binary.chmod(binary.stat().st_mode | stat.S_IEXEC)
        return binary

    def test_stop_on_stall_is_opt_in_and_only_for_scroll(self) -> None:
        key = "NATIVEBIT_BENCH_STOP_ON_STALL"
        with patch.dict(os.environ, {key: "1"}):
            self.assertNotIn(key, mac_logviewer.bench_env(1000, 3000, 40))
            self.assertNotIn(key, mac_logviewer.bench_env(1000, 3000, 0, stop_on_stall=True))
            self.assertEqual(mac_logviewer.bench_env(1000, 3000, 40, stop_on_stall=True)[key], "1")

    def test_app_process_collects_records_and_preserves_stdout(self) -> None:
        log = self.project / "app.log"
        env = mac_logviewer.bench_env(1000, 15, 0)
        app = mac_logviewer.AppProcess(self.fake_app(), self.project, env, log)

        self.assertEqual(app.finish(timeout_s=5), 0)
        self.assertEqual([record["phase"] for record in app.records], ["start", "stop", "exit"])
        self.assertEqual(app.latest(), app.records[-1])
        self.assertTrue(all(record["host_ns"] > 0 for record in app.records))
        self.assertIn("fake app launched\nNATIVEBIT_TELEMETRY {\n", log.read_text(encoding="utf-8"))
        assert app.proc.stdout is not None
        self.assertTrue(app.proc.stdout.closed, "finish should close its stdout pipe")

    def test_run_soak_collects_periodic_samples_and_clean_exit(self) -> None:
        result = mac_logviewer.run_soak(
            self.fake_app(), self.project, self.project, "scroll",
            minutes=0.05, interval_s=1, scroll_pt=40,
        )

        self.assertEqual(result["exit_code"], 0)
        self.assertEqual(
            [record["phase"] for record in result["records"]],
            ["start", "sample", "sample", "sample", "stop", "exit"],
        )
        self.assertEqual(result["records"][-1]["t_ms"], 3500)
        self.assertEqual(
            [
                (sample["app_phase"], sample["app_t_ms"], sample["scroll_events"])
                for sample in result["samples"]
            ],
            [("sample", 1000, 1), ("sample", 2000, 2), ("sample", 3000, 3)],
        )
        self.assertEqual(result["verdict"], {"warmup_samples": 1, "ok": True, "issues": []})

    def test_run_windows_counts_every_exit(self) -> None:
        result = mac_logviewer.run_windows(
            self.fake_app(cycles=3), self.project, self.project, cycles=3, close_ms=15,
        )

        self.assertEqual(result["exit_code"], 0)
        self.assertEqual(
            [(cycle["seq"], cycle["t_ms"], cycle["live_windows"]) for cycle in result["cycles"]],
            [(2, 15, 0)] * 3,
        )
        self.assertEqual(result["verdict"], {"ok": True, "issues": []})

    def test_run_windows_fails_when_an_exit_is_missing(self) -> None:
        result = mac_logviewer.run_windows(
            self.fake_app(cycles=3, omit_last_exit=True), self.project, self.project,
            cycles=3, close_ms=15,
        )

        self.assertEqual(result["exit_code"], 0)
        self.assertEqual(len(result["cycles"]), 2)
        self.assertEqual(result["verdict"], {"ok": False, "issues": ["2 of 3 windows closed"]})

    def test_run_windows_fails_when_live_windows_accumulate(self) -> None:
        result = mac_logviewer.run_windows(
            self.fake_app(cycles=3, leak=True), self.project, self.project, cycles=3, close_ms=15,
        )

        self.assertEqual(result["exit_code"], 0)
        self.assertEqual([cycle["live_windows"] for cycle in result["cycles"]], [0, 1, 2])
        self.assertEqual(
            result["verdict"],
            {"ok": False, "issues": ["live_windows = 3 at the start of the last window"]},
        )


if __name__ == "__main__":
    unittest.main()

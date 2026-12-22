"""Exercise the offline iOS admission gate with synthetic exporter records."""

from contextlib import redirect_stderr, redirect_stdout
import io
from itertools import accumulate
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_ios_admission as admission


def passing_run(run_index=1, *, fast_intervals=90, slow_intervals=0):
    start = 100 + 2 * (run_index - 1)
    deltas = [1 / 120] * fast_intervals + [1 / 60] * slow_intervals
    timestamps = list(accumulate(deltas, initial=start))
    targets = [stamp + delta for stamp, delta in zip(timestamps, deltas + [1 / 120])]
    tick_count = len(timestamps)
    checks = 2 * tick_count + 1
    conditions = {"maximum_fps": 120, "low_power": False, "thermal": "nominal"}
    return {
        "schema": "nativebit.ios_admission.run.v1",
        "session": "619F0A8F-B0CB-4E3C-A498-C3ABEA3AC324",
        "run_index": run_index,
        "status": "completed",
        "end_reason": "decelerated",
        "metric": "CADisplayLink callback cadence; not presentation rate",
        "device": {
            "machine": "iPhone17,1",
            "system_version": "18.0",
            "simulator": False,
            "ios_app_on_mac": False,
        },
        "build": {
            "bundle_version": "1",
            "commit": "a" * 40,
            "env_c_patched_sha256": "b" * 64,
        },
        "requested_fps": {"min": 60, "max": 120, "preferred": 120},
        "start": {"t": start, "conditions": conditions.copy()},
        "end": {"t": targets[-1], "conditions": conditions.copy()},
        "scroll": {"start_offset_y": 0, "max_displacement_pt": 360},
        "composition": {
            "marked_at_start": True,
            "marked_at_end": True,
            "checks": checks,
            "present": checks,
            "first_loss": None,
        },
        "observers": {
            "end": 1,
            "keyboard": 0,
            "scroll": tick_count,
            "selection": 0,
            "text": 0,
            "tick": tick_count,
        },
        "ticks": {"timestamp": timestamps, "target": targets},
    }


class IOSAdmissionTests(unittest.TestCase):
    def setUp(self):
        self.runs = [passing_run(index) for index in range(1, 4)]

    def assert_rejected(self, verdict, reason):
        self.assertFalse(verdict["pass"])
        self.assertTrue(any(reason in detail for detail in verdict["reasons"]), verdict["reasons"])

    def assert_session_rejected(self, runs, reason):
        verdict = admission.evaluate(runs)
        self.assertEqual([run["pass"] for run in verdict["runs"]], [True, True, True])
        self.assert_rejected(verdict, reason)

    def test_three_passing_runs_admit_session(self):
        verdict = admission.evaluate(self.runs)
        self.assertTrue(verdict["pass"], verdict["reasons"])
        self.assertEqual(verdict["streak"], [1, 2, 3])
        self.assertEqual(verdict["runs_passed"], 3)

    def test_cli_prints_pass_and_writes_json_verdict(self):
        with TemporaryDirectory() as folder:
            session = Path(folder) / "session.jsonl"
            output = Path(folder) / "verdict.json"
            session.write_text("".join(json.dumps(run) + "\n" for run in self.runs),
                               encoding="utf-8")
            stdout = io.StringIO()
            with redirect_stdout(stdout):
                self.assertEqual(admission.main([str(session), "--json-out", str(output)]), 0)
            self.assertTrue(stdout.getvalue().startswith("IOS_ADMISSION_PASS "))
            self.assertEqual(json.loads(output.read_text(encoding="utf-8")),
                             admission.evaluate(self.runs))

    def test_verdict_cannot_replace_raw_evidence(self):
        with TemporaryDirectory() as folder:
            source = Path(folder) / "session.jsonl"
            raw = "".join(json.dumps(run) + "\n" for run in self.runs)
            source.write_text(raw, encoding="utf-8")
            with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as raised:
                admission.main([str(source), "--json-out", str(source)])
            self.assertEqual(raised.exception.code, 2)
            self.assertEqual(source.read_text(encoding="utf-8"), raw)

    def test_rejects_incomplete_and_replayed_runs(self):
        for mutation in ("build", "version", "loss", "timestamps"):
            with self.subTest(mutation=mutation):
                runs = [passing_run(i) for i in range(1, 4)]
                for run in runs:
                    if mutation == "build":
                        del run["build"]
                    elif mutation == "version":
                        del run["device"]["system_version"]
                    elif mutation == "loss":
                        run["composition"]["first_loss"] = "tick"
                    else:
                        run["ticks"] = runs[0]["ticks"]
                self.assertFalse(admission.evaluate(runs)["pass"])

    def test_three_consecutive_passes_after_failure_admit_session(self):
        runs = self.runs + [passing_run(4)]
        runs[0]["scroll"]["max_displacement_pt"] = 0
        verdict = admission.evaluate(runs)
        self.assertTrue(verdict["pass"], verdict["reasons"])
        self.assertEqual(verdict["streak"], [2, 3, 4])

    def test_failed_run_resets_streak(self):
        runs = self.runs + [passing_run(4), passing_run(5)]
        runs[2]["scroll"]["max_displacement_pt"] = 0
        verdict = admission.evaluate(runs)
        self.assert_rejected(verdict, "longest consecutive passing streak 2 < 3")
        self.assertEqual(verdict["runs_passed"], 4)
        self.assertEqual(verdict["streak"], [1, 2])

    def test_aborted_run_resets_streak(self):
        runs = self.runs + [passing_run(4), passing_run(5)]
        runs[2]["status"] = "aborted"
        runs[2]["end_reason"] = "background"
        verdict = admission.evaluate(runs)
        self.assert_rejected(verdict, "longest consecutive passing streak 2 < 3")
        self.assert_rejected(verdict["runs"][2], "run aborted")
        self.assertEqual(verdict["runs_passed"], 4)

    def test_composition_must_remain_marked(self):
        for field, value, reason in [
            ("present", 182, "composition present 182/183"),
            ("marked_at_start", False, "composition not marked at run start"),
            ("marked_at_end", False, "composition not marked at run end"),
        ]:
            with self.subTest(field=field):
                run = passing_run()
                run["composition"][field] = value
                if field == "present":
                    run["composition"]["first_loss"] = "tick"
                self.assert_rejected(admission.evaluate_run(run), reason)

    def test_minimum_of_sixty_intervals(self):
        for count in (59, 60):
            with self.subTest(intervals=count):
                verdict = admission.evaluate_run(passing_run(fast_intervals=count))
                self.assertEqual(verdict["intervals"], count)
                if count == 59:
                    self.assert_rejected(verdict, "59 intervals < 60")
                else:
                    self.assertTrue(verdict["pass"], verdict["reasons"])

    def test_minimum_of_eighty_percent_fast_intervals(self):
        for fast_count in (79, 80):
            with self.subTest(fast_intervals=fast_count):
                run = passing_run(fast_intervals=fast_count, slow_intervals=100 - fast_count)
                verdict = admission.evaluate_run(run)
                self.assertEqual(verdict["intervals"], 100)
                self.assertEqual(verdict["fast_intervals"], fast_count)
                self.assertEqual(verdict["fast_share"], fast_count / 100)
                if fast_count == 79:
                    self.assert_rejected(verdict, "fast share")
                else:
                    self.assertTrue(verdict["pass"], verdict["reasons"])

    def test_zero_or_negative_tick_delta_fails(self):
        for delta in (0, -1 / 120):
            with self.subTest(delta=delta):
                run = passing_run()
                timestamps = run["ticks"]["timestamp"]
                timestamps[1] = timestamps[0] + delta
                self.assert_rejected(admission.evaluate_run(run), "non-increasing tick timestamps")

    def test_screen_must_report_120_hz_at_start_and_end(self):
        for endpoint in ("start", "end"):
            with self.subTest(endpoint=endpoint):
                run = passing_run()
                run[endpoint]["conditions"]["maximum_fps"] = 60
                self.assert_rejected(admission.evaluate_run(run), "screen maximum 60 Hz < 120 Hz")

    def test_low_power_and_serious_thermal_state_are_reported(self):
        conditions = {"maximum_fps": 120, "low_power": True, "thermal": "serious"}
        run = passing_run()
        for endpoint in ("start", "end"):
            run[endpoint]["conditions"] = conditions.copy()
        verdict = admission.evaluate_run(run)
        self.assertTrue(verdict["pass"], verdict["reasons"])
        self.assertEqual(verdict["conditions"], {"start": conditions, "end": conditions})

    def test_session_requires_physical_ios_device(self):
        for field, value, reason in [
            ("simulator", True, "not a physical device"),
            ("ios_app_on_mac", True, "iOS app on Mac"),
            ("machine", "x86_64", "is not an iPhone/iPad identifier"),
            ("machine", "synthetic", "is not an iPhone/iPad identifier"),
        ]:
            with self.subTest(field=field, value=value):
                runs = [passing_run(index) for index in range(1, 4)]
                for run in runs:
                    run["device"][field] = value
                self.assert_session_rejected(runs, reason)

    def test_session_ids_must_match(self):
        for value in ("another-session", [], None):
            with self.subTest(session=value):
                runs = [dict(run) for run in self.runs]
                runs[1]["session"] = value
                self.assert_session_rejected(runs, "expected one non-empty session id")

    def test_run_indices_must_be_contiguous_and_ordered(self):
        for indices in [(1, 2, 4), (1, 2, 2), (1, 3, 2), (True, 2, 3)]:
            with self.subTest(indices=indices):
                for run, index in zip(self.runs, indices):
                    run["run_index"] = index
                self.assert_session_rejected(self.runs, "run_index must be 1..3 in order")

    def test_run_windows_cannot_overlap(self):
        self.runs[0]["end"]["t"] = self.runs[1]["start"]["t"] + 0.01
        self.assert_session_rejected(self.runs, "run windows overlap")

    def test_device_and_build_records_must_match(self):
        for record, field, value in [
            ("device", "system_version", "18.1"),
            ("build", "bundle_version", "2"),
        ]:
            with self.subTest(record=record):
                runs = [passing_run(index) for index in range(1, 4)]
                runs[1][record][field] = value
                self.assert_session_rejected(runs, f"{record} record differs between runs")

    def test_conditions_require_low_power_thermal_and_maximum_fps(self):
        for endpoint in ("start", "end"):
            for field, reason in [
                ("low_power", "low_power missing"),
                ("thermal", "thermal state 'unknown'"),
                ("maximum_fps", "maximum_fps missing"),
            ]:
                with self.subTest(endpoint=endpoint, field=field):
                    run = passing_run()
                    conditions = run[endpoint]["conditions"]
                    if field == "thermal":
                        conditions[field] = "unknown"
                    else:
                        del conditions[field]
                    self.assert_rejected(admission.evaluate_run(run), f"{endpoint}: {reason}")

    def test_missing_ticks_and_observer_count_mismatch(self):
        run = passing_run()
        del run["ticks"]
        self.assert_rejected(admission.evaluate_run(run), "raw tick timestamps missing")

        run = passing_run()
        run["observers"]["tick"] -= 1
        self.assert_rejected(admission.evaluate_run(run), "tick observer count")

    def test_observers_must_account_for_every_composition_check(self):
        for changes in ({"keyboard": -1, "text": 1}, {"end": True}, {"end": 0, "text": 1},
                        {"scroll": 0, "selection": 91}, {"selection": 1}):
            with self.subTest(changes=changes):
                run = passing_run()
                run["observers"].update(changes)
                self.assert_rejected(admission.evaluate_run(run), "observer")
        run = passing_run()
        del run["observers"]["keyboard"]
        self.assert_rejected(admission.evaluate_run(run), "observer")

    def test_incomplete_or_unpaired_targets_break_the_streak(self):
        for value in ([], [False] * 91, self.runs[1]["ticks"]["timestamp"]):
            with self.subTest(first=value[:1]):
                self.runs[1]["ticks"]["target"] = value
                verdict = admission.evaluate(self.runs)
                self.assertFalse(verdict["pass"])
                self.assert_rejected(verdict["runs"][1], "target")

    def test_completed_drag_cannot_have_an_abort_reason(self):
        run = passing_run()
        run["end_reason"] = "drag_end"
        self.assertTrue(admission.evaluate_run(run)["pass"])
        run["end_reason"] = "resign_active"
        self.assert_rejected(admission.evaluate_run(run), "end_reason")

    def test_displacement_must_be_positive(self):
        run = passing_run()
        run["scroll"]["max_displacement_pt"] = 0
        self.assert_rejected(admission.evaluate_run(run), "scroll displacement 0 not > 0")

    def test_schema_must_match(self):
        run = passing_run()
        run["schema"] = "nativebit.ios_admission.run.v2"
        self.assert_rejected(admission.evaluate_run(run), "schema 'nativebit.ios_admission.run.v2'")

    def test_load_jsonl_accepts_blank_lines_and_log_prefix(self):
        first, second = self.runs[:2]
        with TemporaryDirectory() as folder:
            path = Path(folder) / "session.jsonl"
            path.write_text(f"\n{json.dumps(first)}\n  \nIOS_ADMISSION_RUN {json.dumps(second)}\n",
                            encoding="utf-8")
            self.assertEqual(admission.load_jsonl(path), [first, second])

    def test_load_jsonl_rejects_invalid_json(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "session.jsonl"
            path.write_text(f"{json.dumps(self.runs[0])}\nIOS_ADMISSION_RUN {{\n", encoding="utf-8")
            with self.assertRaisesRegex(SystemExit, r"IOS_ADMISSION_FAIL .*session\.jsonl:2: invalid JSON"):
                admission.load_jsonl(path)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Offline iOS admission gate (`docs/phase5-spec.md` §8).

Reads the JSONL session exported by the probe's "IME / Hz" page
(`Documents/ios_admission/<session>.jsonl`, one record per scroll run) and decides the gate from
the raw CADisplayLink timestamps, never from summaries the device computed. Needs no Xcode.

A run passes when it completed (was not cut short), its scroll displacement is > 0, marked text
was present at start, at end and at every observer check, it has >= 60 valid intervals (raw
timestamp deltas, any delta <= 0 invalidates the run), >= 80% of them are <= 1/110 s, and the
screen reported >= 120 Hz at start and end. The gate passes on three consecutive passing runs of
one session on a physical device; any failing or aborted run resets the streak. Low power mode and
thermal state are required fields and reported, not gated. Callback cadence is not presentation
rate.

Usage: check_ios_admission.py SESSION.jsonl [--json-out VERDICT.json]
Prints `IOS_ADMISSION_PASS ...` (exit 0) or `IOS_ADMISSION_FAIL ...` (exit 1).
"""

from __future__ import annotations

import argparse
import json
import math
import pathlib
import sys
from typing import TypeGuard

RUN_SCHEMA = "nativebit.ios_admission.run.v1"
REQUIRED_STREAK = 3
MIN_INTERVALS = 60
FAST_INTERVAL_S = 1.0 / 110.0
MIN_FAST_SHARE = 0.80
MIN_SCREEN_FPS = 120
OBSERVER_SOURCES = ("tick", "scroll", "text", "selection", "keyboard", "end")
THERMAL_STATES = ("nominal", "fair", "serious", "critical")
METRIC_NOTE = "CADisplayLink callback cadence; not presentation rate"


def _num(value: object) -> TypeGuard[int | float]:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def _conditions_errors(where: str, cond) -> list[str]:
    if not isinstance(cond, dict):
        return [f"{where}: conditions missing"]
    errors = []
    if not _num(cond.get("maximum_fps")):
        errors.append(f"{where}: maximum_fps missing")
    if not isinstance(cond.get("low_power"), bool):
        errors.append(f"{where}: low_power missing")
    if cond.get("thermal") not in THERMAL_STATES:
        errors.append(f"{where}: thermal state {cond.get('thermal')!r} not one of {THERMAL_STATES}")
    return errors


def evaluate_run(run: dict) -> dict:
    """Recomputes one run's metrics from raw fields; `reasons` is empty when the run passes."""
    reasons: list[str] = []
    if run.get("schema") != RUN_SCHEMA:
        reasons.append(f"schema {run.get('schema')!r} != {RUN_SCHEMA}")
    if run.get("status") != "completed":
        reasons.append(f"run {run.get('status', 'missing')} ({run.get('end_reason', '?')})")
    elif run.get("end_reason") not in ("decelerated", "drag_end"):
        reasons.append(f"completed run has invalid end_reason {run.get('end_reason')!r}")

    start, end = run.get("start") or {}, run.get("end") or {}
    if not (_num(start.get("t")) and _num(end.get("t")) and end["t"] >= start["t"]):
        reasons.append("start/end time missing or reversed")
    reasons += _conditions_errors("start", start.get("conditions"))
    reasons += _conditions_errors("end", end.get("conditions"))
    fps = [c.get("maximum_fps") for c in (start.get("conditions"), end.get("conditions"))
           if isinstance(c, dict) and _num(c.get("maximum_fps"))]
    if fps and min(fps) < MIN_SCREEN_FPS:
        reasons.append(f"screen maximum {min(fps)} Hz < {MIN_SCREEN_FPS} Hz")

    displacement = (run.get("scroll") or {}).get("max_displacement_pt")
    if not _num(displacement) or displacement <= 0:
        reasons.append(f"scroll displacement {displacement!r} not > 0")

    comp = run.get("composition") or {}
    checks, present = comp.get("checks"), comp.get("present")
    if comp.get("marked_at_start") is not True:
        reasons.append("composition not marked at run start")
    if comp.get("marked_at_end") is not True:
        reasons.append("composition not marked at run end")
    if not (type(checks) is int and type(present) is int and checks > 0
            and present == checks and comp.get("first_loss") is None):
        reasons.append(f"composition present {present!r}/{checks!r} observer checks "
                       f"(first loss: {comp.get('first_loss')})")

    # The recorder increments exactly one source and one composition check per observation.
    observers = run.get("observers")
    if not isinstance(observers, dict) or not all(
        type(observers.get(key)) is int and observers[key] >= 0 for key in OBSERVER_SOURCES
    ):
        reasons.append("observer counts missing or invalid")
    elif (observers["end"] != 1 or observers["scroll"] == 0
          or sum(observers[key] for key in OBSERVER_SOURCES) != checks):
        reasons.append("observer counts disagree with scroll, end or composition checks")

    ticks = run.get("ticks") or {}
    stamps = ticks.get("timestamp")
    targets = ticks.get("target")
    intervals: list[float] = []
    if not (isinstance(stamps, list) and all(_num(t) for t in stamps)):
        reasons.append("raw tick timestamps missing")
    else:
        intervals = [b - a for a, b in zip(stamps, stamps[1:])]
        if any(d <= 0 for d in intervals):
            reasons.append("non-increasing tick timestamps")
        if (not isinstance(targets, list) or len(targets) != len(stamps)
                or not all(_num(t) and t > stamp for t, stamp in zip(targets, stamps))):
            reasons.append("tick target timestamps missing or inconsistent")
        ticks_seen = observers.get("tick") if isinstance(observers, dict) else None
        if ticks_seen != len(stamps):
            reasons.append(f"tick observer count {ticks_seen!r} disagrees with "
                           f"{len(stamps)} timestamps")
    fast = sum(1 for d in intervals if 0 < d <= FAST_INTERVAL_S)
    share = fast / len(intervals) if intervals else 0.0
    if len(intervals) < MIN_INTERVALS:
        reasons.append(f"{len(intervals)} intervals < {MIN_INTERVALS}")
    if share < MIN_FAST_SHARE:
        reasons.append(f"fast share {share:.3f} < {MIN_FAST_SHARE} (<= 1/110 s: {fast}/{len(intervals)})")

    return {
        "run_index": run.get("run_index"),
        "status": run.get("status"),
        "end_reason": run.get("end_reason"),
        "displacement_pt": displacement,
        "intervals": len(intervals),
        "fast_intervals": fast,
        "fast_share": round(share, 4),
        "composition": f"{present}/{checks}",
        "conditions": {"start": start.get("conditions"), "end": end.get("conditions")},
        "pass": not reasons,
        "reasons": reasons,
    }


def _session_errors(runs: list[dict]) -> list[str]:
    errors = []
    sessions = {json.dumps(r.get("session")) for r in runs}
    ids = [r.get("session") for r in runs]
    if len(sessions) != 1 or not all(isinstance(s, str) and s for s in ids):
        errors.append(f"expected one non-empty session id, got {sorted(sessions)}")
    indices = [r.get("run_index") for r in runs]
    if not all(type(i) is int for i in indices) or indices != list(range(1, len(runs) + 1)):
        errors.append(f"run_index must be 1..{len(runs)} in order without gaps, got {indices}")
    windows = [((r.get("start") or {}).get("t"), (r.get("end") or {}).get("t")) for r in runs]
    for (_, prev_end), (cur_start, _) in zip(windows, windows[1:]):
        if _num(prev_end) and _num(cur_start) and cur_start < prev_end:
            errors.append(f"run windows overlap ({cur_start} < {prev_end})")
            break
    devices = {json.dumps(r.get("device"), sort_keys=True) for r in runs}
    builds = {json.dumps(r.get("build"), sort_keys=True) for r in runs}
    if len(devices) != 1:
        errors.append("device record differs between runs")
    if len(builds) != 1:
        errors.append("build record differs between runs")
    build = runs[0].get("build") if runs else None
    if not isinstance(build, dict) or not all(
        build.get(key) for key in ("bundle_version", "commit", "env_c_patched_sha256")
    ):
        errors.append("build record incomplete")
    previous_tick = None
    for run in runs:
        stamps = (run.get("ticks") or {}).get("timestamp")
        if isinstance(stamps, list) and stamps and _num(stamps[0]) and _num(stamps[-1]):
            if previous_tick is not None and stamps[0] <= previous_tick:
                errors.append("tick timestamps overlap across runs")
                break
            previous_tick = stamps[-1]
    device = runs[0].get("device") if runs else None
    if not isinstance(device, dict):
        errors.append("device record missing")
    else:
        if not device.get("system_version"):
            errors.append("system version missing")
        if device.get("simulator") is not False:
            errors.append(f"not a physical device (simulator={device.get('simulator')!r})")
        if device.get("ios_app_on_mac") is not False:
            errors.append(f"iOS app on Mac (ios_app_on_mac={device.get('ios_app_on_mac')!r})")
        machine = device.get("machine")
        if not (isinstance(machine, str) and machine.startswith(("iPhone", "iPad"))):
            errors.append(f"device model {machine!r} is not an iPhone/iPad identifier")
    return errors


def evaluate(runs: list[dict]) -> dict:
    """Gate verdict over one exported session; `pass` needs no session errors and a 3-run streak."""
    if not runs:
        return {"pass": False, "reasons": ["no runs recorded"], "runs": [], "streak": []}
    session_errors = _session_errors(runs)
    results = [evaluate_run(r) for r in runs]
    best: list[int] = []
    current: list[int] = []
    for res in results:
        current = current + [res["run_index"]] if res["pass"] else []
        if len(current) > len(best):
            best = current
    streak = best[-REQUIRED_STREAK:] if len(best) >= REQUIRED_STREAK else best
    reasons = list(session_errors)
    if len(best) < REQUIRED_STREAK:
        reasons.append(f"longest consecutive passing streak {len(best)} < {REQUIRED_STREAK}")
    first = runs[0]
    return {
        "pass": not reasons,
        "reasons": reasons,
        "session": first.get("session"),
        "device": first.get("device"),
        "build": first.get("build"),
        "metric": METRIC_NOTE,
        "runs_total": len(runs),
        "runs_passed": sum(r["pass"] for r in results),
        "streak": streak,
        "runs": results,
    }


def load_jsonl(path: pathlib.Path) -> list[dict]:
    runs = []
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if line.startswith("IOS_ADMISSION_RUN "):
            line = line[len("IOS_ADMISSION_RUN "):]
        if not line:
            continue
        try:
            record = json.loads(line)
        except json.JSONDecodeError as exc:
            raise SystemExit(f"IOS_ADMISSION_FAIL {path}:{n}: invalid JSON ({exc})") from None
        if not isinstance(record, dict):
            raise SystemExit(f"IOS_ADMISSION_FAIL {path}:{n}: record is not an object")
        runs.append(record)
    return runs


def summary_line(verdict: dict) -> str:
    device = verdict.get("device") or {}
    head = "IOS_ADMISSION_PASS" if verdict["pass"] else "IOS_ADMISSION_FAIL"
    parts = [head, f"session={verdict.get('session')}", f"machine={device.get('machine')}",
             f"os={device.get('system_version')}", f"runs={verdict.get('runs_passed', 0)}/"
             f"{verdict.get('runs_total', 0)}", f"streak={verdict['streak']}"]
    for r in verdict["runs"]:
        if r["run_index"] in verdict["streak"]:
            start = (r["conditions"]["start"] or {})
            parts.append(f"run{r['run_index']}=fast{r['fast_intervals']}/{r['intervals']}"
                         f",disp{r['displacement_pt']},mark{r['composition']}"
                         f",fps{start.get('maximum_fps')},lowpower{start.get('low_power')}"
                         f",thermal{start.get('thermal')}")
    if verdict["reasons"]:
        parts.append("reasons=" + json.dumps(verdict["reasons"], ensure_ascii=False))
    return " ".join(parts)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("session", type=pathlib.Path, help="exported ios_admission/<session>.jsonl")
    ap.add_argument("--json-out", type=pathlib.Path, help="write the full verdict as JSON")
    args = ap.parse_args(argv)
    if args.json_out and args.json_out.exists() and args.json_out.samefile(args.session):
        ap.error("--json-out must be different from the raw session")
    verdict = evaluate(load_jsonl(args.session))
    if args.json_out:
        args.json_out.write_text(json.dumps(verdict, indent=2, ensure_ascii=False) + "\n",
                                 encoding="utf-8")
    print(summary_line(verdict))
    for r in verdict["runs"]:
        if not r["pass"]:
            print(f"  run {r['run_index']}: " + "; ".join(r["reasons"]))
    print(f"  note: {METRIC_NOTE}")
    return 0 if verdict["pass"] else 1


if __name__ == "__main__":
    sys.exit(main())

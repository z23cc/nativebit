#!/usr/bin/env python3
"""Phase 5.3 macOS soak for an external NativeBit app (`docs/phase5-spec.md` §7).

Creates a private external project with the SDK's `scripts/nativebit.py new --template ...`,
builds its macOS entry exactly like `nativebit.py run`, and drives the window through the
opt-in macOS host environment switches (no Inspector, no extra entry API):

  NATIVEBIT_TELEMETRY_MS    `NATIVEBIT_TELEMETRY {json}` start/sample/stop/exit records
  NATIVEBIT_BENCH_SCROLL    one synthetic wheel event per display interval (scroll mode)
  NATIVEBIT_BENCH_CLOSE_MS  presses the close button once (ends each run)

Modes:
  idle     W1: the window stays open untouched; one process sample per interval
  scroll   continuous scroll of the window center for the same duration
  windows  one process opens and closes the window N times; live object counts per cycle

The harness sleeps between samples and only reads the app's stdout on a reader thread, so it
never polls. Each sample pairs process `proc_pid_rusage` (CPU%, RSS, phys_footprint) with the
latest in-app telemetry record (live nodes, text cache, atlas pages, in-flight submissions,
submissions, GPU time, live windows).

  python3 bench/mac_logviewer.py --sdk PATH [--modes idle,scroll,windows] [--minutes 30]
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from run_bench import _read_pid_rusage, collect_disclosure  # noqa: E402

TELEMETRY_PREFIX = "NATIVEBIT_TELEMETRY "
# Counters that must stay flat after warm-up while the workload repeats the same work.
FLAT_COUNTERS = (
    "live_nodes",
    "text_shapes",
    "glyph_cache",
    "icons",
    "atlas_pages_mono",
    "atlas_pages_color",
    "app_windows",
    "display_links",
    "live_windows",
    "live_apps",
    "live_domains",
    "live_nswindows",
    "live_views",
)
# Occupancy that legitimately goes up and down; only a floor that never drains is a leak.
GAUGES = ("in_flight",)
LIVE_OBJECTS = ("live_apps", "live_windows", "live_domains", "live_nswindows", "live_views")


def load_nativebit(sdk: Path) -> Any:
    path = sdk / "scripts/nativebit.py"
    spec = importlib.util.spec_from_file_location("nativebit_sdk", path)
    if spec is None or spec.loader is None:
        raise ValueError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def cycle_main(source: str, cycles: int) -> str:
    """Repeat the generated window lifetime, including app creation for Signal."""
    lines = source.splitlines()
    # Each run() loads a fresh app because run_signal closes its host before returning.
    start = next(
        (i for i, ln in enumerate(lines) if ln.lstrip().startswith(("@host.run", "run() catch"))),
        None,
    )
    end = next((i for i, ln in enumerate(lines) if "NATIVEBIT_WINDOW_CLOSED" in ln), None)
    if start is None or end is None or end <= start:
        raise ValueError("macos/main.mbt has no window run call followed by NATIVEBIT_WINDOW_CLOSED")
    indent = lines[start][: len(lines[start]) - len(lines[start].lstrip())]
    body = ["  " + ln if ln.strip() else ln for ln in lines[start : end + 1]]
    loop = [f"{indent}for _cycle = 0; _cycle < {cycles}; _cycle = _cycle + 1 {{", *body, f"{indent}}}"]
    return "\n".join(lines[:start] + loop + lines[end + 1 :]) + "\n"


class AppProcess:
    """The app binary plus a stdout reader thread that collects telemetry records."""

    def __init__(self, binary: Path, project: Path, env: dict[str, str], log: Path) -> None:
        self.records: list[dict[str, Any]] = []
        self.lock = threading.Lock()
        self.on_exit_record = None
        # Line-buffered so a long soak's raw log can be inspected or recomputed while it runs.
        self.log = log.open("w", encoding="utf-8", buffering=1)
        self.proc = subprocess.Popen(
            [str(binary)],
            cwd=project,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            encoding="utf-8",
            errors="replace",
        )
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self) -> None:
        assert self.proc.stdout is not None
        with self.proc.stdout as stdout:
            for line in stdout:
                self.log.write(line)
                if not line.startswith(TELEMETRY_PREFIX):
                    continue
                try:
                    record = json.loads(line[len(TELEMETRY_PREFIX) :])
                except json.JSONDecodeError:
                    continue
                # Process usage is read the moment the app's own record arrives, so each
                # sample pairs one fresh telemetry record with its own rusage reading.
                record["host_ns"] = time.monotonic_ns()
                usage = _read_pid_rusage(self.proc.pid)
                if usage is not None:
                    record["usage"] = usage
                    if record.get("phase") == "exit":
                        record["rss_bytes"] = usage["rss_bytes"]
                        record["phys_footprint_bytes"] = usage["phys_footprint_bytes"]
                with self.lock:
                    self.records.append(record)
        self.log.flush()

    def latest(self) -> dict[str, Any] | None:
        with self.lock:
            return dict(self.records[-1]) if self.records else None

    def finish(self, timeout_s: float) -> int:
        try:
            code = self.proc.wait(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            try:
                code = self.proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                code = self.proc.wait()
            code = code if code else -1
        self.reader.join(timeout=10)
        self.log.close()
        return code


def bench_env(telemetry_ms: int, close_ms: int, scroll_pt: int, *, stop_on_stall: bool = False) -> dict[str, str]:
    env = os.environ.copy()
    for key in ("NATIVEBIT_TELEMETRY_MS", "NATIVEBIT_BENCH_CLOSE_MS",
                "NATIVEBIT_BENCH_SCROLL", "NATIVEBIT_BENCH_STOP_ON_STALL"):
        env.pop(key, None)
    env["NATIVEBIT_TELEMETRY_MS"] = str(telemetry_ms)
    env["NATIVEBIT_BENCH_CLOSE_MS"] = str(close_ms)
    if scroll_pt > 0:
        env["NATIVEBIT_BENCH_SCROLL"] = str(scroll_pt)
        if stop_on_stall:
            env["NATIVEBIT_BENCH_STOP_ON_STALL"] = "1"
    return env


def soak_timing(minutes: float, interval_s: float) -> tuple[int, int]:
    """`(interval_ms, expected_samples)` for one soak run."""
    interval_ms = max(1000, int(interval_s * 1000))
    return interval_ms, int(minutes * 60_000) // interval_ms


def samples_from_records(
    records: list[dict[str, Any]], legacy: dict[Any, dict[str, Any]] | None = None
) -> list[dict[str, Any]]:
    """One sample per app `sample` record, with deltas against the previous start/sample record.

    The old host sampler read process usage on the wall-clock minute, sometimes
    just before receiving that minute's app record. Its cached seq can lag by one.
    """
    samples: list[dict[str, Any]] = []
    prev: dict[str, Any] | None = None
    for record in records:
        phase = record.get("phase")
        if phase == "start":
            prev = record
            continue
        if phase != "sample":
            if phase in ("stop", "exit"):
                prev = None
            continue
        sample: dict[str, Any] = {"minute": round(int(record.get("t_ms", 0)) / 60_000, 3)}
        usage, last = record.get("usage"), (prev or {}).get("usage")
        if usage is not None:
            for metric in ("rss", "phys_footprint"):
                value = usage.get(f"{metric}_bytes")
                if isinstance(value, (int, float)):
                    sample[f"{metric}_mib"] = round(value / 2**20, 2)
            if prev is not None and last is not None:
                wall = max(1, int(record["host_ns"]) - int(prev["host_ns"]))
                sample["cpu_pct"] = round(100.0 * (usage["cpu_ns"] - last["cpu_ns"]) / wall, 3)
        elif legacy is not None and sample["minute"] in legacy:
            old = legacy[sample["minute"]]
            for key in ("rss_mib", "phys_footprint_mib", "cpu_pct"):
                if key in old:
                    sample[key] = old[key]
        if prev is not None:
            dt_ms = int(record.get("t_ms", 0)) - int(prev.get("t_ms", 0))
            sample["d_t_ms"] = dt_ms
            sample["fresh"] = int(record.get("seq", -1)) == int(prev.get("seq", -2)) + 1
            for key in ("submits", "accepted", "scroll_events"):
                sample[f"d_{key}"] = int(record.get(key, 0)) - int(prev.get(key, 0))
            d_gpu = int(record.get("gpu_total_ns", 0)) - int(prev.get("gpu_total_ns", 0))
            sample["gpu_pct"] = round(100.0 * max(0, d_gpu) / max(1, dt_ms * 1_000_000), 3)
        else:
            sample["fresh"] = False
        for key, value in record.items():
            if key not in ("v", "host_ns", "usage"):
                sample.setdefault(f"app_{key}" if key in ("phase", "seq", "t_ms") else key, value)
        samples.append(sample)
        prev = record
    return samples


def run_soak(
    binary: Path, project: Path, logs: Path, mode: str, minutes: float, interval_s: float, scroll_pt: int,
    *, stop_on_stall: bool = False,
) -> dict[str, Any]:
    interval_ms, expected = soak_timing(minutes, interval_s)
    duration_ms = expected * interval_ms
    # Close half an interval after the last sample so it is recorded.
    close_ms = duration_ms + interval_ms // 2
    env = bench_env(interval_ms, close_ms, scroll_pt if mode == "scroll" else 0,
                    stop_on_stall=stop_on_stall)
    app = AppProcess(binary, project, env, logs / f"{mode}.log")
    # The reader thread samples on each app record; this thread only blocks until exit.
    code = app.finish(timeout_s=close_ms / 1000 + max(60.0, interval_s * 2))
    samples = samples_from_records(app.records)
    return {
        "exit_code": code,
        "samples": samples,
        "records": app.records,
        "verdict": soak_verdict(samples, app.records, mode, expected, interval_ms),
    }


def growth(values: list[float], tolerance: float) -> bool:
    """Accumulated growth: ends above the first post-warm-up value by more than `tolerance`,
    stays there for the last fifth of the series, and at least 80% of the steps do not go down.
    A single late spike is occupancy, not accumulation."""
    if len(values) < 3:
        return False
    steps = [b - a for a, b in zip(values, values[1:])]
    rising = sum(1 for s in steps if s >= 0) / len(steps)
    tail = values[-math.ceil(len(values) / 5) :]
    return values[-1] - values[0] > tolerance and min(tail) - values[0] > tolerance and rising >= 0.8


def floor_rises(values: list[float]) -> bool:
    """A transient gauge (e.g. in-flight command buffers) accumulates only when the lowest
    value over the last fifth stays above the lowest value over the first fifth."""
    k = max(2, math.ceil(len(values) / 5))
    return len(values) >= 2 * k and min(values[-k:]) > min(values[:k])


def memory_series(
    records: list[dict[str, Any]], key: str, missing: dict[str, int], issues: list[str]
) -> list[float]:
    # proc_pid_rusage can return zero as the last window's process exits.
    # Keep the raw reading but never use it as a baseline or a drop in usage.
    values = []
    for record in records:
        value = record.get(key)
        if isinstance(value, (int, float)) and math.isfinite(value) and value > 0:
            values.append(float(value))
    if len(values) < len(records):
        missing[key] = len(records) - len(values)
    if len(records) >= 3 and len(values) < 3:
        issues.append(f"{key} has only {len(values)} valid readings for the growth check")
    return values


def soak_verdict(
    samples: list[dict[str, Any]],
    records: list[dict[str, Any]],
    mode: str,
    expected: int,
    interval_ms: int,
) -> dict[str, Any]:
    warm = samples[min(len(samples), 5) :] if len(samples) > 6 else samples[len(samples) // 2 :]
    issues: list[str] = []
    if len(samples) < expected:
        issues.append(f"ran {len(samples)} of {expected} sample intervals")
    stale = [
        s.get("app_seq")
        for s in samples
        if not s.get("fresh") or not 0 < int(s.get("d_t_ms", 0)) <= interval_ms * 3 // 2
    ]
    if stale:
        issues.append(f"{len(stale)} sample intervals without fresh on-time telemetry (seq {stale[:5]})")
    missing: dict[str, int] = {}
    for key, tol in (("rss_mib", 8.0), ("phys_footprint_mib", 8.0)):
        series = memory_series(warm, key, missing, issues)
        if growth(series, tol):
            issues.append(f"{key} grows {series[0]} -> {series[-1]}")
    for key in FLAT_COUNTERS:
        series = [float(s[key]) for s in warm if isinstance(s.get(key), (int, float)) and s[key] >= 0]
        if len(series) >= 3 and series[-1] > series[0] and growth(series, 0.0):
            issues.append(f"{key} grows {int(series[0])} -> {int(series[-1])}")
    for key in GAUGES:
        series = [float(s[key]) for s in warm if isinstance(s.get(key), (int, float)) and s[key] >= 0]
        if floor_rises(series):
            issues.append(f"{key} never drains: floor {int(min(series))} -> {int(min(series[-2:]))}")
    if mode == "idle" and len(warm) >= 2:
        submits = int(warm[-1].get("submits", 0)) - int(warm[0].get("submits", 0))
        if submits > 0:
            issues.append(f"idle window submitted {submits} frames after warm-up")
    if mode == "scroll":
        if samples and int(samples[-1].get("scroll_events", 0)) == 0:
            issues.append("no synthetic scroll event reached the window")
        else:
            for key, what in (("d_scroll_events", "scroll events"), ("d_accepted", "accepted frames")):
                stalled = sum(1 for s in samples if int(s.get(key, 0)) <= 0)
                if stalled:
                    issues.append(f"no new {what} in {stalled} of {len(samples)} scroll intervals")
    phases = {r.get("phase") for r in records}
    if "stop" not in phases:
        issues.append("missing stop record (run loop did not finish)")
    if "exit" not in phases:
        issues.append("missing exit record (window did not close cleanly)")
    verdict: dict[str, Any] = {"warmup_samples": len(samples) - len(warm), "ok": not issues, "issues": issues}
    if missing:
        verdict["missing_memory_samples"] = missing
    occluded = [s["app_seq"] for s in samples if s.get("occluded") is True]
    if occluded:
        verdict["occluded_samples"] = occluded
    return verdict


def windows_verdict(records: list[dict[str, Any]], cycles: int, code: int | None) -> dict[str, Any]:
    exits = [r for r in records if r.get("phase") == "exit"]
    starts = [r for r in records if r.get("phase") == "start"]
    issues: list[str] = []
    if len(exits) != cycles:
        issues.append(f"{len(exits)} of {cycles} windows closed")
    if exits and len(exits) == cycles:
        if exits[-1].get("in_flight") != 0:
            issues.append("final GPU submission count is missing or nonzero after teardown")
        if exits[-1].get("live_nswindows", 0) != 0:
            issues.append("native window retained after final teardown")
    if any(int(r.get("app_windows", 0)) != 1 for r in starts):
        issues.append("a run started with more than one registered window")
    # Objects may outlive their own teardown briefly; growth across cycles is a leak.
    for key in LIVE_OBJECTS:
        series = [float(r.get(key, 0)) for r in starts]
        if series and series[-1] > 2:
            issues.append(f"{key} = {int(series[-1])} at the start of the last window")
    tail = exits[10:]
    missing: dict[str, int] = {}
    for key, tol in (("rss_bytes", 16 * 2**20), ("phys_footprint_bytes", 16 * 2**20)):
        series = memory_series(tail, key, missing, issues)
        if growth(series, tol):
            issues.append(f"{key} grows {int(series[0])} -> {int(series[-1])} across windows")
    verdict: dict[str, Any] = {"ok": code in (0, None) and not issues, "issues": issues}
    if missing:
        verdict["missing_memory_samples"] = missing
    return verdict


def run_windows(binary: Path, project: Path, logs: Path, cycles: int, close_ms: int) -> dict[str, Any]:
    # A long interval keeps periodic samples out; each cycle still prints start/stop/exit.
    env = bench_env(3_600_000, close_ms, 0)
    app = AppProcess(binary, project, env, logs / "windows.log")
    code = app.finish(timeout_s=cycles * (close_ms / 1000 + 10) + 60)
    per_cycle = [
        {k: r.get(k) for k in ("seq", "t_ms", *LIVE_OBJECTS, "in_flight", "rss_bytes", "phys_footprint_bytes")}
        for r in app.records
        if r.get("phase") == "exit"
    ]
    return {
        "exit_code": code,
        "cycles": per_cycle,
        "records": app.records,
        "verdict": windows_verdict(app.records, cycles, code),
    }


def parse_log(path: Path) -> list[dict[str, Any]]:
    records = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if line.startswith(TELEMETRY_PREFIX):
            try:
                records.append(json.loads(line[len(TELEMETRY_PREFIX) :]))
            except json.JSONDecodeError:
                continue
    return records


def recompute(path: Path, mode: str | None, minutes: float, interval_s: float, windows: int) -> dict[str, Any]:
    """Re-run every verdict offline from a result JSON or a raw `<mode>.log`."""
    if path.suffix == ".log":
        mode = mode or path.stem
        records = parse_log(path)
        if mode == "windows":
            return {"windows": {"verdict": windows_verdict(records, windows, None)}}
        interval_ms, expected = soak_timing(minutes, interval_s)
        samples = samples_from_records(records)
        return {mode: {"samples": samples, "verdict": soak_verdict(samples, records, mode, expected, interval_ms)}}
    result = json.loads(path.read_text(encoding="utf-8"))
    if not result.get("modes"):
        raise ValueError("no recorded modes to recompute")
    config = result.get("config", {})
    interval_ms, expected = soak_timing(
        float(config.get("minutes", minutes)), float(config.get("interval_s", interval_s))
    )
    out: dict[str, Any] = {}
    for name, data in result.get("modes", {}).items():
        code = data.get("exit_code")
        if name == "windows":
            records = data.get("records") or [dict(c, phase="exit") for c in data.get("cycles", [])]
            verdict = windows_verdict(records, int(config.get("windows", windows)), code)
            out[name] = {"exit_code": code, "verdict": verdict}
            continue
        legacy = {s["minute"]: s for s in data.get("samples", []) if "minute" in s}
        records = data.get("records", [])
        samples = samples_from_records(records, legacy)
        verdict = soak_verdict(samples, records, name, expected, interval_ms)
        out[name] = {"exit_code": code, "samples": samples, "verdict": verdict}
    return out


def build(nb: Any, sdk: Path, project: Path, work: Path) -> Path:
    work.mkdir()
    (work / "moon.work").write_text("members = []\n", encoding="utf-8")
    subprocess.run(["moon", "work", "use", project, sdk], cwd=work, check=True)
    return nb.build_app(work, project, nb.module_name(project / "moon.mod"), "macos")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--sdk", type=Path, help="SDK source or unpacked package root")
    parser.add_argument(
        "--recompute",
        type=Path,
        help="re-run verdicts offline from a result JSON or a raw <mode>.log (uses --minutes, "
        "--interval-s, --windows and a single --modes value for logs)",
    )
    parser.add_argument("--template", default="logviewer")
    parser.add_argument("--modes", default="idle,scroll,windows")
    parser.add_argument("--minutes", type=float, default=30.0)
    parser.add_argument("--interval-s", type=float, default=60.0)
    parser.add_argument("--scroll-pt", type=int, default=40)
    parser.add_argument("--stop-on-stall", action="store_true",
                        help="Close the scroll window on the first interval without new events or accepted frames")
    parser.add_argument("--windows", type=int, default=100)
    parser.add_argument("--window-ms", type=int, default=1500, help="lifetime of each window")
    parser.add_argument("--out", type=Path, help="result JSON (default: ./mac_logviewer.json)")
    parser.add_argument("--work", type=Path, help="new private directory (default: temporary)")
    parser.add_argument("--keep", action="store_true", help="keep the work directory")
    parser.add_argument("--build-only", action="store_true", help="build both entries, open no window")
    args = parser.parse_args()
    modes = [m for m in args.modes.split(",") if m]
    if unknown := set(modes) - {"idle", "scroll", "windows"}:
        parser.error(f"unknown modes: {sorted(unknown)}")
    if args.recompute is not None:
        if args.out is not None and args.out.exists() and args.out.samefile(args.recompute):
            parser.error("--out must not overwrite the input records")
        mode = modes[0] if len(modes) == 1 else None
        out = recompute(args.recompute, mode, args.minutes, args.interval_s, args.windows)
        for name, data in out.items():
            print(f"[mac_logviewer] {name}: {json.dumps(data['verdict'], ensure_ascii=False)}", flush=True)
        if args.out is not None:
            args.out.write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        return 0 if all(d["verdict"]["ok"] and d.get("exit_code") in (0, None) for d in out.values()) else 1
    if args.sdk is None:
        parser.error("--sdk is required unless --recompute is given")
    if sys.platform != "darwin":
        parser.error("macOS only")
    sdk = args.sdk.resolve()
    nb = load_nativebit(sdk)
    if args.template not in nb.TEMPLATES:
        parser.error(f"template {args.template!r} not in SDK ({sorted(nb.TEMPLATES)})")
    if args.work is not None:
        args.work.mkdir(parents=True)
        root = args.work.resolve()
    else:
        root = Path(tempfile.mkdtemp(prefix="nb-mac-soak-"))
    try:
        single = root / "app"
        cycled = root / "app-cycles"
        logs = root / "logs"
        logs.mkdir()
        for project in (single, cycled):
            nb.new(project, args.template)
            (project / "_build").mkdir()
        main_mbt = cycled / "macos/main.mbt"
        main_mbt.write_text(cycle_main(main_mbt.read_text(encoding="utf-8"), args.windows), encoding="utf-8")
        single_bin = build(nb, sdk, single, single / "_build/w")
        cycled_bin = build(nb, sdk, cycled, cycled / "_build/w")
        result: dict[str, Any] = {
            "disclosure": collect_disclosure(),
            "sdk": str(sdk),
            "template": args.template,
            "config": {k: v for k, v in vars(args).items() if k not in ("sdk", "out", "work")},
            "binaries": {
                "single_bytes": single_bin.stat().st_size,
                "cycles_bytes": cycled_bin.stat().st_size,
            },
            "modes": {},
        }
        if not args.build_only:
            for mode in modes:
                print(f"[mac_logviewer] {mode} ...", flush=True)
                if mode == "windows":
                    out = run_windows(cycled_bin, cycled, logs, args.windows, args.window_ms)
                else:
                    out = run_soak(
                        single_bin, single, logs, mode, args.minutes, args.interval_s, args.scroll_pt,
                        stop_on_stall=args.stop_on_stall,
                    )
                result["modes"][mode] = out
                print(f"[mac_logviewer] {mode}: {json.dumps(out['verdict'], ensure_ascii=False)}", flush=True)
        out_path = (args.out or Path("mac_logviewer.json")).resolve()
        out_path.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"[mac_logviewer] results: {out_path}", flush=True)
        ok = all(m["verdict"]["ok"] and m["exit_code"] == 0 for m in result["modes"].values())
        return 0 if ok else 1
    finally:
        if not args.keep and args.work is None:
            shutil.rmtree(root, ignore_errors=True)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"mac_logviewer: {exc}", file=sys.stderr)
        raise SystemExit(1)

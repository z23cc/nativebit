#!/usr/bin/env python3
"""Run the Windows x64 desktop acceptance kit from a checkout or extracted ZIP."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import threading
import time
from typing import TypeGuard

ROOT = Path(__file__).resolve().parent.parent
PEER = ROOT / "bench/electron-baseline"
# (logical width, logical height, timed frames, final scroll offset or inserted characters)
WORKLOADS = {"W0": (1080, 700, 0, 0), "W2": (1080, 700, 240, 104380), "W5": (2560, 1440, 60, 60)}


def focus_probe(exe: Path, probe: Path) -> int:
    print("Type K1 in Workbench, switch to the probe and type K2. "
          "Check both fields and close both windows.", flush=True)
    with subprocess.Popen([exe]) as workbench:
        subprocess.run([probe, str(workbench.pid)], check=True)
        return workbench.wait()


def present_probe(exe: Path, output: Path) -> None:
    with tempfile.NamedTemporaryFile(dir=output, prefix="dxgi-", suffix=".log",
                                     delete=False) as log:
        print(f"Scroll and type on one display, then close the window. Trace: {log.name}", flush=True)
        subprocess.run([exe], check=True, env=dict(os.environ, NB_WIN_PRESENT_STATS="1"), stdout=log)
    previous = None
    samples = changes = 0
    with open(log.name, encoding="ascii", errors="replace") as trace:
        for line in trace:
            if not line.startswith("NB_DXGI "):
                continue
            row = dict(pair.split("=", 1) for pair in line.split()[1:])
            if row["warp"] != "0":
                raise RuntimeError("WARP session: no physical GPU evidence")
            if any(row[key] != "00000000" for key in ("present", "last_hr", "stats_hr")):
                previous = None
                continue
            samples += 1
            key = (row["gen"], row["metrics"])
            count = int(row["count"])
            if previous and key == previous[0] and count > previous[1] > 0:
                changes += 1
            previous = key, count
    print(f"DXGI successful queries={samples} advancing counts={changes}")
    if not changes:
        raise RuntimeError("No advancing DXGI samples at stable metrics. Inspect the trace.")


def measure(command: list[str], timeout: float = 60) -> dict:
    env = os.environ.copy()
    env.pop("NB_WIN_PRESENT_STATS", None)
    start = time.perf_counter_ns()
    with subprocess.Popen(command, stdout=subprocess.PIPE, env=env) as proc:
        assert proc.stdout is not None
        timer = threading.Timer(timeout, proc.kill)
        timer.start()
        try:
            markers = []
            for line in proc.stdout:
                if line.startswith(b"BENCH_JSON:"):
                    markers.append(((time.perf_counter_ns() - start) / 1e6, line))
                else:
                    print(line.decode("utf-8", "replace").rstrip(), file=sys.stderr)
            status = proc.wait()
        finally:
            timer.cancel()
    if status or len(markers) != 1:
        raise RuntimeError(f"{command[0]} exited {status}, expected one BENCH_JSON, got {len(markers)}")
    elapsed, line = markers[0]
    result = json.loads(line.split(b":", 1)[1])
    if not isinstance(result, dict):
        raise ValueError("invalid BENCH_JSON payload")
    if result.get("workload") == "W0":
        result["launch_to_marker_ms"] = elapsed
    return result


def positive(value: object) -> TypeGuard[float | int]:
    return (isinstance(value, (float, int)) and not isinstance(value, bool)
            and math.isfinite(value) and value > 0)


def validate(result: dict, engine: str, workload: str) -> tuple:
    width, height, count, progress = WORKLOADS[workload]
    if (result.get("engine"), result.get("workload")) != (engine, workload):
        raise ValueError(f"expected {engine} {workload}")
    if engine == "nativebit":
        if result.get("warp") is not False:
            raise ValueError("live NativeBit hardware rendering required")
    elif result.get("electron_version") != "35.0.0" or result.get("gpu_compositing") != "enabled":
        raise ValueError("Electron 35.0.0 with GPU compositing required")
    samples = result.get("samples_ms")
    if (not isinstance(samples, list) or len(samples) != count
            or not all(positive(v) for v in samples) or result.get("progress") != progress):
        raise ValueError(f"{engine} {workload}: incomplete workload or invalid frame times")
    if workload == "W0" and not positive(result.get("launch_to_marker_ms")):
        raise ValueError("missing startup marker timing")
    scale = result.get("scale")
    pixels = result.get("width_px"), result.get("height_px")
    if not positive(scale) or pixels != (round(width * scale), round(height * scale)):
        raise ValueError(f"{engine} {workload}: got {pixels} px, expected {width}x{height} DIP at {scale}x")
    return (*pixels, scale)


def percentiles(values: list[float]) -> dict:
    ordered = sorted(values)
    return {f"p{p}_ms": round(ordered[math.ceil(len(ordered) * p / 100) - 1], 4)
            for p in (50, 95, 99)}


def compare(exe: Path, electron: Path, workload: str, pairs: int) -> dict:
    commands = {
        "nativebit": [str(exe), "--bench-live", workload],
        "electron": [str(electron), str(PEER), "--workload", workload, "--windows-bench"],
    }
    viewport = None
    runs = []
    values = {engine: [] for engine in commands}
    for pair in range(pairs):
        for engine in (commands if pair % 2 == 0 else reversed(commands)):
            print(f"{workload} pair {pair + 1}/{pairs} {engine}", flush=True)
            result = measure(commands[engine])
            current = validate(result, engine, workload)
            if viewport is not None and viewport != current:
                raise ValueError(f"viewport changed: {viewport} vs {current}")
            viewport = current
            runs.append(result)
            values[engine].extend([result["launch_to_marker_ms"]] if workload == "W0"
                                  else result["samples_ms"])
    return {
        "workload": workload,
        "viewport_px_scale": viewport,
        "w5_5k": workload == "W5" and viewport == (5120, 2880, 2),
        "endpoints": {
            "nativebit": "launch to Present return marker" if workload == "W0" else "mutation to Present return",
            "electron": "launch to second rAF marker" if workload == "W0" else "mutation to next rAF",
        },
        "pooled": {engine: percentiles(v) for engine, v in values.items()},
        "runs": runs,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--focus-probe", action="store_true")
    mode.add_argument("--present-probe", action="store_true")
    mode.add_argument("--bench", nargs="+", choices=WORKLOADS)
    parser.add_argument("--native", type=Path, default=ROOT / "NativeBit.exe")
    parser.add_argument("--electron", type=Path, default=PEER / "node_modules/electron/dist/electron.exe")
    parser.add_argument("--pairs", type=int, default=10)
    parser.add_argument("--display", default="", help="GPU, display model and refresh rate for the report")
    args = parser.parse_args()
    if sys.platform != "win32":
        parser.error("an interactive Windows desktop is required")
    exe = args.native.resolve()
    if args.focus_probe:
        return focus_probe(exe, ROOT / "focus_probe.exe")
    if args.present_probe:
        present_probe(exe, Path.cwd())
        return 0
    if args.pairs <= 0 or not args.electron.is_file():
        parser.error("positive --pairs and installed Electron required (see docs/windows-acceptance.md)")
    for workload in args.bench:
        report = compare(exe, args.electron.resolve(), workload, args.pairs)
        report.update(os=platform.platform(), cpu=platform.processor(), display=args.display,
                      native_sha256=hashlib.sha256(exe.read_bytes()).hexdigest())
        output = Path(f"windows-{workload}.json")
        output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(f"{output}: {report['pooled']}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"windows_acceptance: {error}")

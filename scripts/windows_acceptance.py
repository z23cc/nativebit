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
import re
import statistics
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
IDLE = "W1"
IDLE_VIEWPORT = (1080, 700)  # logical size of both W1 windows
COUNTERS = ("atlas_mono_pages", "atlas_color_pages", "atlas_evictions",
            "surface_slots_in_flight", "submits_accepted")


def check_focus_log(path: Path) -> None:
    lines = path.read_text(encoding="ascii").splitlines()
    if not lines or lines[0] != "FOCUS_BEGIN" or lines[-1] != "FOCUS_END":
        raise ValueError("Incomplete focus session")
    displays: dict[int, set[str]] = {96: set(), 144: set()}
    # Intermediate foreground windows are possible while using the task switcher.
    sequence = ("workbench", "edit", "workbench")
    step = 0
    for number, line in enumerate(lines[1:-1], 2):
        sample = re.fullmatch(
            r"FOCUS_PROBE focus=(workbench|edit|other) workbench_dpi=(\d+) edit_dpi=(\d+) monitor=(\S+)",
            line,
        )
        if not sample:
            raise ValueError(f"Malformed focus sample at line {number}")
        owner, workbench_dpi, edit_dpi, monitor = sample.groups()
        dpi = int(workbench_dpi)
        if not dpi or not int(edit_dpi) or monitor == "-":
            if step < len(sequence):
                step = 0
            continue
        if owner == "workbench" and dpi in displays:
            displays[dpi].add(monitor)
        if step < len(sequence) and owner == sequence[step]:
            step += 1
    issues = []
    if not any(a != b for a in displays[96] for b in displays[144]):
        issues.append("expected focused workbench at 96 and 144 DPI on distinct displays")
    if step != len(sequence):
        issues.append("missing workbench -> edit -> workbench focus sequence")
    if issues:
        raise ValueError("; ".join(issues))
    print("Observed mixed DPI and focus return. Verify text, IME and Narrator manually.")


def focus_probe(exe: Path, probe: Path) -> int:
    with tempfile.NamedTemporaryFile(mode="w", encoding="ascii", dir=Path.cwd(), prefix="focus-",
                                     suffix=".log", delete=False) as log:
        print("Move Workbench between 100% and 150% displays. Type K1 in Workbench, "
              f"K2 in the probe, then return to Workbench. Close both windows. Trace: {log.name}",
              flush=True)
        print("FOCUS_BEGIN", file=log, flush=True)
        with subprocess.Popen([exe]) as workbench:
            with subprocess.Popen([probe, str(workbench.pid)], stdout=subprocess.PIPE,
                                  text=True, encoding="ascii") as client:
                assert client.stdout is not None
                for line in client.stdout:
                    print(line, end="", flush=True)
                    print(line, end="", file=log, flush=True)
                if status := client.wait():
                    return status
            if status := workbench.wait():
                return status
        print("FOCUS_END", file=log)
    check_focus_log(Path(log.name))
    return 0


def present_probe(exe: Path, output: Path) -> None:
    with tempfile.NamedTemporaryFile(dir=output, prefix="dxgi-", suffix=".log",
                                     delete=False) as log:
        print(f"Scroll and type on one display, then close the window. Trace: {log.name}", flush=True)
        subprocess.run([exe], check=True, env=dict(os.environ, NB_WIN_PRESENT_STATS="1"), stdout=log)
    check_present_log(Path(log.name))


def check_present_log(path: Path) -> None:
    previous = None
    samples = changes = 0
    statuses = ("present", "last_hr", "stats_hr")
    with path.open(encoding="ascii", errors="replace") as trace:
        for number, line in enumerate(trace, 1):
            fields = line.split()
            if not fields or fields[0] != "NB_DXGI":
                continue
            try:
                row = dict(pair.split("=", 1) for pair in fields[1:])
                if (len(row) != len(fields) - 1 or row["warp"] not in ("0", "1")
                        or not all(re.fullmatch(r"[0-9A-Fa-f]{8}", row[k]) for k in statuses)
                        or not all(row[k].isdecimal() and int(row[k]) <= 0xffffffff
                                   for k in ("gen", "metrics", "count"))):
                    raise ValueError
            except (ValueError, KeyError):
                raise ValueError(f"{path}:{number}: invalid NB_DXGI record") from None
            if row["warp"] != "0":
                raise RuntimeError("WARP session: no physical GPU evidence")
            if any(row[key] != "00000000" for key in statuses):
                previous = None
                continue
            samples += 1
            key = (int(row["gen"]), int(row["metrics"]))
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


def validate_environment(result: dict, engine: str, workload: str,
                         width: int, height: int) -> tuple:
    """Shared comparability gate: engine, hardware rendering and the physical viewport."""
    if (result.get("engine"), result.get("workload")) != (engine, workload):
        raise ValueError(f"expected {engine} {workload}")
    if engine == "nativebit":
        if result.get("warp") is not False:
            raise ValueError("live NativeBit hardware rendering required")
    elif result.get("electron_version") != "35.0.0" or result.get("gpu_compositing") != "enabled":
        raise ValueError("Electron 35.0.0 with GPU compositing required")
    scale = result.get("scale")
    pixels = result.get("width_px"), result.get("height_px")
    if not positive(scale) or pixels != (round(width * scale), round(height * scale)):
        raise ValueError(f"{engine} {workload}: got {pixels} px, expected {width}x{height} DIP at {scale}x")
    return (*pixels, scale)


def validate(result: dict, engine: str, workload: str) -> tuple:
    width, height, count, progress = WORKLOADS[workload]
    viewport = validate_environment(result, engine, workload, width, height)
    samples = result.get("samples_ms")
    if (not isinstance(samples, list) or len(samples) != count
            or not all(positive(v) for v in samples) or result.get("progress") != progress):
        raise ValueError(f"{engine} {workload}: incomplete workload or invalid frame times")
    if workload == "W0" and not positive(result.get("launch_to_marker_ms")):
        raise ValueError("missing startup marker timing")
    return viewport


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


def read_tree(root: int) -> dict[int, tuple[int, int]]:
    """CPU time in ns and Working Set in bytes for `root` and its live descendants."""
    import ctypes
    from ctypes import wintypes

    class Entry(ctypes.Structure):
        _fields_ = [("dwSize", wintypes.DWORD), ("cntUsage", wintypes.DWORD),
                    ("th32ProcessID", wintypes.DWORD), ("th32DefaultHeapID", ctypes.c_size_t),
                    ("th32ModuleID", wintypes.DWORD), ("cntThreads", wintypes.DWORD),
                    ("th32ParentProcessID", wintypes.DWORD), ("pcPriClassBase", ctypes.c_long),
                    ("dwFlags", wintypes.DWORD), ("szExeFile", ctypes.c_wchar * 260)]

    class Memory(ctypes.Structure):
        _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD),
                    *((name, ctypes.c_size_t) for name in (
                        "PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage",
                        "QuotaPagedPoolUsage", "QuotaPeakNonPagedPoolUsage",
                        "QuotaNonPagedPoolUsage", "PagefileUsage", "PeakPagefileUsage"))]

    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
    k32.CreateToolhelp32Snapshot.argtypes = (wintypes.DWORD, wintypes.DWORD)
    k32.Process32FirstW.argtypes = k32.Process32NextW.argtypes = (wintypes.HANDLE,
                                                                  ctypes.POINTER(Entry))
    k32.OpenProcess.restype = wintypes.HANDLE
    k32.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    k32.GetProcessTimes.argtypes = (wintypes.HANDLE, *[ctypes.POINTER(wintypes.FILETIME)] * 4)
    k32.K32GetProcessMemoryInfo.argtypes = (wintypes.HANDLE, ctypes.POINTER(Memory),
                                            wintypes.DWORD)
    k32.CloseHandle.argtypes = (wintypes.HANDLE,)

    snapshot = k32.CreateToolhelp32Snapshot(0x2, 0)  # TH32CS_SNAPPROCESS
    if snapshot in (None, ctypes.c_void_p(-1).value):
        raise OSError(ctypes.get_last_error(), "CreateToolhelp32Snapshot failed")
    children: dict[int, list[int]] = {}
    try:
        entry = Entry(dwSize=ctypes.sizeof(Entry))
        ok = k32.Process32FirstW(snapshot, ctypes.byref(entry))
        while ok:
            children.setdefault(entry.th32ParentProcessID, []).append(entry.th32ProcessID)
            ok = k32.Process32NextW(snapshot, ctypes.byref(entry))
    finally:
        k32.CloseHandle(snapshot)

    def ticks(value: wintypes.FILETIME) -> int:
        return (value.dwHighDateTime << 32 | value.dwLowDateTime) * 100

    rows: dict[int, tuple[int, int]] = {}
    pending = [(root, 0)]
    while pending:
        pid, parent_created = pending.pop()
        # PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ (required by GetProcessMemoryInfo)
        handle = k32.OpenProcess(0x1010, False, pid)
        if not handle:
            continue
        try:
            times = [wintypes.FILETIME() for _ in range(4)]
            memory = Memory(cb=ctypes.sizeof(Memory))
            if (not k32.GetProcessTimes(handle, *map(ctypes.byref, times))
                    or not k32.K32GetProcessMemoryInfo(handle, ctypes.byref(memory),
                                                       memory.cb)):
                continue
        finally:
            k32.CloseHandle(handle)
        created = ticks(times[0])
        if created < parent_created:
            continue  # the parent PID was reused by an unrelated, older process
        rows[pid] = ticks(times[2]) + ticks(times[3]), memory.WorkingSetSize
        pending.extend((child, created) for child in children.get(pid, ()) if child != pid)
    return rows


class IdleTracker:
    """Process-tree CPU and Working Set between the first and last successful sample."""

    def __init__(self, root: int, reader=read_tree, clock=time.perf_counter_ns) -> None:
        self.root, self.reader, self.clock = root, reader, clock
        self.base: dict[int, int] = {}
        self.cpu: dict[int, int] = {}
        self.start = self.end = self.samples = self.processes = 0
        self.peak = self.last = 0

    def sample(self) -> bool:
        rows = self.reader(self.root)
        now = self.clock()
        if self.root not in rows:
            return False
        if not self.samples:
            self.start = now
            self.base = {pid: cpu for pid, (cpu, _) in rows.items()}
        self.end = now
        for pid, (cpu, _) in rows.items():
            self.cpu[pid] = max(self.cpu.get(pid, 0), cpu)
        self.last = sum(ws for _, ws in rows.values())
        self.peak = max(self.peak, self.last)
        self.processes = max(self.processes, len(rows))
        self.samples += 1
        return True

    def summary(self) -> dict:
        if self.samples < 2 or self.end <= self.start:
            raise RuntimeError(f"idle sampler got {self.samples} usable samples")
        # A child first seen mid-interval started during it, so its whole CPU time counts.
        cpu_ns = sum(max(0, cpu - self.base.get(pid, 0)) for pid, cpu in self.cpu.items())
        wall_ns = self.end - self.start
        mib = 1024 * 1024
        return {
            "sampled_ms": round(wall_ns / 1e6, 3),
            "samples": self.samples,
            "process_tree_count_max": self.processes,
            "process_tree_cpu_ms": round(cpu_ns / 1e6, 3),
            "process_tree_idle_cpu_pct": round(cpu_ns * 100 / wall_ns, 4),
            "working_set_peak_mib": round(self.peak / mib, 2),
            "working_set_last_mib": round(self.last / mib, 2),
            "gpu": "N/A",
        }


def measure_idle(command: list[str], idle_ms: int, reader=read_tree,
                 interval: float = 0.5) -> dict:
    env = os.environ.copy()
    env.pop("NB_WIN_PRESENT_STATS", None)
    with subprocess.Popen(command, stdout=subprocess.PIPE, env=env) as proc:
        assert proc.stdout is not None
        timer = threading.Timer(idle_ms / 1000 + 60, proc.kill)
        timer.start()
        try:
            lines = []
            for line in proc.stdout:
                lines.append(line)
                if line.startswith(b"BENCH_IDLE_READY"):
                    break
            else:
                raise RuntimeError(f"{command[0]} exited before BENCH_IDLE_READY")
            tracker = IdleTracker(proc.pid, reader)
            tracker.sample()
            # Stop before the workload reports and tears down its window.
            deadline = time.perf_counter() + max(0, idle_ms - 400) / 1000
            while proc.poll() is None and (left := deadline - time.perf_counter()) > 0:
                time.sleep(min(interval, left))
                tracker.sample()
            lines.extend(proc.stdout)
            status = proc.wait()
        finally:
            timer.cancel()
    for line in lines:
        if not line.startswith(b"BENCH_JSON:"):
            print(line.decode("utf-8", "replace").rstrip(), file=sys.stderr)
    markers = [line for line in lines if line.startswith(b"BENCH_JSON:")]
    if status or len(markers) != 1:
        raise RuntimeError(f"{command[0]} exited {status}, expected one BENCH_JSON, got {len(markers)}")
    result = json.loads(markers[0].split(b":", 1)[1])
    if not isinstance(result, dict):
        raise ValueError("invalid BENCH_JSON payload")
    result.update(tracker.summary())
    return result


def validate_idle(result: dict, engine: str) -> tuple:
    viewport = validate_environment(result, engine, IDLE, *IDLE_VIEWPORT)
    if engine != "nativebit":
        return viewport
    for name in ("idle_ticks", "idle_submits", "encodes_delta"):
        value = result.get(name)
        if not isinstance(value, int) or isinstance(value, bool) or value < 0:
            raise ValueError(f"nativebit {IDLE}: invalid {name}")
    for key in ("counts_before", "counts_after"):
        counts = result.get(key)
        if (not isinstance(counts, dict) or set(counts) != set(COUNTERS)
                or not all(isinstance(counts[c], int) and not isinstance(counts[c], bool)
                           and counts[c] >= 0 for c in COUNTERS)):
            raise ValueError(f"nativebit {IDLE}: invalid {key}")
    return viewport


def compare_idle(exe: Path, electron: Path, idle_ms: int, pairs: int) -> dict:
    commands = {
        "nativebit": [str(exe), "--bench-live", IDLE, "--idle-ms", str(idle_ms)],
        "electron": [str(electron), str(PEER), "--workload", IDLE, "--idle-ms", str(idle_ms),
                     "--windows-bench"],
    }
    viewport = None
    runs = []
    values = {engine: {"cpu_pct": [], "ws_peak_mib": []} for engine in commands}
    for pair in range(pairs):
        for engine in (commands if pair % 2 == 0 else reversed(commands)):
            print(f"{IDLE} pair {pair + 1}/{pairs} {engine}", flush=True)
            result = measure_idle(commands[engine], idle_ms)
            current = validate_idle(result, engine)
            if viewport is not None and viewport != current:
                raise ValueError(f"viewport changed: {viewport} vs {current}")
            viewport = current
            runs.append(result)
            values[engine]["cpu_pct"].append(result["process_tree_idle_cpu_pct"])
            values[engine]["ws_peak_mib"].append(result["working_set_peak_mib"])
    return {
        "workload": IDLE,
        "idle_ms": idle_ms,
        "viewport_px_scale": viewport,
        "metrics": "process-tree CPU time over sampled wall time (100% = one core); "
                   "summed Working Set; GPU N/A",
        "median": {engine: {name: statistics.median(v) for name, v in series.items()}
                   for engine, series in values.items()},
        "runs": runs,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--focus-probe", action="store_true")
    mode.add_argument("--check-focus-log", type=Path, help="Check a recorded focus session offline")
    mode.add_argument("--present-probe", action="store_true")
    mode.add_argument("--check-present-log", type=Path, help="Check a recorded DXGI session offline")
    mode.add_argument("--bench", nargs="+", choices=(*WORKLOADS, IDLE))
    parser.add_argument("--native", type=Path, default=ROOT / "NativeBit.exe")
    parser.add_argument("--electron", type=Path, default=PEER / "node_modules/electron/dist/electron.exe")
    parser.add_argument("--pairs", type=int, default=10)
    parser.add_argument("--idle-ms", type=int, default=10000, help="W1 idle window per run")
    parser.add_argument("--display", default="", help="GPU, display model and refresh rate for the report")
    args = parser.parse_args()
    if args.check_focus_log:
        check_focus_log(args.check_focus_log)
        return 0
    if args.check_present_log:
        check_present_log(args.check_present_log)
        return 0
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
    if args.idle_ms < 1000:
        parser.error("--idle-ms must be at least 1000")
    for workload in args.bench:
        if workload == IDLE:
            report = compare_idle(exe, args.electron.resolve(), args.idle_ms, args.pairs)
        else:
            report = compare(exe, args.electron.resolve(), workload, args.pairs)
        report.update(os=platform.platform(), cpu=platform.processor(), display=args.display,
                      native_sha256=hashlib.sha256(exe.read_bytes()).hexdigest())
        output = Path(f"windows-{workload}.json")
        output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(f"{output}: {report.get('pooled', report.get('median'))}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, RuntimeError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"windows_acceptance: {error}")

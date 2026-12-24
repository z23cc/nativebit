#!/usr/bin/env python3
"""NativeBit Phase 3 dual-tier benchmark & deterministic CI gate runner.

Implements `docs/phase3-spec.md` §4.2, §4.3.2, and §5 row P3.6:
  - `--mode ci`:   Zero wall-clock jitter deterministic gate:
                   1) `web_preview.wasm` <= 98,200 B, <= 484 funcs, 0 imports
                   2) Release `workbench.exe` as packaged, without local symbols <= 3,300,000 B
                   3) All 13 deterministic `--script` suites of `workbench_gates.exe` and the bench_gate parity and
                      TSX focus/keymap tests PASS
  - `--mode live`: Fixed-hardware measurement harness (`W0`..`W7`) with full disclosure block,
                   macOS `CLOCK_UPTIME_RAW` spawn alignment, lifecycle-aware whole-process-tree
                   `proc_pid_rusage` (`ri_phys_footprint` + live/exited-child CPU%), symmetric
                   optional Electron baseline (`W0`–`W7`), and explicit `"NSH: not measured"`.
  - `--mode compare`: Interleaved Signal and TSX release runs. Signal is the reference;
                      TSX gets per-frame parity checks and timing gates against the Signal median.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import math
import os
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
WASM_PATH = REPO_ROOT / "_build/wasm-gc/release/build/z23cc/nativebit_examples/web_preview/web_preview.wasm"
WORKBENCH_BIN = REPO_ROOT / "_build/native/release/build/z23cc/nativebit_apps/workbench/workbench.exe"
SCRIPTS_BIN = REPO_ROOT / "_build/native/release/build/z23cc/nativebit_apps/workbench_gates/workbench_gates.exe"
BENCH_GATE_PACKAGE = "bench/bench_gate"
BENCH_GATE_BIN = REPO_ROOT / "_build/native/release/build/z23cc/nativebit_benchmarks/bench_gate/bench_gate.exe"
ELECTRON_DIR = REPO_ROOT / "bench/electron-baseline"

# Phase 1 + Phase 2 unified retained-`Scene` kernel & ADR-3 viewport culling (ADR-5).
# Phase 1 temporarily raised this working budget to 101,200 B / 500 funcs while keeping the
# 100 KiB (102,400 B) and 0-imports red lines intact (measured 100,897 B / 495 funcs at 89733f9).
# Phase 2 unified the three text-layer encoders, added ADR-3 viewport culling & sibling break,
# made `element::Runtime` inspector capture lazy, and removed the unused event-ring round trip
# in `examples/web_preview`, bringing `web_preview.wasm` down to 95,596 B / 478 funcs / 0 imports
# (and `web_workbench` down from 599,114 B to 566,523 B raw / 198,542 B gzip at fbd2b1c).
# Tighten the gate back to the original Phase 3 ceiling so those reclaimed margins stay locked.
WASM_MAX_BYTES = 98_200
WASM_MAX_FUNCS = 484
# The file the packager ships. `moon --strip` leaves about 0.46 MB of local symbols in it.
WORKBENCH_MAX_BYTES = 3_300_000

ALL_SCRIPTS = [
    "builtin",
    "vl-100k",
    "stream-flood",
    "focus-keymap",
    "nested-menu",
    "cmd-palette-ime",
    "theme-hotswap",
    "spring-motion",
    "inspector-ext",
    "multi-window-shell",
    "editor-varlist",
    "surface-ext",
    "ax-tree",
]

# --- macOS exact monotonic clock & proc_pid_rusage (zero external dependencies) ---

CLOCK_UPTIME_RAW = 8
RUSAGE_INFO_V4 = 4


class MachTimebaseInfo(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


class RusageInfoV4(ctypes.Structure):
    # Matches <sys/resource.h> `struct rusage_info_v4` on arm64/x86_64 macOS.
    _fields_ = [
        ("ri_uuid", ctypes.c_uint8 * 16),
        ("ri_user_time", ctypes.c_uint64),
        ("ri_system_time", ctypes.c_uint64),
        ("ri_pkg_idle_wkups", ctypes.c_uint64),
        ("ri_interrupt_wkups", ctypes.c_uint64),
        ("ri_pageins", ctypes.c_uint64),
        ("ri_wired_size", ctypes.c_uint64),
        ("ri_resident_size", ctypes.c_uint64),
        ("ri_phys_footprint", ctypes.c_uint64),
        ("ri_proc_start_abstime", ctypes.c_uint64),
        ("ri_proc_exit_abstime", ctypes.c_uint64),
        ("ri_child_user_time", ctypes.c_uint64),
        ("ri_child_system_time", ctypes.c_uint64),
        ("ri_child_pkg_idle_wkups", ctypes.c_uint64),
        ("ri_child_interrupt_wkups", ctypes.c_uint64),
        ("ri_child_pageins", ctypes.c_uint64),
        ("ri_child_elapsed_abstime", ctypes.c_uint64),
        ("ri_diskio_bytesread", ctypes.c_uint64),
        ("ri_diskio_byteswritten", ctypes.c_uint64),
        ("ri_cpu_time_qos_default", ctypes.c_uint64),
        ("ri_cpu_time_qos_maintenance", ctypes.c_uint64),
        ("ri_cpu_time_qos_background", ctypes.c_uint64),
        ("ri_cpu_time_qos_utility", ctypes.c_uint64),
        ("ri_cpu_time_qos_legacy", ctypes.c_uint64),
        ("ri_cpu_time_qos_user_initiated", ctypes.c_uint64),
        ("ri_cpu_time_qos_user_interactive", ctypes.c_uint64),
        ("ri_billed_system_time", ctypes.c_uint64),
        ("ri_serviced_system_time", ctypes.c_uint64),
        ("ri_logical_writes", ctypes.c_uint64),
        ("ri_lifetime_max_phys_footprint", ctypes.c_uint64),
        ("ri_instructions", ctypes.c_uint64),
        ("ri_cycles", ctypes.c_uint64),
        ("ri_billed_energy", ctypes.c_uint64),
        ("ri_serviced_energy", ctypes.c_uint64),
        ("ri_interval_max_phys_footprint", ctypes.c_uint64),
        ("ri_runnable_time", ctypes.c_uint64),
    ]


_LIBC = None
_TIMEBASE = None
if sys.platform == "darwin":
    _LIBC = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
    _LIBC.clock_gettime_nsec_np.argtypes = [ctypes.c_int]
    _LIBC.clock_gettime_nsec_np.restype = ctypes.c_uint64
    _LIBC.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
    _LIBC.proc_pid_rusage.restype = ctypes.c_int
    _LIBC.mach_timebase_info.argtypes = [ctypes.POINTER(MachTimebaseInfo)]
    _LIBC.mach_timebase_info.restype = ctypes.c_int
    _tb = MachTimebaseInfo()
    _LIBC.mach_timebase_info(ctypes.byref(_tb))
    _TIMEBASE = (_tb.numer, _tb.denom if _tb.denom else 1)


def host_uptime_raw_ns() -> int:
    if _LIBC is not None:
        return int(_LIBC.clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    return time.monotonic_ns()


def nearest_rank_percentile(values: list[float], pct: float) -> float:
    """Standard nearest-rank percentile (`ceil(pct/100 * n) - 1`)."""
    if not values:
        raise ValueError("Cannot compute percentile of empty series")
    s = sorted(values)
    idx = max(0, min(len(s) - 1, math.ceil((pct / 100.0) * len(s)) - 1))
    return round(s[idx], 3)


def _descendant_pids(root_pid: int) -> list[int]:
    pids = [root_pid]
    queue = [root_pid]
    seen = {root_pid}
    while queue:
        parent = queue.pop(0)
        res = subprocess.run(
            ["pgrep", "-P", str(parent)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode == 0:
            for line in res.stdout.splitlines():
                line = line.strip()
                if line.isdigit():
                    child = int(line)
                    if child not in seen:
                        seen.add(child)
                        pids.append(child)
                        queue.append(child)
    return pids


def _read_pid_rusage(pid: int) -> dict[str, int] | None:
    if _LIBC is None or _TIMEBASE is None:
        return None
    numer, denom = _TIMEBASE
    info = RusageInfoV4()
    if _LIBC.proc_pid_rusage(pid, RUSAGE_INFO_V4, ctypes.byref(info)) != 0:
        return None
    self_ticks = int(info.ri_user_time) + int(info.ri_system_time)
    child_ticks = int(info.ri_child_user_time) + int(info.ri_child_system_time)
    return {
        "cpu_ns": (self_ticks * numer) // denom,
        "child_cpu_ns": (child_ticks * numer) // denom,
        "phys_footprint_bytes": int(info.ri_phys_footprint),
        "rss_bytes": int(info.ri_resident_size),
    }


class ProcessTreeTracker:
    """Lifecycle-aware whole-process-tree CPU & memory tracker.

    Accounts for processes that exit mid-interval via BOTH macOS `ri_child_user_time +
    ri_child_system_time` (reaped descendants) and per-PID last-observed CPU high-water
    marks (vanished/unreaped/reparented workers), preventing the classic negative/zero-delta
    bug when a worker consumes CPU and exits before the final snapshot.
    """

    def __init__(self, root_pid: int) -> None:
        self.root_pid = root_pid
        self.start_ns: int = 0
        self.end_ns: int = 0
        self.base_root_cpu_ns: int = 0
        self.base_root_child_cpu_ns: int = 0
        self.base_desc_cpu: dict[int, int] = {}
        self.last_root_cpu_ns: int = 0
        self.last_root_child_cpu_ns: int = 0
        self.last_desc_cpu: dict[int, int] = {}
        self.last_live_desc: set[int] = set()
        self.peak_phys_footprint_bytes: int = 0
        self.peak_rss_bytes: int = 0
        self.max_process_count: int = 1
        self.samples: int = 0

    def sample(self) -> bool:
        now = host_uptime_raw_ns()
        root_ru = _read_pid_rusage(self.root_pid)
        if root_ru is None:
            return False
        pids = _descendant_pids(self.root_pid)
        cur_fp = root_ru["phys_footprint_bytes"]
        cur_rss = root_ru["rss_bytes"]
        cur_live: set[int] = set()
        cur_desc_cpu: dict[int, int] = {}
        for pid in pids:
            if pid == self.root_pid:
                continue
            ru = _read_pid_rusage(pid)
            if ru is not None:
                cur_live.add(pid)
                cur_desc_cpu[pid] = ru["cpu_ns"]
                cur_fp += ru["phys_footprint_bytes"]
                cur_rss += ru["rss_bytes"]

        if self.samples == 0:
            self.start_ns = now
            self.base_root_cpu_ns = root_ru["cpu_ns"]
            self.base_root_child_cpu_ns = root_ru["child_cpu_ns"]
            self.base_desc_cpu = dict(cur_desc_cpu)
        self.end_ns = now
        self.last_root_cpu_ns = root_ru["cpu_ns"]
        self.last_root_child_cpu_ns = root_ru["child_cpu_ns"]
        for pid, cns in cur_desc_cpu.items():
            prev = self.last_desc_cpu.get(pid, 0)
            if cns > prev:
                self.last_desc_cpu[pid] = cns
        self.last_live_desc = cur_live
        self.peak_phys_footprint_bytes = max(self.peak_phys_footprint_bytes, cur_fp)
        self.peak_rss_bytes = max(self.peak_rss_bytes, cur_rss)
        self.max_process_count = max(self.max_process_count, 1 + len(cur_live))
        self.samples += 1
        return True

    def summary(self) -> dict[str, Any]:
        if self.samples == 0:
            return {
                "process_tree_count_max": 0,
                "process_tree_phys_footprint_mib": 0.0,
                "process_tree_rss_mib": 0.0,
                "process_tree_cpu_ms": 0.0,
                "process_tree_cpu_pct": 0.0,
            }
        delta_root = max(0, self.last_root_cpu_ns - self.base_root_cpu_ns)
        delta_reaped = max(0, self.last_root_child_cpu_ns - self.base_root_child_cpu_ns)
        delta_live = 0
        delta_vanished = 0
        for pid, last_cns in self.last_desc_cpu.items():
            base_cns = self.base_desc_cpu.get(pid, 0)
            d = max(0, last_cns - base_cns)
            if pid in self.last_live_desc:
                delta_live += d
            else:
                delta_vanished += d
        # Kernel `ri_child_*` captures exact CPU of all reaped children (even short-lived ones
        # that exited between polls); `delta_vanished` lower-bounds unreaped/reparented exits.
        total_cpu_ns = delta_root + delta_live + max(delta_reaped, delta_vanished)
        dt_ns = max(1, self.end_ns - self.start_ns)
        cpu_pct = (total_cpu_ns * 100.0) / dt_ns if self.end_ns > self.start_ns else 0.0
        return {
            "process_tree_count_max": self.max_process_count,
            "process_tree_phys_footprint_mib": round(
                self.peak_phys_footprint_bytes / (1024 * 1024), 2
            ),
            "process_tree_rss_mib": round(self.peak_rss_bytes / (1024 * 1024), 2),
            "process_tree_cpu_ms": round(total_cpu_ns / 1e6, 3),
            "process_tree_cpu_pct": round(cpu_pct, 4),
        }


def inspect_wasm(path: Path) -> tuple[int, int, int]:
    data = path.read_bytes()
    size = len(data)
    pos = 8

    def uleb(b: bytes, i: int) -> tuple[int, int]:
        r, s = 0, 0
        while True:
            byte = b[i]
            i += 1
            r |= (byte & 0x7F) << s
            if not (byte & 0x80):
                return r, i
            s += 7

    imports = 0
    funcs = 0
    while pos < size:
        sid = data[pos]
        pos += 1
        slen, pos = uleb(data, pos)
        end = pos + slen
        if sid == 2:
            imports, _ = uleb(data, pos)
        elif sid == 3:
            funcs, _ = uleb(data, pos)
        pos = end
    return size, funcs, imports


def cmd_output(cmd: list[str]) -> str:
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, check=False, cwd=REPO_ROOT)
        return res.stdout.strip()
    except OSError:
        return ""


def find_electron_binary() -> str | None:
    local = ELECTRON_DIR / "node_modules/.bin/electron"
    if local.exists() and os.access(local, os.X_OK):
        return str(local)
    return shutil.which("electron")


def collect_disclosure() -> dict[str, Any]:
    mem_bytes = cmd_output(["sysctl", "-n", "hw.memsize"])
    mem_gib = round(int(mem_bytes) / (1024**3), 1) if mem_bytes.isdigit() else 0.0
    display_info = cmd_output(["system_profiler", "SPDisplaysDataType"])
    display_lines = [
        ln.strip()
        for ln in display_info.splitlines()
        if any(
            k in ln
            for k in (
                "Display Type:",
                "Resolution:",
                "UI Looks like:",
                "Refresh",
                "Main Display:",
            )
        )
    ]
    power = cmd_output(["pmset", "-g", "batt"])
    electron_bin = find_electron_binary()
    electron_ver = cmd_output([electron_bin, "--version"]) if electron_bin else "not installed"
    return {
        "date_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "git_sha": cmd_output(["git", "rev-parse", "--short", "HEAD"]),
        "chip": cmd_output(["sysctl", "-n", "machdep.cpu.brand_string"]) or platform.processor(),
        "memory_gib": mem_gib,
        "macos_product_version": cmd_output(["sw_vers", "-productVersion"]),
        "macos_build_version": cmd_output(["sw_vers", "-buildVersion"]),
        "display_summary": display_lines[:10],
        "power_source": power.splitlines()[0] if power else "unknown",
        "page_cache_state": "warm (not purged; post-build local SSD)",
        "mtl_debug_layer": os.environ.get("MTL_DEBUG_LAYER", "0"),
        "moon_version": cmd_output(["moon", "version", "--all"]).replace("\n", "; "),
        "clang_version": cmd_output(["/usr/bin/clang", "--version"]).splitlines()[0]
        if Path("/usr/bin/clang").exists()
        else cmd_output(["clang", "--version"]).splitlines()[0],
        "node_version": cmd_output(["node", "--version"]) or "not installed",
        "electron_version": electron_ver,
        "nsh_status": "NSH: not measured",
    }


def parse_bench_json(stdout: str) -> dict[str, Any]:
    for line in stdout.splitlines():
        if line.startswith("BENCH_JSON:"):
            return json.loads(line[len("BENCH_JSON:") :])
    raise RuntimeError(f"No BENCH_JSON line found in output:\n{stdout}")


def shipped_size(binary: Path) -> int:
    sys.path.insert(0, str(REPO_ROOT / "scripts"))
    from package_app import strip_and_sign

    with tempfile.TemporaryDirectory() as tmp:
        copy = Path(tmp) / binary.name
        shutil.copy2(binary, copy)
        strip_and_sign(copy)
        return copy.stat().st_size


def run_ci_mode(skip_native: bool, skip_wasm: bool) -> int:
    print("=== NativeBit Phase 3 PR CI Deterministic Benchmark Gate ===")
    if not skip_wasm:
        if not WASM_PATH.exists():
            sys.exit(
                f"Missing {WASM_PATH}; run `moon build --target wasm-gc --release --strip examples/web_preview` first."
            )
        w_size, w_funcs, w_imports = inspect_wasm(WASM_PATH)
        print(
            f"web_preview.wasm: {w_size} B (limit <= {WASM_MAX_BYTES}), {w_funcs} funcs (limit <= {WASM_MAX_FUNCS}), {w_imports} imports"
        )
        if w_size > WASM_MAX_BYTES or w_funcs > WASM_MAX_FUNCS or w_imports != 0:
            sys.exit("WASM CI GATE FAILED")

    if not skip_native:
        for path in (WORKBENCH_BIN, SCRIPTS_BIN):
            if not path.exists():
                sys.exit(
                    f"Missing {path}; run `moon build --target native --release --strip apps/workbench apps/workbench_gates` first."
                )
        wb_size = shipped_size(WORKBENCH_BIN)
        print(f"workbench.exe as packaged: {wb_size} B (limit <= {WORKBENCH_MAX_BYTES})")
        if wb_size > WORKBENCH_MAX_BYTES:
            sys.exit(f"NATIVE BINARY SIZE GATE FAILED: {wb_size} > {WORKBENCH_MAX_BYTES}")
        for s in ALL_SCRIPTS:
            res = subprocess.run(
                [str(SCRIPTS_BIN), "--script", s],
                capture_output=True,
                text=True,
                check=False,
                cwd=REPO_ROOT,
            )
            out = res.stdout.strip()
            if res.returncode != 0 or ": PASS" not in out:
                sys.exit(
                    f"SCRIPT GATE FAILED ({s}): rc={res.returncode}\n{res.stdout}\n{res.stderr}"
                )
            print(out)
        # The TSX screens the package tests load; linking needs QuickJS-NG
        # (`packages/runtime/quickjs/build.sh`) built first.
        subprocess.run(["bash", "bench/bench_gate/tsx/build.sh"], cwd=REPO_ROOT, check=True)
        result = subprocess.run(
            ["moon", "test", "--target", "native", "--deny-warn", BENCH_GATE_PACKAGE],
            cwd=REPO_ROOT,
            check=False,
        )
        if result.returncode != 0:
            sys.exit(f"BENCHMARK PARITY GATE FAILED: rc={result.returncode}")

    print("BENCH_CI_GATE_PASS")
    return 0


def run_live_w0(n_runs: int, bin_path: Path = WORKBENCH_BIN) -> dict[str, Any]:
    env = os.environ.copy()
    env["MTL_DEBUG_LAYER"] = "0"
    runs: list[dict[str, Any]] = []
    failed = 0
    for _ in range(n_runs):
        spawn_ns = host_uptime_raw_ns()
        res = subprocess.run(
            [str(bin_path), "--bench-live", "W0", "--spawn-ns", str(spawn_ns)],
            capture_output=True,
            text=True,
            check=False,
            env=env,
            cwd=REPO_ROOT,
        )
        try:
            r = parse_bench_json(res.stdout)
        except Exception:
            failed += 1
            continue
        if (
            res.returncode != 0
            or not bool(r.get("presented"))
            or r.get("spawn_to_first_present_ms") is None
        ):
            failed += 1
            continue
        runs.append(r)

    if len(runs) != n_runs:
        raise RuntimeError(
            f"W0 failed presentation gate: only {len(runs)}/{n_runs} valid hardware presentations (failed={failed})"
        )
    spawn_vals = [float(r["spawn_to_first_present_ms"]) for r in runs]
    entry_vals = [float(r["entry_to_first_present_ms"]) for r in runs]
    gpu_vals = [float(r["first_frame_gpu_us"]) for r in runs]
    return {
        "n": n_runs,
        "valid_presentations": len(runs),
        "failed_presentations": failed,
        "display_hz": runs[0].get("display_hz", 0),
        "spawn_to_first_present_p50_ms": round(statistics.median(spawn_vals), 3),
        "spawn_to_first_present_p95_ms": nearest_rank_percentile(spawn_vals, 95),
        "spawn_to_first_present_min_ms": round(min(spawn_vals), 3),
        "spawn_to_first_present_max_ms": round(max(spawn_vals), 3),
        "entry_to_first_present_p50_ms": round(statistics.median(entry_vals), 3),
        "first_frame_gpu_p50_us": round(statistics.median(gpu_vals), 2),
        "runs": runs,
    }


def _read_apple_footprint_net_mib(pid: int) -> float | None:
    if sys.platform != "darwin":
        return None
    fp_res = subprocess.run(
        ["footprint", "-p", str(pid)], capture_output=True, text=True, check=False
    )
    for ln in fp_res.stdout.splitlines():
        if "Footprint:" in ln:
            parts = ln.split("Footprint:", 1)[1].strip().split()
            if len(parts) >= 2:
                try:
                    val = float(parts[0])
                    unit = parts[1].upper()
                    if unit == "KB":
                        return round(val / 1024.0, 2)
                    if unit == "GB":
                        return round(val * 1024.0, 2)
                    return round(val, 2)
                except ValueError:
                    return None
    return None


def run_monitored_idle(cmd: list[str], idle_ms: int, env: dict[str, str]) -> dict[str, Any]:
    with subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1,
        env=env,
        cwd=REPO_ROOT,
    ) as proc:
        assert proc.stdout is not None
        out_lines: list[str] = []
        ready = False
        while True:
            ln = proc.stdout.readline()
            if not ln:
                break
            out_lines.append(ln)
            if "BENCH_IDLE_READY" in ln:
                ready = True
                break

        tracker = ProcessTreeTracker(proc.pid)
        tracker.sample()
        apple_net_mib = _read_apple_footprint_net_mib(proc.pid)
        t0 = host_uptime_raw_ns()
        while proc.poll() is None:
            tracker.sample()
            if (host_uptime_raw_ns() - t0) / 1e6 >= idle_ms - 400:
                break
            time.sleep(0.5)
        tracker.sample()

        rest_out = proc.stdout.read()
        err = proc.stderr.read() if proc.stderr is not None else ""
        proc.wait(timeout=30)
        rc = proc.returncode
    out_lines.append(rest_out)
    if rc != 0:
        raise RuntimeError(f"Idle workload failed (rc={rc}): {err}")
    parsed = parse_bench_json("".join(out_lines))
    parsed["ready_observed"] = ready
    summary = tracker.summary()
    parsed.update(summary)
    parsed["process_tree_idle_cpu_pct"] = summary["process_tree_cpu_pct"]
    if apple_net_mib is not None:
        parsed["apple_footprint_net_mib"] = apple_net_mib
    return parsed


def run_monitored_workload(cmd: list[str], env: dict[str, str]) -> dict[str, Any]:
    with subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        env=env,
        cwd=REPO_ROOT,
    ) as proc:
        tracker = ProcessTreeTracker(proc.pid)
        while proc.poll() is None:
            tracker.sample()
            time.sleep(0.05)
        out, err = proc.communicate(timeout=60)
        rc = proc.returncode
    if rc != 0:
        raise RuntimeError(f"Workload {cmd} failed (rc={rc}): {err}\n{out}")
    parsed = parse_bench_json(out)
    if parsed.get("valid") is False:
        raise RuntimeError(f"Workload {cmd} reported valid=false: {parsed}")
    parsed.update(tracker.summary())
    return parsed


def run_electron_w0(electron_bin: str, n_runs: int) -> dict[str, Any]:
    """Measure Electron W0 spawn -> first post-paint BENCH_JSON line (never waiting for exit)."""
    w0_list: list[dict[str, Any]] = []
    for _ in range(n_runs):
        t_spawn = host_uptime_raw_ns()
        with subprocess.Popen(
            [electron_bin, str(ELECTRON_DIR), "--workload", "W0"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
            cwd=REPO_ROOT,
        ) as proc:
            assert proc.stdout is not None
            parsed: dict[str, Any] | None = None
            t_paint: int | None = None
            while True:
                ln = proc.stdout.readline()
                if not ln:
                    break
                if ln.startswith("BENCH_JSON:"):
                    t_paint = host_uptime_raw_ns()
                    parsed = json.loads(ln[len("BENCH_JSON:") :])
                    break
            # Do NOT charge shutdown/teardown time to first paint; clean up afterwards.
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
        if parsed is None or t_paint is None:
            raise RuntimeError("Electron W0 exited without emitting BENCH_JSON first-paint line")
        parsed["spawn_to_first_paint_ms"] = round((t_paint - t_spawn) / 1e6, 3)
        w0_list.append(parsed)

    sp = [float(r["spawn_to_first_paint_ms"]) for r in w0_list]
    return {
        "n": n_runs,
        "spawn_to_first_paint_p50_ms": round(statistics.median(sp), 3),
        "spawn_to_first_paint_p95_ms": nearest_rank_percentile(sp, 95),
        "spawn_to_first_paint_min_ms": round(min(sp), 3),
        "spawn_to_first_paint_max_ms": round(max(sp), 3),
        "electron_version": w0_list[0].get("electron_version", ""),
        "chromium_version": w0_list[0].get("chromium_version", ""),
    }


def run_electron_live(electron_bin: str, w0_runs: int, idle_ms: int) -> dict[str, Any]:
    env = os.environ.copy()
    out: dict[str, Any] = {"binary": electron_bin}
    out["W0"] = run_electron_w0(electron_bin, w0_runs)
    out["W1"] = run_monitored_idle(
        [electron_bin, str(ELECTRON_DIR), "--workload", "W1", "--idle-ms", str(idle_ms)],
        idle_ms,
        env,
    )
    for wl in ("W2", "W3", "W4", "W5", "W6", "W7"):
        out[wl] = run_monitored_workload(
            [electron_bin, str(ELECTRON_DIR), "--workload", wl],
            env,
        )
    return out


def run_live_mode(out_json: Path, w0_runs: int, idle_ms: int) -> int:
    if not WORKBENCH_BIN.exists():
        sys.exit(f"Missing {WORKBENCH_BIN}; build release workbench first.")
    if not WASM_PATH.exists():
        sys.exit(f"Missing {WASM_PATH}; build release web_preview first.")
    w_size, w_funcs, w_imports = inspect_wasm(WASM_PATH)
    disclosure = collect_disclosure()
    env = os.environ.copy()
    env["MTL_DEBUG_LAYER"] = "0"
    print("=== NativeBit Phase 3 Live Hardware Benchmark (MTL_DEBUG_LAYER=0) ===")
    print(
        f"Host: {disclosure['chip']} / {disclosure['memory_gib']} GiB / macOS {disclosure['macos_product_version']} ({disclosure['macos_build_version']}) / {disclosure['power_source']}"
    )

    nb_results: dict[str, Any] = {
        "binary_bytes": WORKBENCH_BIN.stat().st_size,
        "web_preview_wasm": {"bytes": w_size, "defined_funcs": w_funcs, "imports": w_imports},
    }
    print(f"Running W0 (cold startup, N={w0_runs})...")
    nb_results["W0"] = run_live_w0(w0_runs)
    print(
        f"  W0 p50={nb_results['W0']['spawn_to_first_present_p50_ms']} ms "
        f"(p95={nb_results['W0']['spawn_to_first_present_p95_ms']} ms, "
        f"valid={nb_results['W0']['valid_presentations']}/{w0_runs}, "
        f"display_hz={nb_results['W0']['display_hz']})"
    )

    print(f"Running W1 (idle {idle_ms} ms after 1s settle, process-tree phys_footprint & CPU%)...")
    nb_results["W1"] = run_monitored_idle(
        [str(WORKBENCH_BIN), "--bench-live", "W1", "--idle-ms", str(idle_ms)],
        idle_ms,
        env,
    )
    print(
        f"  W1 idle_cpu={nb_results['W1']['process_tree_idle_cpu_pct']}% "
        f"phys_footprint={nb_results['W1']['process_tree_phys_footprint_mib']} MiB "
        f"apple_net={nb_results['W1'].get('apple_footprint_net_mib')} MiB "
        f"ticks={nb_results['W1']['idle_ticks']} submits={nb_results['W1']['idle_submits']}"
    )

    for wl in ("W2", "W3", "W4", "W5", "W6", "W7"):
        print(f"Running {wl}...")
        nb_results[wl] = run_monitored_workload(
            [str(WORKBENCH_BIN), "--bench-live", wl],
            env,
        )
        print(f"  {wl}: {json.dumps(nb_results[wl])}")

    electron_bin = find_electron_binary()
    electron_results: Any = (
        "Electron: not installed on this host (install devDependencies in bench/electron-baseline to run peer comparison)"
        if electron_bin is None
        else run_electron_live(electron_bin, w0_runs, idle_ms)
    )

    payload = {
        "disclosure": disclosure,
        "nativebit": nb_results,
        "electron": electron_results,
        "nsh": "NSH: not measured",
    }
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote live benchmark report JSON to {out_json}")
    return 0


COMPARE_REFERENCE = "signal"
COMPARE_IMPLS = (COMPARE_REFERENCE, "tsx")
COMPARE_SAMPLE_TIMEOUT_SECONDS = 120
COMPARE_FRAMES = {"W2": 240, "W3": 120, "W5": 60, "W6": 60, "W8": 600}
COMPARE_GATES = {
    "W2": ("cpu_p95_ms", "elapsed_p95_ms"),
    "W8": ("cpu_p99_ms", "elapsed_p99_ms"),
    "W3": ("elapsed_p95_ms",),
    "W5": ("cpu_p95_ms",),
    "W6": ("elapsed_p95_ms",),
}
COMPARE_METRICS = (
    "cpu_p50_ms", "cpu_p95_ms", "cpu_p99_ms",
    "elapsed_p50_ms", "elapsed_p95_ms", "elapsed_p99_ms",
    "gpu_p50_ms", "gpu_p95_ms", "commit_complete_p95_ms",
    "shape_cpu_total_ms", "shape_wall_total_ms", "shape_cpu_p95_ms",
    "shape_cpu_pct", "shape_calls", "glyph_hits", "glyph_misses",
)
COMPARE_TSX_HANDLER_CALLS = {"W2": 0, "W8": 1, "W3": 0, "W5": 0, "W6": 0}
COMPARE_TSX_ZERO_JS_ENTRIES = {"W2", "W3", "W5", "W6"}
COMPARE_SHAPE_COUNTERS = ("shape_calls", "glyph_hits")


def numeric_metric(value: Any) -> int | float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


def compare_sample_error(workload: str, implementation: str, sample: dict[str, Any]) -> str | None:
    if "error" in sample:
        return sample["error"]
    frames = COMPARE_FRAMES[workload]
    if sample.get("frames") != frames or sample.get("accepted") != frames:
        return f"expected {frames} accepted frames"
    if sample.get("valid") is not True:
        return "sample failed the benchmark's GPU timing or visible text validation"
    nodes = sample.get("node_counts")
    if not isinstance(nodes, list) or len(nodes) != frames or any(type(n) is not int or n <= 0 for n in nodes):
        return f"expected {frames} positive scene node counts"
    digests = sample.get("text_digests")
    if not isinstance(digests, list) or len(digests) != frames or any(not isinstance(d, str) or not d for d in digests):
        return f"expected {frames} nonempty text digests"
    packet_digests = sample.get("normalized_nbfp_digests")
    if not isinstance(packet_digests, list) or len(packet_digests) != frames or any(
        not isinstance(d, str) or not d for d in packet_digests
    ):
        return f"expected {frames} nonempty normalized NBFP digests"
    if workload in ("W3", "W5", "W6"):
        overlays = sample.get("overlay_digests")
        if not isinstance(overlays, list) or len(overlays) != frames or any(not isinstance(d, str) or not d for d in overlays):
            return f"expected {frames} nonempty overlay digests"
    for metric in COMPARE_SHAPE_COUNTERS:
        value = sample.get(metric)
        if type(value) is not int or value < 0:
            return f"missing or invalid shape counter: {metric}"
    for key in COMPARE_GATES[workload]:
        value = numeric_metric(sample.get(key))
        if value is None or value < 0:
            return f"invalid timing metric: {key}"
    if workload == "W6":
        for metric, expected in W6_HARD_METRICS.items():
            value = sample.get(metric)
            if type(value) is not type(expected) or (type(value) is int and value < 0):
                return f"missing or invalid W6 behavior metric: {metric}"
    if implementation == "tsx":
        expected = COMPARE_TSX_HANDLER_CALLS[workload]
        calls = sample.get("app_handler_calls")
        if not isinstance(calls, list) or len(calls) != frames:
            return f"expected {frames} app handler call counts"
        for frame, n in enumerate(calls, 1):
            if type(n) is not int or n != expected:
                return f"frame {frame}: {n} app handler calls, expected {expected}"
        entries = sample.get("js_entries")
        if not isinstance(entries, list) or len(entries) != frames or any(
            type(n) is not int or n < 0 for n in entries
        ):
            return f"expected {frames} nonnegative JS entry counts"
        if workload in COMPARE_TSX_ZERO_JS_ENTRIES:
            for frame, n in enumerate(entries, 1):
                if n != 0:
                    return f"frame {frame}: {n} JS entries, expected 0"
    return None


W6_HARD_METRICS: dict[str, int | bool] = {"discard_ime": 0, "marked_preserved": True, "ime_l1a_l4_dispatches": 0}


def compare_parity(reference: dict[str, Any], sample: dict[str, Any]) -> str | None:
    for frame, (expected, actual) in enumerate(zip(reference["text_digests"], sample["text_digests"]), 1):
        if expected != actual:
            return f"frame {frame}: visible text digest differs"
    if "overlay_digests" in reference and "overlay_digests" in sample:
        for frame, (expected, actual) in enumerate(zip(reference["overlay_digests"], sample["overlay_digests"]), 1):
            if expected != actual:
                return f"frame {frame}: text overlay digest differs"
    for frame, (expected, actual) in enumerate(zip(reference["node_counts"], sample["node_counts"]), 1):
        if abs(expected - actual) * 100 > expected * 5:
            return f"frame {frame}: {actual} scene nodes vs {expected} in Signal (limit 5%)"
    for frame, (expected, actual) in enumerate(
        zip(reference["normalized_nbfp_digests"], sample["normalized_nbfp_digests"]), 1
    ):
        if expected != actual:
            return f"frame {frame}: normalized NBFP digest differs"
    for metric in COMPARE_SHAPE_COUNTERS:
        if (actual := sample[metric]) != (expected := reference[metric]):
            return f"{metric}: {actual} vs {expected} in Signal"
    return None


def compare_verdict(
    workload: str, samples: dict[str, list[dict[str, Any]]], rounds: int
) -> dict[str, Any]:
    results: dict[str, Any] = {}
    baseline = samples[COMPARE_REFERENCE]
    for implementation in COMPARE_IMPLS:
        runs = samples[implementation]
        result: dict[str, Any] = {"runs": runs}
        results[implementation] = result
        is_reference = implementation == COMPARE_REFERENCE
        if len(runs) == 1 and runs[0].get("status") == "unavailable" and not is_reference:
            result["status"] = "unavailable"
            continue
        errors = []
        if len(runs) != rounds:
            errors.append(f"expected {rounds} rounds, got {len(runs)}")
        for index, run in enumerate(runs, 1):
            if reason := compare_sample_error(workload, implementation, run):
                errors.append(f"round {index}: {reason}")
        hard_gates = {}
        if not errors and workload == "W6":
            for key, expected in W6_HARD_METRICS.items():
                actual = [run[key] for run in runs]
                hard_gates[key] = {"expected": expected, "actual": actual, "pass": all(value == expected for value in actual)}
            result["hard_gates"] = hard_gates
        if not errors and is_reference:
            if any(not gate["pass"] for gate in hard_gates.values()):
                errors.append("Signal reference failed a W6 behavior gate")
            for index, run in enumerate(runs[1:], 2):
                if reason := compare_parity(baseline[0], run):
                    errors.append(f"round {index} vs round 1: {reason}")
        if not errors and not is_reference:
            if results[COMPARE_REFERENCE]["status"] == "invalid":
                errors.append("Signal reference is invalid")
            else:
                for index, (reference, run) in enumerate(zip(baseline, runs), 1):
                    if reason := compare_parity(reference, run):
                        errors.append(f"round {index}: {reason}")
        if errors:
            result.update(status="invalid", errors=errors)
            continue
        medians = {}
        for key in COMPARE_METRICS:
            values = [value for run in runs if (value := numeric_metric(run.get(key))) is not None]
            if len(values) == rounds:
                medians[key] = statistics.median(values)
        result["medians"] = medians
        if is_reference:
            result["status"] = "reference"
            continue
        reference_medians = results[COMPARE_REFERENCE]["medians"]
        gates = {
            key: {
                "reference": reference_medians[key],
                "actual": medians[key],
                "pass": medians[key] <= reference_medians[key],
            }
            for key in COMPARE_GATES[workload]
        }
        passed = all(gate["pass"] for gate in gates.values()) and all(
            gate["pass"] for gate in hard_gates.values()
        )
        paired = {}
        for key in gates:
            deltas = [run[key] - reference[key] for reference, run in zip(baseline, runs)]
            paired[key] = {
                "median_delta_ms": statistics.median(deltas),
                "faster": sum(delta < 0 for delta in deltas),
                "tied": deltas.count(0),
                "slower": sum(delta > 0 for delta in deltas),
            }
        result.update(status="pass" if passed else "fail", gates=gates, paired=paired)
    return results


def run_compare_sample(workload: str, implementation: str, env: dict[str, str]) -> dict[str, Any]:
    try:
        result = subprocess.run(
            [str(BENCH_GATE_BIN), "--workload", workload, "--impl", implementation],
            capture_output=True,
            text=True,
            cwd=REPO_ROOT,
            env=env,
            timeout=COMPARE_SAMPLE_TIMEOUT_SECONDS,
        )
    except subprocess.TimeoutExpired:
        return {"error": f"bench_gate timed out after {COMPARE_SAMPLE_TIMEOUT_SECONDS}s"}
    if result.returncode != 0:
        return {"error": f"bench_gate exited {result.returncode}: {(result.stderr or result.stdout).strip()}"}
    try:
        sample = parse_bench_json(result.stdout)
    except (ValueError, RuntimeError) as error:
        return {"error": str(error)}
    if not isinstance(sample, dict) or sample.get("workload") != workload or sample.get("impl") != implementation:
        return {"error": "BENCH_JSON workload or implementation does not match the invocation"}
    return sample


def run_compare_mode(out_json: Path, workloads: list[str], rounds: int) -> int:
    env = os.environ.copy()
    env["MTL_DEBUG_LAYER"] = "0"
    env.setdefault("MACOSX_DEPLOYMENT_TARGET", "14.0")
    subprocess.run(
        ["bash", "bench/bench_gate/tsx/build.sh", *workloads],
        cwd=REPO_ROOT,
        env=env,
        check=True,
    )
    subprocess.run(
        ["moon", "build", "--target", "native", "--release", BENCH_GATE_PACKAGE],
        cwd=REPO_ROOT,
        env=env,
        check=True,
    )
    disclosure = collect_disclosure()
    disclosure["mtl_debug_layer"] = env["MTL_DEBUG_LAYER"]
    disclosure["macosx_deployment_target"] = env["MACOSX_DEPLOYMENT_TARGET"]
    disclosure["bun_version"] = cmd_output(["bun", "--version"]) or "not installed"
    sha = cmd_output(["git", "rev-parse", "HEAD"])
    suffix = "-dirty" if cmd_output(["git", "status", "--porcelain"]) else ""
    disclosure["git_sha"] = f"{sha[:7]}{suffix}"
    commit_shas = dict.fromkeys(COMPARE_IMPLS)
    workloads_result = {}
    round_orders: dict[str, list[list[str]]] = {}
    for workload in workloads:
        samples: dict[str, list[dict[str, Any]]] = {implementation: [] for implementation in COMPARE_IMPLS}
        round_orders[workload] = []
        for index in range(rounds):
            start = index % len(COMPARE_IMPLS)
            order = COMPARE_IMPLS[start:] + COMPARE_IMPLS[:start]
            sampled = []
            for implementation in order:
                runs = samples[implementation]
                if runs and runs[-1].get("status") == "unavailable":
                    continue
                print(f"Running {workload} {implementation} ({index + 1}/{rounds})...", flush=True)
                runs.append(run_compare_sample(workload, implementation, env))
                if runs[-1].get("status") != "unavailable":
                    sampled.append(implementation)
                    commit_shas[implementation] = f"{sha}{suffix}"
            round_orders[workload].append(sampled)
        results = compare_verdict(workload, samples, rounds)
        workloads_result[workload] = results
        print(f"{workload}: " + ", ".join(f"{name}={result['status']}" for name, result in results.items()))
    statuses = {result["status"] for results in workloads_result.values() for result in results.values()}
    verdict = "pass"
    if "invalid" in statuses:
        verdict = "invalid"
    elif "fail" in statuses:
        verdict = "fail"
    elif "unavailable" in statuses:
        verdict = "incomplete"
    payload = {
        "verdict": verdict,
        "rounds": rounds,
        "disclosure": disclosure,
        "commit_shas": commit_shas,
        "round_orders": round_orders,
        "workloads": workloads_result,
    }
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote benchmark comparison JSON to {out_json}")
    return int(verdict == "invalid")


def main() -> int:
    ap = argparse.ArgumentParser(description="NativeBit benchmark runner")
    ap.add_argument("--mode", choices=["ci", "live", "compare"], default="ci")
    ap.add_argument("--skip-native", action="store_true", help="In CI mode, check only web_preview.wasm")
    ap.add_argument("--skip-wasm", action="store_true", help="In CI mode, skip web_preview.wasm check")
    ap.add_argument("--out-json", type=Path)
    ap.add_argument("--w0-runs", type=int, default=10)
    ap.add_argument("--idle-ms", type=int, default=10_000)
    ap.add_argument("--workloads", default=",".join(COMPARE_FRAMES), help="Comma-separated workloads in compare mode")
    ap.add_argument("--rounds", type=int, default=3, help="Interleaved runs per workload in compare mode")
    args = ap.parse_args()
    if args.mode == "ci":
        return run_ci_mode(args.skip_native, args.skip_wasm)
    if args.mode == "compare":
        workloads = args.workloads.split(",")
        if len(set(workloads)) != len(workloads) or any(workload not in COMPARE_FRAMES for workload in workloads):
            ap.error(f"--workloads must name distinct workloads from {','.join(COMPARE_FRAMES)}")
        if args.rounds < 1:
            ap.error("--rounds must be positive")
        return run_compare_mode(
            args.out_json or REPO_ROOT / "_build/bench/compare_results.json",
            workloads,
            args.rounds,
        )
    return run_live_mode(
        args.out_json or REPO_ROOT / "_build/bench/phase3_live_results.json",
        args.w0_runs,
        args.idle_ms,
    )


if __name__ == "__main__":
    raise SystemExit(main())

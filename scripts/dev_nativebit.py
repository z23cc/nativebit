#!/usr/bin/env python3
"""Restart an external NativeBit app when its project files settle."""

from __future__ import annotations

import argparse
import ctypes
import math
import os
import runpy
import signal
import stat
import subprocess
import sys
import time
from collections.abc import Callable
from pathlib import Path

IGNORED = {
    ".DS_Store", ".git", ".hg", ".svn", ".mooncakes", ".moonagent",
    "_build", "target", "node_modules", "__pycache__",
}


def report(message: str) -> None:
    print(f"nativebit dev: {message}", file=sys.stderr, flush=True)


def redirected_outputs() -> set[tuple[int, int]]:
    files = set()
    for fd in (1, 2):
        try:
            info = os.fstat(fd)
        except OSError:
            continue
        if stat.S_ISREG(info.st_mode) and info.st_ino:
            files.add((info.st_dev, info.st_ino))
    return files


def snapshot(
    project: Path, output_files: set[tuple[int, int]]
) -> dict[str, tuple[int, int, int, int]]:
    files = {}
    directories = [os.fspath(project)]
    while directories:
        with os.scandir(directories.pop()) as entries:
            for entry in entries:
                if entry.name in IGNORED or entry.name.endswith(".pyc"):
                    continue
                info = entry.stat(follow_symlinks=False)
                if getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                    continue
                if stat.S_ISDIR(info.st_mode):
                    directories.append(entry.path)
                elif stat.S_ISREG(info.st_mode):
                    if output_files:
                        # On Windows, DirEntry.stat() leaves the file ID unset.
                        if sys.platform == "win32":
                            info = os.stat(entry.path, follow_symlinks=False)
                        if (info.st_dev, info.st_ino) in output_files:
                            continue
                    files[entry.path] = (info.st_mtime_ns, info.st_ctime_ns, info.st_size, info.st_ino)
    return files


if sys.platform == "win32":
    class WindowsJob:
        def __init__(self) -> None:
            from ctypes import wintypes

            class BasicLimits(ctypes.Structure):
                _fields_ = [
                    ("per_process_time", ctypes.c_int64),
                    ("per_job_time", ctypes.c_int64),
                    ("flags", wintypes.DWORD),
                    ("min_working_set", ctypes.c_size_t),
                    ("max_working_set", ctypes.c_size_t),
                    ("active_processes", wintypes.DWORD),
                    ("affinity", ctypes.c_size_t),
                    ("priority", wintypes.DWORD),
                    ("scheduling_class", wintypes.DWORD),
                ]

            class ExtendedLimits(ctypes.Structure):
                _fields_ = [
                    ("basic", BasicLimits),
                    ("io_counters", ctypes.c_uint64 * 6),
                    ("process_memory", ctypes.c_size_t),
                    ("job_memory", ctypes.c_size_t),
                    ("peak_process_memory", ctypes.c_size_t),
                    ("peak_job_memory", ctypes.c_size_t),
                ]

            self.api = ctypes.WinDLL("kernel32", use_last_error=True)
            self.api.CreateJobObjectW.argtypes = [ctypes.c_void_p, wintypes.LPCWSTR]
            self.api.CreateJobObjectW.restype = wintypes.HANDLE
            self.api.SetInformationJobObject.argtypes = [
                wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD,
            ]
            self.api.SetInformationJobObject.restype = wintypes.BOOL
            self.api.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
            self.api.AssignProcessToJobObject.restype = wintypes.BOOL
            self.api.CloseHandle.argtypes = [wintypes.HANDLE]
            self.api.CloseHandle.restype = wintypes.BOOL

            self.handle = self.api.CreateJobObjectW(None, None)
            if not self.handle:
                raise ctypes.WinError(ctypes.get_last_error())
            limits = ExtendedLimits()
            limits.basic.flags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if not self.api.SetInformationJobObject(
                self.handle, 9, ctypes.byref(limits), ctypes.sizeof(limits)
            ):
                error = ctypes.get_last_error()
                self.close()
                raise ctypes.WinError(error)

        def assign(self, child: subprocess.Popen) -> None:
            # Open the process by PID while it is waiting at the startup gate.
            from ctypes import wintypes

            self.api.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
            self.api.OpenProcess.restype = wintypes.HANDLE
            process = self.api.OpenProcess(0x0101, False, child.pid)  # SET_QUOTA | TERMINATE
            if not process:
                raise ctypes.WinError(ctypes.get_last_error())
            try:
                if not self.api.AssignProcessToJobObject(self.handle, process):
                    raise ctypes.WinError(ctypes.get_last_error())
            finally:
                self.api.CloseHandle(process)

        def close(self) -> None:
            self.api.CloseHandle(self.handle)


    def gated_run() -> None:
        def interrupt(*_args: object) -> None:
            raise KeyboardInterrupt

        signal.signal(signal.SIGBREAK, interrupt)
        # Wait until the parent attaches this process to its job before CLI code can spawn.
        if sys.stdin.buffer.read(1) != b"1":
            return
        sys.argv = sys.argv[2:]
        try:
            runpy.run_path(sys.argv[0], run_name="__main__")
        except KeyboardInterrupt:
            pass


class Run:
    def __init__(self, project: Path, target: str | None, locked: bool = False) -> None:
        script = Path(__file__).resolve()
        command = [str(script.with_name("nativebit.py")), "run", str(project)]
        if target:
            command += ["--target", target]
        if locked:
            command.append("--locked")
        python = [sys.executable, "-B"]
        if sys.platform != "win32":
            self.child = subprocess.Popen(
                python + command, cwd=project, stdin=subprocess.DEVNULL, start_new_session=True,
            )
            return

        self.job = WindowsJob()
        try:
            self.child = subprocess.Popen(
                python + [str(script), "--windows-child"] + command,
                cwd=project,
                stdin=subprocess.PIPE,
                creationflags=subprocess.CREATE_NEW_PROCESS_GROUP,
            )
        except BaseException:
            self.job.close()
            raise
        try:
            assert self.child.stdin is not None
            with self.child.stdin as gate:
                self.job.assign(self.child)
                gate.write(b"1")
        except BaseException:
            self.job.close()
            self.child.wait()
            raise

    def stop(self) -> None:
        if sys.platform == "win32":
            try:
                if self.child.poll() is None:
                    self.child.send_signal(signal.CTRL_BREAK_EVENT)
                    self.child.wait(timeout=1)
            except (OSError, subprocess.TimeoutExpired):
                pass
            finally:
                self.job.close()
        else:
            # On macOS (XNU), killpg() returns EPERM when the process group only
            # contains zombies/exiting processes (it still succeeds if any live
            # descendant remains).
            def signal_group(sig: int) -> bool:
                try:
                    os.killpg(self.child.pid, sig)
                    return True
                except ProcessLookupError:
                    return False
                except PermissionError:
                    if sys.platform == "darwin":
                        return False
                    raise

            if signal_group(signal.SIGINT):
                deadline = time.monotonic() + 1
                while time.monotonic() < deadline:
                    self.child.poll()
                    if not signal_group(0):
                        break
                    time.sleep(0.05)
                else:
                    signal_group(signal.SIGKILL)
        self.child.wait()


def watch(
    project: Path, target: str | None, interval: float, debounce: float, stopping: Callable[[], bool],
    locked: bool = False,
) -> None:
    def wait_for_poll() -> None:
        deadline = time.monotonic() + interval
        while not stopping() and (remaining := deadline - time.monotonic()) > 0:
            time.sleep(min(remaining, 0.1))

    attempted = observed = None
    output_files = redirected_outputs()
    changed_at = 0.0
    scan_error = None
    run = None
    try:
        while not stopping():
            if run is not None and (status := run.child.poll()) is not None:
                run.stop()
                run = None
                report(f"run exited ({status}); waiting for changes")
            try:
                current = snapshot(project, output_files)
            except OSError as exc:
                if not isinstance(exc, FileNotFoundError) and str(exc) != scan_error:
                    report(f"cannot scan project: {exc}")
                    scan_error = str(exc)
                changed_at = time.monotonic()
                wait_for_poll()
                continue
            scan_error = None
            now = time.monotonic()
            if current != observed:
                observed = current
                changed_at = now
            if stopping():
                break
            if current != attempted and (attempted is None or now - changed_at >= debounce):
                if run is not None:
                    report("project changed; stopping current run")
                    run.stop()
                    run = None
                    continue  # Check for edits made during process shutdown before starting.
                attempted = current
                report(f"starting run for {project}")
                try:
                    run = Run(project, target, locked)
                except OSError as exc:
                    report(f"could not start run: {exc}; waiting for changes")
            wait_for_poll()
    finally:
        if run is not None:
            run.stop()


def seconds(value: str) -> float:
    number = float(value)
    if not math.isfinite(number) or number <= 0:
        raise argparse.ArgumentTypeError("expected a finite number greater than zero")
    return number


def add_arguments(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("project", type=Path)
    parser.add_argument("--target", choices=["web"], help="serve a Web build")
    parser.add_argument("--poll-interval", type=seconds, default=0.25, metavar="SECONDS")
    parser.add_argument("--debounce", type=seconds, default=0.4, metavar="SECONDS")
    parser.add_argument("--locked", action="store_true", help="require nativebit.lock on every run")


def develop(args: argparse.Namespace) -> None:
    project = args.project.resolve()
    if not project.is_dir():
        raise ValueError(f"project directory does not exist: {project}")

    if args.locked:
        import nativebit
        nativebit.preflight(project, "dev", args.target or nativebit.desktop_target(), locked=True)

    stop_requested = False

    def request_stop(*_args: object) -> None:
        nonlocal stop_requested
        stop_requested = True

    def stopping() -> bool:
        return stop_requested

    signal.signal(signal.SIGINT, request_stop)
    signal.signal(signal.SIGTERM, request_stop)
    if sys.platform == "win32":
        signal.signal(signal.SIGBREAK, request_stop)
    watch(project, args.target, args.poll_interval, args.debounce, stopping, args.locked)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    add_arguments(parser)
    try:
        develop(parser.parse_args())
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    if sys.platform == "win32" and sys.argv[1:2] == ["--windows-child"]:
        gated_run()
    else:
        main()

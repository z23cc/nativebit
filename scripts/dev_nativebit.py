#!/usr/bin/env python3
"""Restart an external NativeBit app when its project files settle."""

from __future__ import annotations

import argparse
import ctypes
import http.server
import json
import math
import os
import runpy
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import mimetypes
from urllib.parse import unquote
import threading
import time
from collections.abc import Callable
from pathlib import Path
from typing import NamedTuple

from local_server import LocalServer, history_path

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


class PreviewState(NamedTuple):
    revision: int
    files: dict[str, bytes]
    error: str
    changed: threading.Event


class WebPreview(LocalServer):
    def __init__(self, output: Path) -> None:
        self.output = output
        self.diagnostics = output.with_name("diagnostics.txt")
        self.client = Path(__file__).with_name("dev_preview.mjs").read_bytes()
        self.current = PreviewState(0, {}, "", threading.Event())
        super().__init__(PreviewHandler)

    def install(self, *, files: dict[str, bytes] | None = None, error: str = "") -> None:
        previous = self.current
        revision = previous.revision
        if files is not None:
            revision += 1
        elif not previous.files:
            files = {"/index.html": (
                b'<!doctype html><html lang="en"><meta charset="utf-8">'
                b'<meta name="viewport" content="width=device-width,initial-scale=1">'
                b'<title>NativeBit build failed</title><body style="background:#11151c">'
                b'<noscript style="color:white">Build failed. See the terminal for details.</noscript></html>'
            )}
        if files is not None:
            html = files["/index.html"]
            closing = html.lower().rfind(b"</html>")
            if closing < 0:
                closing = len(html)
            script = (b"<script>window.__nbDevState=true;</script>"
                      + f'<script src="/__nativebit_preview.mjs" data-revision="{revision}"></script>'.encode())
            files["/"] = files["/index.html"] = html[:closing] + script + html[closing:]
            files["/__nativebit_preview.mjs"] = self.client
        self.current = PreviewState(revision, files or previous.files, error, threading.Event())
        previous.changed.set()
        if not error or not previous.files:
            print(f"http://127.0.0.1:{self.server_port}/", flush=True)

    def build_failed(self, project: Path, locked: bool) -> None:
        if locked and not (project / "nativebit.lock").is_file():
            self.install(error="Missing nativebit.lock. Restore the verified lock file.")
            return
        try:
            summary = self.diagnostics.read_text(encoding="utf-8")
        except (OSError, UnicodeError):
            summary = ""
        self.install(error=summary or "Check the terminal for build details.")

    def publish(self) -> None:
        # Read the complete staged site before switching away from the last good build.
        files = {"/" + path.relative_to(self.output).as_posix(): path.read_bytes()
                 for path in self.output.rglob("*") if path.is_file()}
        if not all(files.get(name) for name in ("/index.html", "/app.mjs", "/web.wasm")):
            raise ValueError("incomplete Web build")
        self.install(files=files)


class PreviewHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        pass

    def do_HEAD(self) -> None:
        self.serve_asset(head=True)

    def do_GET(self) -> None:
        try:
            if self.path == "/__nativebit_updates":
                self.updates()
            else:
                self.serve_asset(head=False)
        except ConnectionError:
            pass  # Reloading a tab closes its old requests.

    def serve_asset(self, *, head: bool) -> None:
        assert isinstance(self.server, WebPreview)
        path = unquote(self.path.partition("?")[0])
        files = self.server.current.files
        if "/js/history.mjs" in files:
            path = history_path(path, self.headers, files["/index.html"], files.__contains__)
        data = files.get(path)
        if data is None:
            self.send_error(404)
            return
        mime = {".wasm": "application/wasm", ".mjs": "text/javascript"}
        self.send_response(200)
        self.send_header("Content-Type", mime.get(Path(path).suffix) or mimetypes.guess_type(path)[0] or ("text/html; charset=utf-8" if path == "/" else "application/octet-stream"))
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Content-Security-Policy", "frame-ancestors 'none'")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if not head:
            self.wfile.write(data)

    def updates(self) -> None:
        assert isinstance(self.server, WebPreview)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        while True:
            state = self.server.current
            payload = json.dumps({"revision": state.revision, "error": state.error})
            self.wfile.write(f"data: {payload}\n\n".encode())
            while not state.changed.wait(15):
                self.wfile.write(b": keep-alive\n\n")


class Run:
    def __init__(self, project: Path, web: WebPreview | None, locked: bool = False) -> None:
        script = Path(__file__).resolve()
        command = [str(script.with_name("nativebit.py"))]
        env = None
        if web is None:
            command += ["run", str(project)]
        else:
            web.diagnostics.unlink(missing_ok=True)
            env = dict(os.environ, NATIVEBIT_DEV_DIAGNOSTICS=str(web.diagnostics))
            if web.output.exists():
                shutil.rmtree(web.output)
            command += ["package", str(project), "--target", "web", "--out-dir", str(web.output)]
        if locked:
            command.append("--locked")
        python = [sys.executable, "-B"]
        if sys.platform != "win32":
            self.child = subprocess.Popen(
                python + command, cwd=project, env=env, stdin=subprocess.DEVNULL, start_new_session=True,
            )
            return

        self.job = WindowsJob()
        try:
            self.child = subprocess.Popen(
                python + [str(script), "--windows-child"] + command,
                cwd=project, env=env,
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
        elif signal_group(self.child.pid, signal.SIGINT):
            deadline = time.monotonic() + 1
            while time.monotonic() < deadline:
                self.child.poll()
                if not signal_group(self.child.pid, 0):
                    break
                time.sleep(0.05)
            else:
                signal_group(self.child.pid, signal.SIGKILL)
        self.child.wait()


if sys.platform != "win32":
    def signal_group(pgid: int, sig: int) -> bool:
        """Send `sig` to a process group; False once it has no live member.

        XNU answers EPERM for a group that holds only zombies, which is how the runner's group looks
        while its leader waits to be reaped; a sandbox that denies signals also answers EPERM while
        members are alive. Listing the group tells the two apart, as proc_harness does.
        """
        try:
            os.killpg(pgid, sig)
            return True
        except ProcessLookupError:
            return False
        except PermissionError:
            if live_group_members(pgid):
                raise
            return False


def live_group_members(pgid: int) -> list[int]:
    """PIDs in process group `pgid` that are not zombies."""
    if sys.platform.startswith("linux"):
        live = []
        for entry in os.listdir("/proc"):
            try:
                stat_line = Path("/proc", entry, "stat").read_bytes() if entry.isdigit() else b""
            except (FileNotFoundError, ProcessLookupError):
                continue  # Gone; any other error could hide a live member and is raised.
            fields = stat_line[stat_line.rfind(b")") + 2:].split()
            if fields and int(fields[2]) == pgid and fields[0] not in (b"Z", b"X"):
                live.append(int(entry))
        return live
    listing = subprocess.run(
        ["ps", "-A", "-o", "pid=,pgid=,stat="],
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=5, check=True,
    ).stdout
    return [
        int(parts[0]) for parts in map(str.split, listing.splitlines())
        if len(parts) >= 3 and int(parts[1]) == pgid and not parts[2].startswith("Z")
    ]


def watch(
    project: Path, web: WebPreview | None, interval: float, debounce: float, stopping: Callable[[], bool],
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
            # A successful build must still correspond to the files on disk.
            status = run.child.poll() if run is not None else None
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
            if run is not None and status is not None:
                run.stop()
                run = None
                if web is not None and status == 0 and current == attempted:
                    try:
                        web.publish()
                    except (OSError, ValueError) as exc:
                        web.install(error="Incomplete Web build. Check the terminal for details.")
                        report(f"cannot publish Web build: {exc}; waiting for changes")
                elif status or web is None:
                    if web is not None and current == attempted:
                        web.build_failed(project, locked)
                    report(f"run exited ({status}); waiting for changes")
            if current != attempted and (attempted is None or now - changed_at >= debounce):
                if run is not None:
                    report("project changed; stopping current run")
                    run.stop()
                    run = None
                    continue  # Check for edits made during process shutdown before starting.
                attempted = current
                report(f"starting run for {project}")
                try:
                    run = Run(project, web, locked)
                except OSError as exc:
                    if web is not None:
                        web.install(error="Could not start the build. Check the terminal for details.")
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
    parser.add_argument("--target", choices=["web"], help="serve one loopback URL and reload the page on successful builds")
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
    if args.target != "web":
        # Development state lives here across rebuilds; `moon clean` resets it.
        state = project / "_build" / "dev-state"
        state.mkdir(parents=True, exist_ok=True)
        os.environ["NB_DEV_STATE"] = str(state)
        watch(project, None, args.poll_interval, args.debounce, stopping, args.locked)
        return
    with tempfile.TemporaryDirectory(prefix="nativebit-dev-") as tmp, WebPreview(Path(tmp) / "site") as web:
        thread = threading.Thread(target=web.serve_forever, args=(0.1,), daemon=True)
        thread.start()
        try:
            watch(project, web, args.poll_interval, args.debounce, stopping, args.locked)
        finally:
            web.shutdown()
            thread.join()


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

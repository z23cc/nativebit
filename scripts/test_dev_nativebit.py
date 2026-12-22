"""Subprocess tests for the dev CLI with a stand-in for nativebit.py."""

import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import nullcontext
from pathlib import Path
from unittest.mock import patch
from urllib.request import urlopen

CLI = Path(__file__).resolve().with_name("dev_nativebit.py")
POLL = 0.025
DEBOUNCE = 0.45
QUIET = DEBOUNCE + 0.25
TIMEOUT = 10

FAKE_RUNNER = """\
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

root = Path(__file__).resolve().parent

def stay_alive():
    while root.is_dir() and not (root / "stop").exists():
        time.sleep(0.025)

def lock_process():
    import fcntl

    path = root / f"{os.getpid()}.lock"
    handle = path.open("w")
    fcntl.flock(handle, fcntl.LOCK_EX)
    path.with_suffix(".ready").touch()
    return handle

if sys.argv[1] == "hold":
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    with lock_process():
        stay_alive()
    sys.exit(0)

source = (Path(sys.argv[2]) / "app/main.mbt").read_text(encoding="utf-8")
lock_paths = []
if source == "// tree":
    runner_lock = lock_process()
    descendant = subprocess.Popen([sys.executable, "-B", __file__, "hold"])
    descendant_lock = root / f"{descendant.pid}.lock"
    while not descendant_lock.with_suffix(".ready").exists():
        if descendant.poll() is not None:
            sys.exit("fixture descendant exited before acquiring its lock")
        time.sleep(0.025)
    lock_paths = [runner_lock.name, str(descendant_lock)]

entry = root / f"{time.monotonic_ns()}.json"
draft = entry.with_suffix(".tmp")
draft.write_text(json.dumps({
    "args": sys.argv[1:],
    "no_bytecode": sys.dont_write_bytecode,
    "source": source,
    "locks": lock_paths,
}), encoding="utf-8")
draft.replace(entry)

if sys.argv[1] == "package":
    site = Path(sys.argv[sys.argv.index("--out-dir") + 1])
    site.mkdir()
    (site / "index.html").write_text("<html>preview</html>", encoding="utf-8")
    (site / "web.wasm").write_bytes(source.encode())
    if source == "// building":
        stay_alive()
    if source != "// incomplete":
        (site / "app.mjs").write_text("export {};", encoding="ascii")
    if source != "// fail":
        sys.exit(0)

if source == "// fail":
    print("fake build output")
    print("fake build error", file=sys.stderr)
    sys.exit(23)
if source == "// exit":
    sys.exit(0)
stay_alive()
"""


class DevNativebitTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.sdk = self.root / "SDK scripts"
        self.cwd = self.root / "external working directory"
        self.project = self.root / "Counter project"
        for directory in (self.sdk, self.cwd, self.project / "app"):
            directory.mkdir(parents=True)
        shutil.copyfile(CLI, self.sdk / CLI.name)
        (self.sdk / "nativebit.py").write_text(FAKE_RUNNER, encoding="utf-8")
        (self.project / "moon.mod").write_text('name = "outside/counter"\n', encoding="utf-8")
        (self.project / "moon.work").write_text("members = []\n", encoding="utf-8")
        (self.project / "nativebit.json").write_text('{"format": 1}\n', encoding="utf-8")
        self.source = self.project / "app/main.mbt"
        self.edit("// initial")
        self.log = self.root / "dev.log"

    def edit(self, text):
        self.source.write_text(text, encoding="utf-8")

    def start_dev(self, *args, stderr_log=None):
        env = os.environ.copy()
        env.pop("PYTHONDONTWRITEBYTECODE", None)
        stderr = stderr_log.open("wb") if stderr_log is not None else nullcontext(subprocess.STDOUT)
        with stderr as errors, self.log.open("wb") as output:
            self.dev = subprocess.Popen(
                [
                    sys.executable,
                    str(self.sdk / CLI.name),
                    f"../{self.project.name}",
                    "--poll-interval",
                    str(POLL),
                    "--debounce",
                    str(DEBOUNCE),
                    *args,
                ],
                cwd=self.cwd,
                env=env,
                stdout=output,
                stderr=errors,
                start_new_session=os.name == "posix",
            )
        self.addCleanup(self.stop_dev)

    def stop_dev(self):
        try:
            if self.dev.poll() is None:
                if os.name == "nt":
                    self.dev.terminate()
                else:
                    self.dev.send_signal(signal.SIGINT)
                self.dev.wait(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            self.dev.kill()
            self.dev.wait(timeout=TIMEOUT)
            raise
        finally:
            (self.sdk / "stop").touch()

    def runs(self):
        return [
            json.loads(entry.read_text(encoding="utf-8"))
            for entry in sorted(self.sdk.glob("*.json"), key=lambda entry: int(entry.stem))
        ]

    def log_text(self):
        return self.log.read_text(encoding="utf-8", errors="replace")

    def while_running(self, seconds):
        deadline = time.monotonic() + seconds
        while True:
            if (status := self.dev.poll()) is not None:
                self.fail(f"Dev exited with status {status}.\n{self.log_text()}")
            yield
            if time.monotonic() >= deadline:
                break
            time.sleep(POLL)

    def wait_for_run(self, number, source, *args):
        for _ in self.while_running(TIMEOUT):
            if len(runs := self.runs()) >= number:
                self.assertEqual(len(runs), number, runs)
                run = runs[-1]
                if "--target" in args:
                    self.assertEqual(run["args"][:-1], ["package", str(self.project), *args, "--out-dir"])
                else:
                    self.assertEqual(run["args"], ["run", str(self.project), *args])
                self.assertTrue(run["no_bytecode"])
                self.assertEqual(run["source"], source)
                return run
        self.fail(f"Run {number} did not start.\n{self.log_text()}")

    def assert_quiet(self, number, seconds=QUIET):
        for _ in self.while_running(seconds):
            runs = self.runs()
            self.assertEqual(len(runs), number, runs)

    def project_files(self):
        return {
            path.relative_to(self.project): path.read_bytes()
            for path in self.project.rglob("*")
            if path.is_file()
        }

    def test_web_startup_does_not_wait_for_name_resolution(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            from dev_nativebit import WebPreview

        with patch("socket.getfqdn", side_effect=AssertionError("reverse DNS")), \
                WebPreview(self.root / "site") as web:
            self.assertEqual(web.server_name, "127.0.0.1")
            self.assertGreater(web.server_port, 0)

    def test_web_ignores_build_and_vcs_changes_and_debounces_source_edits(self):
        ignored = ("_build/output.txt", ".git/index", ".hg/dirstate", ".svn/wc.db")
        for relative in ignored:
            path = self.project / relative
            path.parent.mkdir()
            path.write_bytes(b"initial")
        original = self.project_files()
        target = ("--target", "web")
        self.start_dev(*target)
        self.wait_for_run(1, "// initial", *target)
        self.assert_quiet(1)
        self.assertEqual(self.project_files(), original)

        for relative in ignored:
            path = self.project / relative
            path.write_bytes(b"changed contents")
            original[Path(relative)] = b"changed contents"
        self.assert_quiet(1)

        # The burst lasts longer than one debounce interval, with shorter gaps.
        for index in range(4):
            self.edit(f"// intermediate {index}")
            self.assert_quiet(1, 0.15)
        self.edit("// final")
        self.assert_quiet(1, 0.30)
        self.wait_for_run(2, "// final", *target)
        self.assert_quiet(2)
        self.stop_dev()
        original[self.source.relative_to(self.project)] = b"// final"
        self.assertEqual(self.project_files(), original)

    def test_web_keeps_last_good_site_and_notifies_only_on_publication(self):
        target = ("--target", "web")
        self.start_dev(*target)
        first = self.wait_for_run(1, "// initial", *target)
        for _ in self.while_running(TIMEOUT):
            if match := re.search(r"http://127\.0\.0\.1:\d+/", self.log_text()):
                url = match.group()
                break
        else:
            self.fail(self.log_text())

        def asset(path):
            with urlopen(url + path, timeout=TIMEOUT) as reply:
                self.assertEqual(reply.headers["Cache-Control"], "no-store")
                return reply.read()

        with urlopen(url + "__nativebit_updates", timeout=TIMEOUT) as events:
            self.assertEqual(events.readline(), b"data: 1\n")
            self.assertEqual(events.readline(), b"\n")
            html = asset("")
            self.assertIn(b"EventSource", html)
            self.assertIn(b"location.reload()", html)
            for number, source in enumerate(("// fail", "// incomplete", "// building"), 2):
                self.edit(source)
                self.wait_for_run(number, source, *target)
                self.assert_quiet(number)
                self.assertEqual(asset("index.html"), html)
                self.assertEqual(asset("web.wasm"), b"// initial")
            self.edit("// recovered")
            self.wait_for_run(5, "// recovered", *target)
            self.assertEqual(events.readline(), b"data: 2\n")
            self.assertEqual(asset("web.wasm"), b"// recovered")
            self.assertNotEqual(asset(""), html)
        self.stop_dev()
        with self.assertRaises(OSError):
            urlopen(url, timeout=TIMEOUT)
        if os.name == "posix":
            self.assertFalse(Path(first["args"][-1]).exists())

    def test_waits_for_an_edit_after_failed_and_successful_runs(self):
        self.edit("// fail")
        self.start_dev()
        self.wait_for_run(1, "// fail")
        self.assert_quiet(1)
        self.edit("// exit")
        self.wait_for_run(2, "// exit")
        self.assert_quiet(2)
        self.edit("// recovered")
        self.wait_for_run(3, "// recovered")
        self.assert_quiet(3)

    def test_combined_output_inside_project_does_not_retry_failed_run(self):
        self.log = self.project / "dev.log"
        self.edit("// fail")
        self.start_dev("--target", "web")
        self.wait_for_run(1, "// fail", "--target", "web")
        self.assert_quiet(1)

        self.edit("// recovered")
        self.wait_for_run(2, "// recovered", "--target", "web")
        self.assert_quiet(2)

    def test_separate_outputs_and_a_hard_link_are_excluded(self):
        self.log = self.project / "stdout.log"
        errors = self.project / "stderr.log"
        self.log.touch()
        os.link(self.log, self.project / "output-alias.log")
        self.edit("// fail")
        self.start_dev(stderr_log=errors)
        self.wait_for_run(1, "// fail")
        self.assert_quiet(1)

        (self.project / "ordinary.log").write_text("project input", encoding="utf-8")
        self.wait_for_run(2, "// fail")
        self.assert_quiet(2)

    def test_interrupt_stops_runner_and_descendant(self):
        if os.name != "posix":
            self.skipTest("requires POSIX signals and file locks")
        import fcntl

        self.edit("// tree")
        self.start_dev()
        run = self.wait_for_run(1, "// tree")
        self.assertEqual(len(run["locks"]), 2)
        with open(run["locks"][0], "rb") as runner, open(run["locks"][1], "rb") as descendant:
            for lock in (runner, descendant):
                with self.assertRaises(BlockingIOError):
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)

            self.dev.send_signal(signal.SIGINT)
            self.assertEqual(self.dev.wait(timeout=TIMEOUT), 0, self.log_text())

            # A file lock is released on exit even if a process stays a zombie.
            for lock in (runner, descendant):
                deadline = time.monotonic() + 2
                while True:
                    try:
                        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        break
                    except BlockingIOError:
                        if time.monotonic() >= deadline:
                            self.fail(f"Process holding {lock.name} survived Ctrl+C.\n{self.log_text()}")
                        time.sleep(POLL)


if __name__ == "__main__":
    unittest.main()

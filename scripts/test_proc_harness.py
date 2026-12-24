"""Run from the repo root with python3 -m unittest scripts/test_proc_harness.py."""

import errno
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest

from scripts import proc_harness as ph


HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
TREE_SOURCE = """
import json, os, subprocess, sys, time
from pathlib import Path

leaf = '''
import json, os, sys, time
from pathlib import Path
Path(sys.argv[1]).write_text(json.dumps([os.getppid(), os.getpid()]))
time.sleep(3600)
'''
subprocess.Popen([sys.executable, "-c", leaf, sys.argv[1]])
time.sleep(3600)
"""
WORKER_SOURCE = """
import os, subprocess, sys, time
from pathlib import Path
from proc_harness import ProcessHarness

ready = Path(os.environ["TEST_TREE_READY"])
with ProcessHarness("test tree") as harness:
    child = harness.spawn("fixture parent", [
        sys.executable, "-c", os.environ["TEST_TREE_SOURCE"], str(ready),
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    while not ready.with_suffix(".go").exists():
        time.sleep(0.01)
    if os.environ["TEST_TREE_MODE"] == "exception":
        raise RuntimeError("fixture exception")
    child.wait_for_exit("fixture operation", 0.025)
"""


def matching_pids(marker):
    result = subprocess.run(
        ["pgrep", "-f", marker], capture_output=True, text=True, timeout=5
    )
    if result.returncode not in (0, 1):
        raise AssertionError(result.stderr)
    return {int(pid) for pid in result.stdout.split()}


def clean_environment():
    env = os.environ.copy()
    for key in ("CLAUDECODE", "AI_AGENT", "NB_HARNESS_FAULT"):
        env.pop(key, None)
    return env


@unittest.skipUnless(os.name == "posix" and shutil.which("pgrep"), "requires POSIX and pgrep")
class ProcessTreeTests(unittest.TestCase):
    def exercise_tree(self, mode, status, error=""):
        with tempfile.TemporaryDirectory(prefix="nb-harness-test-") as directory:
            marker = Path(directory).name
            ready = Path(directory) / f"{marker}.pids"
            env = {
                **clean_environment(),
                "TEST_TREE_MODE": mode,
                "TEST_TREE_READY": str(ready),
                "TEST_TREE_SOURCE": TREE_SOURCE,
            }
            with subprocess.Popen(
                [sys.executable, "-c", WORKER_SOURCE],
                cwd=HERE,
                env=env,
                stderr=subprocess.PIPE,
                text=True,
            ) as worker:
                try:
                    deadline = time.monotonic() + 5
                    while time.monotonic() < deadline:
                        if ready.is_file():
                            content = ready.read_text()
                            if content.endswith("]"):
                                break
                        if worker.poll() is not None:
                            _, stderr = worker.communicate(timeout=2)
                            self.fail(f"worker exited before starting the tree: {stderr}")
                        time.sleep(0.025)
                    else:
                        self.fail("tree never reported its PIDs")

                    parent, leaf = json.loads(content)
                    self.assertNotEqual(parent, leaf)
                    self.assertLessEqual({parent, leaf}, matching_pids(marker))
                    if mode == "SIGTERM":
                        worker.send_signal(signal.SIGTERM)
                    else:
                        ready.with_suffix(".go").touch()

                    _, stderr = worker.communicate(timeout=10)
                    self.assertEqual(worker.returncode, status, stderr)
                    if error:
                        self.assertIn(error, stderr)
                    deadline = time.monotonic() + 3
                    remaining = matching_pids(marker)
                    while remaining and time.monotonic() < deadline:
                        time.sleep(0.025)
                        remaining = matching_pids(marker)
                    self.assertFalse(remaining, f"live fixture processes: {remaining}")
                finally:
                    if worker.poll() is None:
                        worker.kill()
                        worker.communicate(timeout=5)
                    for pid in matching_pids(marker):
                        try:
                            os.kill(pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass

    def test_exception_reaps_tree(self):
        self.exercise_tree("exception", 1, "RuntimeError: fixture exception")

    def test_timeout_reaps_tree_and_names_operation(self):
        self.exercise_tree("timeout", 1, "HarnessTimeoutError: fixture operation timed out")

    def test_sigterm_reaps_tree(self):
        self.exercise_tree("SIGTERM", 143)


def alive(pid):
    """True while `pid` exists and is not a zombie."""
    state = subprocess.run(
        ["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True, timeout=5
    ).stdout.strip()
    return bool(state) and not state.startswith("Z")


def wait_gone(pid, timeout=3.0):
    deadline = time.monotonic() + timeout
    while alive(pid):
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.02)
    return True


def force_kill(pid):
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def run_worker(source, *, wrapper=(), timeout=15):
    """Run `source` in a fresh interpreter that imports the proc_harness next to this file."""
    prelude = f"import sys; sys.path.insert(0, {str(HERE)!r})\n"
    return subprocess.Popen(
        [*wrapper, sys.executable, "-c", prelude + source],
        cwd=HERE, env=clean_environment(), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )


# A member that ignores SIGTERM and holds no pipe, next to a leader that SIGTERM stops: once the
# leader is gone the output pipes close while the group is still alive. The leader prints the
# member's PID once the member has started ignoring SIGTERM.
STUBBORN_MEMBER = (
    f"f=$(mktemp); {sys.executable} -c 'import os, signal, sys, time; "
    "signal.signal(signal.SIGTERM, signal.SIG_IGN); open(sys.argv[1], \"w\").write(str(os.getpid())); "
    "time.sleep(30)' \"$f\" </dev/null >/dev/null 2>&1 & "
    "while [ ! -s \"$f\" ]; do sleep 0.01; done; cat \"$f\"; echo; rm -f \"$f\"; sleep 30"
)
SANDBOX_DENY_SIGNALS = ("sandbox-exec", "-p", "(version 1)(allow default)(deny signal (target others))")


@unittest.skipUnless(os.name == "posix", "requires POSIX")
class RegressionTests(unittest.TestCase):
    """One test per review finding (first review of 24192cf, second review of 4098b74)."""

    def spawn_pid_fixture(self, harness, script, **kwargs):
        child = harness.spawn("fixture", ["/bin/sh", "-c", script], **kwargs)
        pid = int(child.read_line("fixture pid", 5))
        self.addCleanup(force_kill, pid)
        return child, pid

    def test_a2_group_stays_owned_after_its_leader_exits(self):
        with ph.ProcessHarness("a2") as harness:
            child, orphan = self.spawn_pid_fixture(
                harness, "sleep 30 </dev/null >/dev/null 2>&1 & echo $!; exit 1"
            )
            self.assertEqual(child.wait_for_exit("wrapper exit", 5), 1)
            self.assertIn(child, harness.children)
            self.assertTrue(alive(orphan))
        self.assertTrue(wait_gone(orphan), f"orphan {orphan} survived the harness")

    def test_a3_member_ignoring_sigterm_is_killed_after_a_real_grace(self):
        with ph.ProcessHarness("a3-grace") as harness:
            child, stubborn = self.spawn_pid_fixture(harness, STUBBORN_MEMBER)
            started = time.monotonic()
            child.terminate(0.3)
            elapsed = time.monotonic() - started
        self.assertGreaterEqual(elapsed, 0.3)
        self.assertLess(elapsed, 3.0)
        self.assertFalse(alive(stubborn))

    def test_a3_pipe_held_outside_the_group_is_bounded_and_reported(self):
        harness = ph.ProcessHarness("a3-pipes")
        leaf_source = (
            "import subprocess; "
            "print(subprocess.Popen(['sleep', '30'], start_new_session=True).pid, flush=True)"
        )
        child = harness.spawn("wrapper", [sys.executable, "-c", leaf_source])
        leaf = int(child.read_line("leaf pid", 5))
        self.addCleanup(force_kill, leaf)
        started = time.monotonic()
        with self.assertRaises(ph.HarnessCleanupError) as caught:
            harness.reap_all()
        self.assertLess(time.monotonic() - started, 6.0)
        self.assertIn("output pipes stayed open", str(caught.exception))

    def exercise_signal(self, sig):
        worker = run_worker(
            "import subprocess, time, proc_harness\n"
            "with proc_harness.ProcessHarness('signals') as h:\n"
            "    c = h.spawn('fixture', ['sleep', '30'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n"
            "    print(c.pid, flush=True)\n"
            "    time.sleep(30)\n"
        )
        try:
            fixture = int(worker.stdout.readline())
            self.addCleanup(force_kill, fixture)
            worker.send_signal(sig)
            _, stderr = worker.communicate(timeout=10)
        finally:
            if worker.poll() is None:
                worker.kill()
                worker.communicate()
        self.assertEqual(worker.returncode, 128 + sig, stderr)
        self.assertTrue(wait_gone(fixture), f"fixture {fixture} survived {signal.Signals(sig).name}")

    def test_a4_sighup_kills_owned_groups(self):
        self.exercise_signal(signal.SIGHUP)

    def test_a4_sigint_kills_owned_groups(self):
        self.exercise_signal(signal.SIGINT)

    def test_a4_signal_between_popen_and_registration_is_deferred(self):
        worker = run_worker(
            "import os, signal, subprocess, time, proc_harness\n"
            "real = subprocess.Popen\n"
            "class Interrupted(real):\n"
            "    def __init__(self, *args, **kwargs):\n"
            "        super().__init__(*args, **kwargs)\n"
            "        print(self.pid, flush=True)\n"
            "        os.kill(os.getpid(), signal.SIGTERM)\n"
            "        time.sleep(0.2)\n"
            "subprocess.Popen = Interrupted\n"
            "with proc_harness.ProcessHarness('spawn race') as h:\n"
            "    h.spawn('fixture', ['sleep', '30'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n"
            "    time.sleep(30)\n"
        )
        try:
            fixture = int(worker.stdout.readline())
            self.addCleanup(force_kill, fixture)
            _, stderr = worker.communicate(timeout=10)
        finally:
            if worker.poll() is None:
                worker.kill()
                worker.communicate()
        self.assertEqual(worker.returncode, 143, stderr)
        self.assertTrue(wait_gone(fixture), f"fixture {fixture} survived SIGTERM during spawn")

    def test_a5_value_arriving_after_the_deadline_is_a_timeout(self):
        with self.assertRaises(TimeoutError) as caught:
            ph.wait_until("late probe", 0.015, lambda *_: time.sleep(0.125) or "ok")
        self.assertIn("late probe timed out after 0.015 s", str(caught.exception))

    @unittest.skipUnless(sys.platform == "darwin" and shutil.which("sandbox-exec"), "requires macOS sandbox-exec")
    def test_a6_eperm_from_a_live_group_is_an_error(self):
        worker = run_worker(
            "import signal, subprocess, proc_harness\n"
            "child = subprocess.Popen(['sleep', '30'], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n"
            "print(child.pid, flush=True)\n"
            "try:\n"
            "    print('RESULT', proc_harness.signal_process_group(child.pid, signal.SIGTERM))\n"
            "except proc_harness.HarnessSignalError as error:\n"
            "    print('ERROR', error)\n",
            wrapper=SANDBOX_DENY_SIGNALS,
        )
        fixture = int(worker.stdout.readline())
        self.addCleanup(force_kill, fixture)
        stdout, stderr = worker.communicate(timeout=10)
        self.assertIn("ERROR cannot signal process group", stdout, stderr)
        self.assertIn("EPERM", stdout)
        self.assertTrue(alive(fixture))

    @unittest.skipUnless(sys.platform == "darwin" and shutil.which("sandbox-exec"), "requires macOS sandbox-exec")
    def test_a6_dev_run_stop_fails_fast_when_signals_are_denied(self):
        worker = run_worker(
            "import subprocess, dev_nativebit\n"
            "run = dev_nativebit.Run.__new__(dev_nativebit.Run)\n"
            "run.child = subprocess.Popen(['sleep', '30'], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n"
            "print(run.child.pid, flush=True)\n"
            "try:\n"
            "    run.stop()\n"
            "    print('RESULT stopped')\n"
            "except PermissionError as error:\n"
            "    print('ERROR', error)\n",
            wrapper=SANDBOX_DENY_SIGNALS,
        )
        fixture = int(worker.stdout.readline())
        self.addCleanup(force_kill, fixture)
        try:
            stdout, stderr = worker.communicate(timeout=10)
        finally:
            if worker.poll() is None:
                worker.kill()
                worker.communicate()
        self.assertIn("ERROR", stdout, stderr)

    def test_a8_import_fails_on_windows(self):
        result = subprocess.run(
            [sys.executable, "-c", f"import os, sys; os.name = 'nt'; sys.path.insert(0, {str(HERE)!r}); import proc_harness"],
            capture_output=True, text=True, timeout=10,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("POSIX hosts only", result.stderr)

    def test_unread_stderr_never_blocks_the_child(self):
        with ph.ProcessHarness("drain") as harness:
            child = harness.spawn(
                "noisy", [sys.executable, "-c", "import os; os.write(2, b'e' * (1 << 20)); print('ready', flush=True)"]
            )
            self.assertEqual(child.read_line("ready line", 5), "ready")

    def test_eof_remainder_is_not_a_line_and_decoding_is_strict(self):
        with ph.ProcessHarness("lines") as harness:
            child = harness.spawn("writer", [sys.executable, "-c", "import os; os.write(1, b'\\xff\\npartial')"])
            with self.assertRaises(UnicodeDecodeError):
                child.read_line("bad line", 5)
            self.assertIsNone(child.read_line_bytes("truncated line", 5))
            self.assertEqual(child.stdout_remainder(), b"partial")

    def test_noisy_output_cannot_extend_a_shared_deadline(self):
        with ph.ProcessHarness("noise") as harness:
            child = harness.spawn(
                "noisy", [sys.executable, "-c", "import time\nwhile True:\n    print('noise', flush=True); time.sleep(0.001)"]
            )
            deadline = ph.Deadline("marker", 0.2)
            started = time.monotonic()
            with self.assertRaises(TimeoutError):
                while True:
                    child.read_line("marker", deadline)
            self.assertLess(time.monotonic() - started, 0.4)

    # -- second review --------------------------------------------------------------------------

    def test_r2_signal_exits_even_when_the_script_has_its_own_handler(self):
        worker = run_worker(
            "import signal, subprocess, time, proc_harness\n"
            "signal.signal(signal.SIGTERM, lambda signum, frame: None)\n"
            "with proc_harness.ProcessHarness('handler') as h:\n"
            "    c = h.spawn('fixture', ['sleep', '30'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n"
            "    print(c.pid, flush=True)\n"
            "    time.sleep(3)\n"
            "    print('continued', flush=True)\n"
        )
        try:
            fixture = int(worker.stdout.readline())
            self.addCleanup(force_kill, fixture)
            worker.send_signal(signal.SIGTERM)
            stdout, stderr = worker.communicate(timeout=10)
        finally:
            if worker.poll() is None:
                worker.kill()
                worker.communicate()
        self.assertEqual(worker.returncode, 128 + signal.SIGTERM, stderr)
        self.assertNotIn("continued", stdout)
        self.assertTrue(wait_gone(fixture))

    def test_r2_harness_and_spawn_off_the_main_thread_are_refused(self):
        import threading

        errors = []

        def attempt(fn):
            try:
                fn()
            except RuntimeError as exc:
                errors.append(str(exc))

        harness = ph.ProcessHarness("main")
        self.addCleanup(harness.reap_all)
        for fn in (lambda: ph.ProcessHarness("worker"), lambda: harness.spawn("worker", ["true"])):
            thread = threading.Thread(target=attempt, args=(fn,))
            thread.start()
            thread.join(5)
        self.assertEqual(len(errors), 2, errors)
        self.assertTrue(all("must run on the main thread" in error for error in errors), errors)
        self.assertFalse(harness.children)

    def test_r2_spawn_after_cleanup_started_is_refused(self):
        harness = ph.ProcessHarness("closed")
        harness.reap_all()
        with self.assertRaisesRegex(RuntimeError, "spawn of late after cleanup started"):
            harness.spawn("late", ["sleep", "30"])
        with self.assertRaisesRegex(RuntimeError, "after cleanup started"):
            harness.on_cleanup("late", lambda: None)
        self.assertFalse(harness.children)

    def test_r2_a_group_that_cannot_be_probed_does_not_stop_the_others(self):
        harness = ph.ProcessHarness("probe")
        blind = harness.spawn("blind", ["sleep", "30"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        other = harness.spawn("other", ["sleep", "30"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(force_kill, blind.pid)
        real = ph.group_alive

        def probe(pgid):
            if pgid == blind.pgid:
                raise ph.HarnessSignalError(f"cannot list process group {pgid}: simulated")
            return real(pgid)

        ph.group_alive = probe
        try:
            with self.assertRaises(ph.HarnessCleanupError) as caught:
                harness.reap_all(grace_s=0.1)
        finally:
            ph.group_alive = real
        self.assertIn("simulated", str(caught.exception))
        self.assertTrue(wait_gone(other.pid), "the probe failure stopped the other group's cleanup")

    @unittest.skipUnless(sys.platform.startswith("linux"), "reads /proc")
    def test_r2_unreadable_proc_entry_is_an_error(self):
        from unittest import mock

        with mock.patch.object(sys, "path", [str(HERE), *sys.path]):
            import dev_nativebit

        own = f"/proc/{os.getpid()}/stat"
        real_open, real_read = open, Path.read_bytes

        def denied_open(path, *args, **kwargs):
            if str(path) == own:
                raise PermissionError(errno.EACCES, "simulated", own)
            return real_open(path, *args, **kwargs)

        def denied_read(path):
            if str(path) == own:
                raise PermissionError(errno.EACCES, "simulated", own)
            return real_read(path)

        with mock.patch("builtins.open", denied_open):
            with self.assertRaisesRegex(ph.HarnessSignalError, "simulated"):
                ph._live_members(os.getpgid(0))
        with mock.patch.object(Path, "read_bytes", denied_read):
            with self.assertRaises(PermissionError):
                dev_nativebit.live_group_members(os.getpgid(0))

    def test_r2_cleanup_drops_stdin_a_full_pipe_cannot_take(self):
        worker = run_worker(
            "import os, subprocess, sys, time, proc_harness\n"
            "h = proc_harness.ProcessHarness('stdin')\n"
            "leaf_source = 'import subprocess; print(subprocess.Popen([\"sleep\", \"30\"], start_new_session=True, "
            "stdout=-3, stderr=-3).pid, flush=True)'\n"
            "c = h.spawn('input', [sys.executable, '-c', leaf_source], stdin=subprocess.PIPE)\n"
            "print(c.read_line('leaf', 5), flush=True)\n"
            "c.wait_for_exit('exit', 5)\n"
            "fd = c.process.stdin.fileno()\n"
            "os.set_blocking(fd, False)\n"
            "try:\n"
            "    while True: os.write(fd, b'a' * 4096)\n"
            "except BlockingIOError: pass\n"
            "os.set_blocking(fd, True)\n"
            "c.process.stdin.write(b'pending')\n"
            "started = time.monotonic()\n"
            "h.reap_all(grace_s=0.1)\n"
            "print(f'cleanup {time.monotonic() - started:.2f}', flush=True)\n"
        )
        try:
            leaf = int(worker.stdout.readline())
            self.addCleanup(force_kill, leaf)
            stdout, stderr = worker.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            worker.kill()
            worker.communicate()
            self.fail("cleanup blocked flushing stdin into a full pipe")
        self.assertEqual(worker.returncode, 0, stderr)
        self.assertLess(float(stdout.split()[-1]), 3.0, stdout)

    def test_r2_primary_error_survives_without_add_note(self):
        class Primary(Exception):
            # Python < 3.11 exceptions have no add_note.
            def __getattribute__(self, name):
                if name == "add_note":
                    raise AttributeError(name)
                return super().__getattribute__(name)

        import contextlib
        import io

        harness = ph.ProcessHarness("note")
        harness.on_cleanup("broken", lambda: 1 / 0)
        printed = io.StringIO()
        with contextlib.redirect_stderr(printed), self.assertRaises(Primary):
            with harness:
                raise Primary("primary failure")
        self.assertIn("cleanup broken: ZeroDivisionError", printed.getvalue())


class ProcessHarnessTests(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "darwin", "requires XNU")
    def test_darwin_zombie_group_eperm_is_safe(self):
        waitid = getattr(os, "waitid", None)
        if waitid is None:
            self.skipTest("requires waitid with WNOWAIT")
        pid = os.fork()
        if pid == 0:
            try:
                os.setsid()
            except OSError:
                os._exit(1)
            os._exit(0)
        try:
            dead = waitid(os.P_PID, pid, os.WEXITED | os.WNOWAIT)
            self.assertEqual(dead.si_status, 0)
            with self.assertRaises(PermissionError) as error:
                os.killpg(pid, signal.SIGTERM)
            self.assertEqual(error.exception.errno, errno.EPERM)
            self.assertFalse(ph.signal_process_group(pid, signal.SIGTERM))
        finally:
            os.waitpid(pid, 0)

    def test_sibling_python_harness_matches(self):
        sibling = ROOT.parent / "taskdesk"
        if not sibling.is_dir():
            self.skipTest("sibling TaskDesk checkout unavailable")
        relative = "scripts/proc_harness.py"
        self.assertEqual((ROOT / relative).read_bytes(), (sibling / relative).read_bytes())


FORMATTED_SOURCE = b"///|\npub fn answer() -> Int32 {\n  42\n}\n"


@unittest.skipUnless(shutil.which("moon") and os.access("/bin/bash", os.X_OK), "requires MoonBit and /bin/bash")
class PreMergeCheckTests(unittest.TestCase):
    """scripts/pre_merge_check.sh on a one-package fixture, under the system /bin/bash (3.2 on macOS)."""

    def fixture(self):
        directory = tempfile.TemporaryDirectory(prefix="nb-pre-merge-test-")
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        (root / "scripts").mkdir()
        shutil.copyfile(HERE / "pre_merge_check.sh", root / "scripts/pre_merge_check.sh")
        (root / "moon.mod").write_text('name = "test/gate"\n')
        (root / "moon.pkg").touch()
        (root / "lib").mkdir()
        (root / "lib/moon.pkg").write_text("\n")
        (root / "lib/lib.mbt").write_bytes(FORMATTED_SOURCE)
        self.git(root, "init", "--quiet")
        self.git(root, "add", "--all")
        self.git(root, "-c", "user.name=test", "-c", "user.email=test@example.invalid", "commit", "--quiet", "-m", "fixture")
        return root

    def git(self, root, *args):
        subprocess.run(["git", *args], cwd=root, check=True, capture_output=True, timeout=30)

    def check(self, root, *args):
        result = subprocess.run(
            ["/bin/bash", "scripts/pre_merge_check.sh", "--pkg", "lib", "--target", "native", *args],
            cwd=root, env=clean_environment(), capture_output=True, text=True, timeout=120,
        )
        return result, result.stdout + result.stderr

    def assert_blocked(self, root, relative, unformatted):
        path = root / relative
        path.write_bytes(unformatted)
        self.git(root, "add", relative)
        result, output = self.check(root)
        self.assertEqual(result.returncode, 1, output)
        self.assertIn("FAIL: moon fmt produced formatting changes", result.stderr)
        self.assertIn(relative, result.stderr)
        self.assertNotIn("[2/4]", output)
        self.assertNotEqual(path.read_bytes(), unformatted)
        # Second review B-3: the first run formatted the file but nobody staged it; running again
        # must still fail, because the index is what gets committed.
        result, output = self.check(root)
        self.assertEqual(result.returncode, 1, output)
        self.assertIn("formatter inputs differ from the index", result.stderr)
        self.assertIn(relative, result.stderr)
        self.assertNotIn("[2/4]", output)

    def test_unformatted_source_is_blocked(self):
        self.assert_blocked(self.fixture(), "lib/lib.mbt", b"///|\npub fn answer()->Int{42}\n")

    def test_a7_unformatted_moon_pkg_is_blocked(self):
        self.assert_blocked(self.fixture(), "lib/moon.pkg", b'import {\n      "moonbitlang/core/math"   ,\n}\n')

    def test_clean_package_passes_without_test_commands(self):
        result, output = self.check(self.fixture())
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("[4/4] Running change-specific tests (0 command(s))", output)
        self.assertIn("PRE_MERGE_CHECK_PASS", output)

    def test_r2_pkg_outside_the_checkout_is_refused(self):
        root = self.fixture()
        outside = tempfile.TemporaryDirectory(prefix="nb-pre-merge-outside-")
        self.addCleanup(outside.cleanup)
        source = Path(outside.name) / "lib.mbt"
        source.write_bytes(b"///|\npub fn answer()->Int{42}\n")
        (Path(outside.name) / "moon.pkg").write_text("\n")
        result = subprocess.run(
            ["/bin/bash", "scripts/pre_merge_check.sh", "--pkg", os.path.relpath(outside.name, root)],
            cwd=root, env=clean_environment(), capture_output=True, text=True, timeout=120,
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("resolves outside this checkout", result.stderr)
        self.assertEqual(source.read_bytes(), b"///|\npub fn answer()->Int{42}\n")

    def test_r2_default_run_formats_every_package(self):
        # CI runs moon fmt over the whole repo; the default pre-merge run must not cover less.
        root = self.fixture()
        (root / "other").mkdir()
        (root / "other/moon.pkg").write_text("\n")
        (root / "other/other.mbt").write_bytes(b"///|\npub fn other()->Int{7}\n")
        self.git(root, "add", "--all")
        result = subprocess.run(
            ["/bin/bash", "scripts/pre_merge_check.sh", "--target", "native"],
            cwd=root, env=clean_environment(), capture_output=True, text=True, timeout=120,
        )
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 1, output)
        self.assertIn("FAIL: moon fmt produced formatting changes", result.stderr)
        self.assertIn("other/other.mbt", result.stderr)

    def test_a7_failing_pipeline_in_a_test_command_fails(self):
        result, output = self.check(self.fixture(), "--test", "true", "--test", "false | cat")
        self.assertNotEqual(result.returncode, 0, output)
        self.assertNotIn("PRE_MERGE_CHECK_PASS", output)

if __name__ == "__main__":
    unittest.main()

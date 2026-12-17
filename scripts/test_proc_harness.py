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

from scripts.proc_harness import signal_process_group


ROOT = Path(__file__).resolve().parents[1]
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
                cwd=ROOT / "scripts",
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
            self.assertFalse(signal_process_group(pid, signal.SIGTERM))
        finally:
            os.waitpid(pid, 0)

    def test_sibling_python_harness_matches(self):
        sibling = ROOT.parent / "taskdesk"
        if not sibling.is_dir():
            self.skipTest("sibling TaskDesk checkout unavailable")
        relative = "scripts/proc_harness.py"
        self.assertEqual((ROOT / relative).read_bytes(), (sibling / relative).read_bytes())

    @unittest.skipUnless(shutil.which("moon") and shutil.which("bash"), "requires MoonBit and bash")
    def test_pre_merge_check_blocks_unformatted_moonbit(self):
        with tempfile.TemporaryDirectory(prefix="nb-pre-merge-test-") as directory:
            clone = Path(directory) / "nativebit"
            subprocess.run(
                ["git", "clone", "--quiet", "--local", str(ROOT), str(clone)],
                check=True, capture_output=True, timeout=30,
            )
            source = clone / "nativebit.mbt"
            unformatted = source.read_bytes() + b"\n///|\nfn format_gate_fixture()->Int{42}\n"
            source.write_bytes(unformatted)
            subprocess.run(
                ["git", "add", source.name], cwd=clone, check=True, timeout=10
            )
            result = subprocess.run(
                ["bash", "scripts/pre_merge_check.sh"], cwd=clone, env=clean_environment(),
                capture_output=True, text=True, timeout=90,
            )
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 1, output)
            self.assertIn("FAIL: moon fmt produced formatting changes", output)
            self.assertIn(source.name, result.stderr)
            self.assertNotIn("[2/4]", output)
            self.assertNotEqual(source.read_bytes(), unformatted)


if __name__ == "__main__":
    unittest.main()

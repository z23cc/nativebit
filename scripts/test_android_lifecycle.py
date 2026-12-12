"""Exercise the Android lifecycle acceptance checks without adb or an installed SDK."""

from contextlib import redirect_stdout
import io
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_android_spike as spike


def event(generation, size="400x800", sample="aaa"):
    released = size == "0x0"
    state = "DESTROYED" if released else "OK"
    return (f"ANDROID_WINDOW_{state} session=45 generation={generation} surface={size} "
            f"presented={0 if released else 2} sample={sample} failures=0 detail=rgb_range_667\n")


def replay(rows, pids=("17",) * 6):
    lines = iter(rows)
    processes = iter(pids)

    def shell(command, *_args, **_kwargs):
        if command == "pidof":
            return SimpleNamespace(stdout=next(processes))
        if command == "run-as":
            return SimpleNamespace(stdout=next(lines))
        if command != "am":
            raise AssertionError(command)

    with patch.object(spike.time, "sleep"), redirect_stdout(io.StringIO()):
        return spike.run_lifecycle(shell, 1, "45")


class AndroidLifecycleTests(unittest.TestCase):
    def setUp(self):
        self.rows = [event(1), event(2, "800x400", "bbb"), event(3),
                     event(4, "0x0", "0"), event(5)]

    def test_waits_for_new_generation_and_expected_orientation(self):
        rows = self.rows[:1] + [event(1, "800x400", "bad"), event(2)] + self.rows[1:]
        events = replay(rows)
        self.assertEqual([e["stage"] for e in events],
                         ["initial", "landscape", "portrait", "background", "restored"])
        self.assertEqual(events[1]["sample"], "bbb")

    def test_rejects_stale_pixels_wrong_count_and_failed_previous_generation(self):
        for index, source, replacement in [
            (1, "bbb", "aaa"), (2, "aaa", "ccc"), (3, "presented=0", "presented=1"),
            (4, "rgb_range_667", "rgb_range_0"), (4, "presented=2", "presented=1"),
            (4, "failures=0", "failures=1"), (4, "session=45", "session=90"),
        ]:
            rows = self.rows.copy()
            rows[index] = rows[index].replace(source, replacement)
            with self.subTest(replacement=replacement), self.assertRaises(SystemExit):
                replay(rows)

    def test_rejects_restarted_process(self):
        with self.assertRaisesRegex(SystemExit, "process restarted"):
            replay(self.rows, ("17",) * 5 + ("18",))


if __name__ == "__main__":
    unittest.main()

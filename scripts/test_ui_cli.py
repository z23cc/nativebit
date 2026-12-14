import json
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


CLI = Path(__file__).resolve().with_name("nativebit.py")
VIEW = ("--size", "640x480", "--scale", "1", "--at", "64", "--theme", "dark")
INITIAL = "Add one. Clicks: 0"
CLICKED = "Add one. Clicks: 1"
CLICK = {"action": "click", "target": INITIAL}
CAPTURE = {"action": "snapshot", "name": "clicked"}
STEPS = [CLICK, {"action": "assert", "target": CLICKED}, CAPTURE]


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


class UiCliTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.project = self.root / "Counter 示例"
        self.invoke("new", "--template", "counter")

    def invoke(self, command, *args, ok=True):
        result = subprocess.run(
            [sys.executable, "-B", str(CLI), command, self.project.name, *map(str, args)],
            cwd=self.root,
            capture_output=True,
            encoding="utf-8",
            timeout=180,
        )
        self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
        return result

    def assert_png(self, path):
        data = path.read_bytes()
        self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(data[12:16], b"IHDR")
        self.assertEqual(struct.unpack(">II", data[16:24]), (640, 480))
        return data

    def assert_button(self, tree, label):
        nodes = tree["nodes"]
        buttons = [node for node in nodes if node["role"] == "button" and node["label"] == label]
        self.assertEqual(len(buttons), 1, tree)
        self.assertIsNotNone(buttons[0]["id"])
        self.assertIn(tree["focused"], [None] + [node["id"] for node in nodes])

    def run_script(self, command, name, *args, steps=STEPS, ok=True):
        script = self.root / f"{name}.json"
        script.write_text(json.dumps({"steps": steps}), encoding="utf-8")
        out = self.root / name
        self.invoke(command, *VIEW, "--script", script, "--out-dir", out, *args, ok=ok)
        return out

    def test_snapshot_and_existing_output(self):
        out = self.root / "Counter capture.png"
        self.invoke("snapshot", *VIEW, "--out", out)
        original = self.assert_png(out)
        self.invoke("snapshot", *VIEW, "--out", out, ok=False)
        self.assertEqual(out.read_bytes(), original)

    def test_tree_and_inspect(self):
        tree = json.loads(self.invoke("tree", *VIEW).stdout)
        self.assert_button(tree, INITIAL)
        inspection = json.loads(self.invoke("inspect", *VIEW).stdout)
        self.assert_button(inspection["tree"], INITIAL)
        self.assertEqual(inspection["warnings"], [])
        for command in ("tree", "inspect"):
            with self.subTest(command=command):
                out = self.root / f"{command}.json"
                self.invoke(command, *VIEW, "--out", out)
                saved = read_json(out)
                self.assert_button(saved if command == "tree" else saved["tree"], INITIAL)
                original = out.read_bytes()
                self.invoke(command, *VIEW, "--out", out, ok=False)
                self.assertEqual(out.read_bytes(), original)

    def test_replay_click_assert_and_capture(self):
        out = self.run_script("replay", "replayed")
        self.assertIs(read_json(out / "report.json")["ok"], True)
        self.assert_png(out / "clicked.png")
        self.assert_button(read_json(out / "clicked.json"), CLICKED)
        original = {path.name: path.read_bytes() for path in out.iterdir()}
        self.run_script("replay", out.name, steps=[CAPTURE], ok=False)
        self.assertEqual({path.name: path.read_bytes() for path in out.iterdir()}, original)

    def test_failed_assertion_captures_current_frame(self):
        steps = [CLICK, {"action": "assert", "target": INITIAL}]
        out = self.run_script("replay", "failed", steps=steps, ok=False)
        self.assertIs(read_json(out / "report.json")["ok"], False)
        self.assert_png(out / "failure.png")
        self.assert_button(read_json(out / "failure.json"), CLICKED)

    def test_ui_records_compares_and_reports_pixel_mismatch(self):
        baselines = self.root / "baselines"
        baseline = baselines / "clicked.png"
        args = ("--baseline-dir", baselines)
        recorded = self.run_script("test-ui", "recorded", *args, "--record")
        self.assertIs(read_json(recorded / "report.json")["ok"], True)
        original = self.assert_png(baseline)
        matched = self.run_script("test-ui", "matched", *args)
        self.assertIs(read_json(matched / "report.json")["ok"], True)
        self.assertFalse((matched / "clicked.diff.png").exists())
        self.assert_button(read_json(matched / "clicked.json"), CLICKED)
        mismatch = self.run_script("test-ui", "mismatch", *args, steps=[CAPTURE], ok=False)
        self.assertIs(read_json(mismatch / "report.json")["ok"], False)
        self.assert_png(mismatch / "clicked.diff.png")
        self.run_script("test-ui", "record again", *args, "--record", steps=[CAPTURE], ok=False)
        self.assertEqual(baseline.read_bytes(), original)

    def test_ui_rejects_missing_baseline(self):
        baselines = self.root / "empty baselines"
        baselines.mkdir()
        self.run_script("test-ui", "missing", "--baseline-dir", baselines, ok=False)
        self.assertEqual(list(baselines.iterdir()), [])

    def test_ui_cannot_compare_against_its_own_output(self):
        script = self.root / "scene.json"
        script.write_text(json.dumps({"steps": [CAPTURE]}), encoding="utf-8")
        baseline = self.root / "Baselines"
        out = self.root / "baselines"
        result = self.invoke(
            "test-ui", *VIEW, "--script", script, "--baseline-dir", baseline, "--out-dir", out, ok=False
        )
        report = out / "report.json"
        error = read_json(report)["error"] if report.exists() else result.stderr
        self.assertIn("baseline", error.casefold(), error)

    def test_ui_rejects_destination_below_sdk_case_alias(self):
        sdk = self.root / "SDK"
        (sdk / "child").mkdir(parents=True)
        alias = self.root / "sdk"
        if not alias.exists():
            self.skipTest("requires a case-insensitive temporary volume")

        from ui_cli import _destination

        with self.assertRaisesRegex(ValueError, "outside the SDK"):
            _destination(alias / "child" / "result.png", sdk.resolve())

    def test_replay_rejects_malformed_scripts(self):
        script = self.root / "invalid.json"
        for kind, invalid in (("syntax", "{"), ("shape", '{"steps": "click"}')):
            with self.subTest(kind=kind):
                script.write_text(invalid, encoding="utf-8")
                out = self.root / kind
                self.invoke("replay", *VIEW, "--script", script, "--out-dir", out, ok=False)

    def test_locked_rejects_before_build_or_output(self):
        out = self.root / "locked.png"
        result = self.invoke("snapshot", *VIEW, "--locked", "--out", out, ok=False)
        self.assertIn("nativebit.lock", result.stdout + result.stderr)
        self.assertFalse((self.project / "_build").exists())
        self.assertFalse(out.exists())


if __name__ == "__main__":
    unittest.main()

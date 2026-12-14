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
INCREMENT = {"action": "invoke", "id": "counter.increment"}
ACTION_CATALOG = [
    {"id": "counter.increment", "title": "Add one", "context": "Counter", "shortcut": "", "enabled": True},
    {"id": "counter.reject", "title": "Reject", "context": "Counter", "shortcut": "", "enabled": True},
]
INVOKED_CATALOG = [dict(ACTION_CATALOG[0], enabled=False), ACTION_CATALOG[1]]
ACTION_STEPS = [INCREMENT, {"action": "assert", "target": CLICKED}, CAPTURE]

COUNTER_ACTION_EXPORTS = """
///|
#export_name("nb_actions_json")
pub fn nb_actions_json() -> String {
  let enabled = match driver.runtime() {
    Some(runtime) => runtime.state() == 0
    None => false
  }
  let catalog : Json = [
    {
      "id": "counter.increment",
      "title": "Add one",
      "context": "Counter",
      "shortcut": "",
      "enabled": Json::boolean(enabled),
    },
    {
      "id": "counter.reject",
      "title": "Reject",
      "context": "Counter",
      "shortcut": "",
      "enabled": true,
    },
  ]
  catalog.stringify()
}

///|
#export_name("nb_invoke_action")
pub fn nb_invoke_action(id : String) -> Int32 {
  // The host must enforce the catalog's enabled state before calling this export.
  if id == "counter.increment" && driver.post_message(@app.Increment) {
    1
  } else {
    0
  }
}
"""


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

    def write_script(self, name, steps):
        script = self.root / f"{name}.json"
        script.write_text(json.dumps({"steps": steps}), encoding="utf-8")
        return script

    def run_script(self, command, name, *args, steps=STEPS, ok=True):
        script = self.write_script(name, steps)
        out = self.root / name
        self.invoke(command, *VIEW, "--script", script, "--out-dir", out, *args, ok=ok)
        return out

    def add_counter_action_exports(self):
        with (self.project / "web" / "main.mbt").open("a", encoding="utf-8") as entry:
            entry.write(COUNTER_ACTION_EXPORTS)

    def add_counter_update_export(self, rows):
        json_literal = json.dumps(json.dumps(rows))
        with (self.project / "web" / "main.mbt").open("a", encoding="utf-8") as entry:
            entry.write(f'''
///|
#export_name("nb_view_updates_json")
pub fn nb_view_updates_json() -> String {{
  {json_literal}
}}
''')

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
        self.assertEqual(
            set(inspection),
            {"ok", "platform", "browser", "viewport", "scale", "theme", "at", "version", "tree", "warnings", "paint"},
        )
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

    def test_inspect_layout_after_script(self):
        before = json.loads(self.invoke("inspect", *VIEW, "--layout").stdout)
        self.assert_button(before["tree"], INITIAL)
        script = self.write_script("layout-click", [CLICK])
        after = json.loads(self.invoke("inspect", *VIEW, "--layout", "--script", script).stdout)
        self.assert_button(after["tree"], CLICKED)
        for inspection in (before, after):
            self.assertNotIn("updates", inspection)
            layout = inspection["layout"]
            self.assertEqual(set(layout), {"passes", "computed", "reused"})
            for count in layout.values():
                self.assertIs(type(count), int)
                self.assertGreaterEqual(count, 0)
            self.assertGreater(layout["computed"], 0)
        self.assertGreater(after["layout"]["passes"], before["layout"]["passes"])

    def test_inspect_layout_without_stats(self):
        entry = self.project / "web" / "main.mbt"
        source = entry.read_text(encoding="utf-8")
        stat_call = "driver.stat(kind)"
        self.assertIn(stat_call, source)
        # Kind 23 advertises layout stats. Preserve the other host stats.
        entry.write_text(
            source.replace(stat_call, f"if kind == 23 {{ 0 }} else {{ {stat_call} }}", 1),
            encoding="utf-8",
        )
        inspection = json.loads(self.invoke("inspect", *VIEW, "--layout", "--updates").stdout)
        self.assert_button(inspection["tree"], INITIAL)
        self.assertIsNone(inspection["layout"])
        self.assertEqual(inspection["updates"], [])

    def test_inspect_damage_after_script(self):
        width, height, scale = 640, 480, 2
        view = ("--size", f"{width}x{height}", "--scale", scale)
        frame_pixels = width * height * scale**2
        before = json.loads(self.invoke("inspect", *view, "--damage").stdout)
        script = self.write_script("damage-click", [CLICK])
        after = json.loads(self.invoke("inspect", *view, "--damage", "--script", script).stdout)

        kinds = ("full", "partial", "unchanged")
        for inspection, label in ((before, INITIAL), (after, CLICKED)):
            with self.subTest(label=label):
                self.assert_button(inspection["tree"], label)
                damage = inspection["damage"]
                self.assertEqual(set(damage), {*kinds, "paintedPixels", "totalPixels", "last"})
                for key in (*kinds, "paintedPixels", "totalPixels"):
                    self.assertIs(type(damage[key]), int, key)
                    self.assertGreaterEqual(damage[key], 0, key)
                self.assertGreaterEqual(damage["full"], 1)
                self.assertEqual(sum(damage[kind] for kind in kinds), inspection["paint"]["count"])
                self.assertEqual(damage["totalPixels"], inspection["paint"]["count"] * frame_pixels)
                full_pixels = damage["full"] * frame_pixels
                self.assertGreaterEqual(damage["paintedPixels"], full_pixels + damage["partial"])
                self.assertLessEqual(damage["paintedPixels"], full_pixels + damage["partial"] * frame_pixels)

                last = damage["last"]
                self.assertEqual(set(last), {"kind", "rect", "reason"})
                self.assertIn(last["kind"], kinds)
                self.assertGreater(damage[last["kind"]], 0)
                self.assertIsInstance(last["reason"], str)
                if last["kind"] == "partial" or last["rect"] is not None:
                    rect = last["rect"]
                    self.assertIsInstance(rect, dict)
                    self.assertEqual(set(rect), {"x", "y", "w", "h"})
                    self.assertGreaterEqual(rect["x"], 0)
                    self.assertGreaterEqual(rect["y"], 0)
                    self.assertGreater(rect["w"], 0)
                    self.assertGreater(rect["h"], 0)
                    self.assertLessEqual(rect["x"] + rect["w"], width * scale)
                    self.assertLessEqual(rect["y"] + rect["h"], height * scale)

        for key in ("paintedPixels", "totalPixels"):
            self.assertGreater(after["damage"][key], before["damage"][key], key)

    def test_inspect_updates_without_export(self):
        inspection = json.loads(self.invoke("inspect", *VIEW, "--updates").stdout)
        self.assert_button(inspection["tree"], INITIAL)
        self.assertEqual(inspection["updates"], [])
        self.assertNotIn("layout", inspection)

    def test_inspect_updates_without_action_export(self):
        rows = [
            {"id": "counter.view", "builds": 2, "reuses": 3, "last": "reused"},
            {"id": "counter.details", "builds": 0, "reuses": 0, "last": None},
        ]
        self.add_counter_update_export(rows)
        inspection = json.loads(self.invoke("inspect", *VIEW, "--updates").stdout)
        self.assert_button(inspection["tree"], INITIAL)
        self.assertEqual(inspection["updates"], rows)
        self.assertNotIn("actions", inspection)

    def test_inspect_rejects_malformed_update_counters(self):
        self.add_counter_update_export([
            {"id": "counter.view", "builds": -1, "reuses": 0, "last": "cold"},
        ])
        inspection = json.loads(self.invoke("inspect", *VIEW).stdout)
        self.assertNotIn("updates", inspection)

        out = self.root / "invalid-updates.json"
        result = self.invoke("inspect", *VIEW, "--updates", "--out", out, ok=False)
        self.assertIn("Invalid nb_view_updates_json counters", result.stderr)
        self.assertFalse(out.exists())

    def test_replay_click_assert_and_capture(self):
        out = self.run_script("replay", "replayed")
        self.assertIs(read_json(out / "report.json")["ok"], True)
        self.assert_png(out / "clicked.png")
        tree = read_json(out / "clicked.json")
        self.assert_button(tree, CLICKED)
        self.assertNotIn("actions", tree)
        original = {path.name: path.read_bytes() for path in out.iterdir()}
        self.run_script("replay", out.name, steps=[CAPTURE], ok=False)
        self.assertEqual({path.name: path.read_bytes() for path in out.iterdir()}, original)

    def test_uninstrumented_actions(self):
        self.assertEqual(json.loads(self.invoke("actions", *VIEW).stdout), {"actions": []})
        inspection = json.loads(self.invoke("inspect", *VIEW, "--actions").stdout)
        self.assert_button(inspection["tree"], INITIAL)
        self.assertEqual(inspection["actions"], [])
        out = self.run_script("replay", "unavailable", steps=[INCREMENT], ok=False)
        self.assertIn("Action invocation is unavailable", read_json(out / "report.json")["error"])

    def test_action_catalog_and_read_only_scripts(self):
        self.add_counter_action_exports()
        self.assertEqual(json.loads(self.invoke("actions", *VIEW).stdout), {"actions": ACTION_CATALOG})
        inspection = json.loads(self.invoke("inspect", *VIEW, "--actions").stdout)
        self.assert_button(inspection["tree"], INITIAL)
        self.assertEqual(inspection["actions"], ACTION_CATALOG)

        script = self.write_script("observe", ACTION_STEPS)
        self.assertEqual(
            json.loads(self.invoke("actions", *VIEW, "--script", script).stdout),
            {"actions": INVOKED_CATALOG},
        )
        inspection = json.loads(self.invoke("inspect", *VIEW, "--script", script).stdout)
        self.assert_button(inspection["tree"], CLICKED)
        self.assertNotIn("actions", inspection)
        out = self.root / "inspection.json"
        self.invoke("inspect", *VIEW, "--actions", "--script", script, "--out", out)
        inspection = read_json(out)
        self.assert_button(inspection["tree"], CLICKED)
        self.assertEqual(inspection["actions"], INVOKED_CATALOG)
        self.assertEqual(set(self.root.iterdir()), {self.project, script, out})
        self.assertEqual(list((self.project / "_build").iterdir()), [])

    def test_replay_actions(self):
        self.add_counter_action_exports()
        out = self.run_script("replay", "invoked", steps=ACTION_STEPS)
        self.assertIs(read_json(out / "report.json")["ok"], True)
        self.assert_png(out / "clicked.png")
        tree = read_json(out / "clicked.json")
        self.assert_button(tree, CLICKED)
        self.assertEqual(tree["actions"], INVOKED_CATALOG)

        for name, steps, message in (
            ("disabled", [INCREMENT, INCREMENT], 'Action "counter.increment" is disabled'),
            ("unknown", [{"action": "invoke", "id": "missing"}], 'Unknown action "missing"'),
            ("rejected", [{"action": "invoke", "id": "counter.reject"}], 'App rejected action "counter.reject"'),
        ):
            with self.subTest(name=name):
                out = self.run_script("replay", name, steps=steps, ok=False)
                report = read_json(out / "report.json")
                self.assertIs(report["ok"], False)
                self.assertEqual((report["step"], report["action"]), (len(steps), "invoke"))
                self.assertIn(message, report["error"])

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

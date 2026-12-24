"""Black-box tests for SDK inspection and pinning."""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
CLI = Path("scripts/nativebit.py")
MANIFEST = "nativebit-sdk.json"
LOCK = "nativebit.lock"


def python(script, *args, cwd, moon=True):
    env = {**os.environ, "PYTHONUTF8": "1"}
    if not moon:
        env["PATH"] = str(cwd / "no-toolchain")
    return subprocess.run(
        [sys.executable, "-B", str(script), *map(str, args)],
        cwd=cwd,
        env=env,
        check=False,
        capture_output=True,
        encoding="utf-8",
        errors="replace",
        timeout=120 if moon else 20,
    )


def snapshot(root):
    return {
        path.relative_to(root): (
            path.stat().st_mtime_ns,
            hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None,
        )
        for path in root.rglob("*")
    }


def update_sdk_file(sdk, relative, contents):
    (sdk / relative).write_bytes(contents)
    path = sdk / MANIFEST
    manifest = json.loads(path.read_bytes())
    manifest["sha256"][relative] = hashlib.sha256(contents).hexdigest()
    path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    return manifest


class SdkCliTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        source = Path(temporary.name) / "source"
        # The packager uses a fixed output path under its own checkout.
        shutil.copytree(
            ROOT,
            source,
            ignore=shutil.ignore_patterns(
                ".git", "_build", ".mooncakes", "moon.work", "node_modules", "__pycache__"
            ),
        )
        result = python(source / "scripts/package_sdk.py", cwd=source)
        if result.returncode:
            raise AssertionError(result.stdout + result.stderr)
        cls.bundle = Path(result.stdout.strip().splitlines()[-1])

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.cwd = Path(temporary.name)
        self.sdk = self.unpack("SDK 示例")
        self.project = self.cwd / "Counter 项目"
        self.lock = self.project / LOCK
        self.invoke("new")
        self.assertFalse(self.lock.exists())

    def unpack(self, name):
        sdk = self.cwd / name
        with ZipFile(self.bundle) as archive:
            archive.extractall(sdk)
        return sdk

    def invoke(self, command, *args, sdk=None, error=None, moon=False):
        cli = (self.sdk if sdk is None else sdk) / CLI
        result = python(cli, command, self.project.name, *args, cwd=self.cwd, moon=moon)
        output = (result.stdout + result.stderr).replace("\\", "/").lower()
        if error is None:
            self.assertEqual(result.returncode, 0, output)
        else:
            self.assertNotEqual(result.returncode, 0, output)
            self.assertIn(error, output)
        return output


    def test_texts_from_extracted_sdk(self):
        directory = self.project / "app/locales"
        directory.mkdir()
        def save(tag, obj):
            (directory / (tag + ".json")).write_text(json.dumps(obj), encoding="utf-8")

        save("en", {"hi": "Hi {name}"})
        save("de", {"hi": "Hallo {wrong}"})
        self.invoke("texts", moon=True, error="placeholders")
        save("de", {"hello": "Hallo"})
        self.invoke("texts", moon=True, error="missing or unknown")
        (directory / "de.json").write_text('{"hi":"a","hi":"b"}', encoding="utf-8")
        self.invoke("texts", moon=True, error="duplicate")
        for tags, forms in (
            ("en en-GB en-US de nl tr sv da nb fi hi", "one other"),
            ("it es fr pt-PT pt-BR", "one many other"),
            ("pl ru uk", "one few many"), ("cs", "one few other"),
            ("zh zh-Hans zh-Hant ja ko th vi id", "other"), ("he", "one two other"),
            ("ar", "zero one two few many other"),
        ):
            for tag in tags.split():
                save(tag, {"hi": tag + ' "{name}"', "items": {
                    f: f + " {count}" for f in forms.split()
                }})
        save("zh-Hant-TW", {"hi": None, "items": None})
        result = python(self.sdk / CLI, "texts", cwd=self.project)
        self.assertEqual(result.returncode, 0, result.stderr)
        output = self.project / "app/texts.mbt"
        text = output.read_text(encoding="utf-8")
        self.assertEqual(text.count("fn texts_one("), 1)
        self.invoke("texts", "--check", moon=True)
        (self.project / "app/messages_wbtest.mbt").write_text("""
test "plural families and explicit fallback" {
  let t = Texts::new(() => "zh-Hant-TW")
  assert_eq(t.hi(name="A"), "zh-Hant \\"A\\"")
  for tag in ["zh-TW", "zh_HK", "zh-MO", "zh-Hant-CN"] {
    assert_eq(Texts::preferred([tag]), "zh-hant")
    assert_eq(Texts::new(() => tag).hi(name="A"), "zh-Hant \\"A\\"")
  }
  for (tag, n, expected) in [
    ("fr", 0, "one"), ("hi", 0, "one"), ("de", 0, "other"),
    ("pt-PT", 0, "other"), ("pt-BR", 0, "one"), ("es", 1000000, "many"),
    ("pl", 21, "many"), ("ru", 21, "one"), ("uk", 12, "many"),
    ("cs", 2, "few"), ("he", 2, "two"), ("ar", -11, "many"),
    ("zh-Hans", 1, "other"), ("ar", -2147483648, "many")
  ] {
    assert_eq(Texts::new(() => tag).items(count=n), expected + " " + n.to_string())
  }
}
""", encoding="utf-8")
        self.invoke("check", moon=True)
        output.write_text("stale", encoding="utf-8")
        self.invoke("texts", "--check", moon=True, error="stale")
        self.assertEqual(output.read_text(encoding="utf-8"), "stale")
    def test_generated_counter_kit_test_runs(self):
        kit_test = self.project / "app/counter_kit_wbtest.mbt"
        self.assertTrue(kit_test.is_file(), "generated counter has no kit test")
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            (work / "moon.work").write_text("members = []\n", encoding="utf-8")
            linked = subprocess.run(
                ["moon", "work", "use", str(self.project), str(self.sdk)],
                cwd=work,
                check=False,
                capture_output=True,
                encoding="utf-8",
                errors="replace",
                timeout=120,
            )
            self.assertEqual(linked.returncode, 0, linked.stdout + linked.stderr)
            result = subprocess.run(
                ["moon", "test", "--frozen", "--target", "all", str(self.project / "app")],
                cwd=work,
                check=False,
                capture_output=True,
                encoding="utf-8",
                errors="replace",
                timeout=120,
            )
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn("failed: 0", output)

    def test_doctor_and_explicit_pin_of_selected_sdk(self):
        update_sdk_file(self.sdk, CLI.as_posix(), b'raise SystemExit("SDK CLI was executed")\n')
        manifest = update_sdk_file(self.sdk, "notes 示例.txt", b"SDK snapshot\n")
        before_project = snapshot(self.project)
        before_sdk = snapshot(self.sdk)
        self.invoke("doctor", "--target", "web", "--sdk", self.sdk.name, sdk=ROOT, moon=True)
        self.assertEqual(snapshot(self.project), before_project)

        self.invoke("pin", "--sdk", self.sdk.name, sdk=ROOT)
        canonical = json.dumps(manifest, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        self.assertEqual(
            json.loads(self.lock.read_bytes()),
            {
                "format": 1,
                "module": manifest["module"],
                "version": manifest["version"],
                "sha256": hashlib.sha256(canonical.encode("utf-8")).hexdigest(),
            },
        )
        after_pin = snapshot(self.project)
        self.assertEqual(set(after_pin) - set(before_project), {Path(LOCK)})
        self.assertEqual({path: after_pin[path] for path in before_project}, before_project)
        self.invoke("doctor", "--locked", "--sdk", self.sdk.name, sdk=ROOT, moon=True)
        self.assertEqual(snapshot(self.project), after_pin)
        self.assertEqual(snapshot(self.sdk), before_sdk)

    def test_doctor_checks_project_prerequisites_for_requested_target(self):
        (self.project / "windows/moon.pkg").unlink()
        self.invoke("doctor", moon=True)
        self.invoke("doctor", error="missing tool: moon")
        self.invoke("doctor", "--target", "windows", error="windows/moon.pkg")
        (self.project / "nativebit.json").write_text('{"format": 2}', encoding="utf-8")
        self.invoke("doctor", error="nativebit.json")
        (self.project / "nativebit.json").write_text('{"format": 1}', encoding="utf-8")
        (self.project / "moon.mod").unlink()
        self.invoke("doctor", error="moon.mod")

    def test_unavailable_sdk_imports_prevent_repinning_a_legacy_app(self):
        self.invoke("pin")
        update_sdk_file(self.sdk, "notes.txt", b"new snapshot")
        with (self.project / "app/moon.pkg").open("a", encoding="utf-8") as manifest:
            manifest.write('\nimport { "z23cc/nativebit/base", "z23cc/nativebit/element" @elm }\n')
        before = snapshot(self.project)
        for command in ("doctor", "pin"):
            result = self.invoke(command, error="app/moon.pkg: z23cc/nativebit/base")
            self.assertIn("app/moon.pkg: z23cc/nativebit/element", result)
            self.assertEqual(snapshot(self.project), before)

    def test_doctor_checks_selected_entry_but_pin_covers_all_entries(self):
        with (self.project / "app/moon.pkg").open("a", encoding="utf-8") as manifest:
            manifest.write('\n// import { "z23cc/nativebit/base" }\n')
        with (self.project / "web/moon.pkg").open("a", encoding="utf-8") as manifest:
            manifest.write('\nimport { "z23cc/nativebit/platform/web" @old }\n')
        self.invoke("doctor", moon=True)
        error = "web/moon.pkg: z23cc/nativebit/platform/web"
        self.invoke("doctor", "--target", "web", error=error)
        self.invoke("pin", "--sdk", self.sdk.name, sdk=ROOT, error=error)
        self.assertFalse(self.lock.exists())

    def test_doctor_resolves_imports_in_a_pre_workspace_sdk(self):
        legacy = self.cwd / "legacy"
        legacy.mkdir()
        metadata = (self.sdk / "moon.mod").read_text(encoding="utf-8")
        (legacy / "moon.mod").write_text(
            metadata.replace('source = "packages/nativebit"', ''), encoding="utf-8"
        )
        for package in ("", "element", "platform/web"):
            entry = legacy / package
            entry.mkdir(parents=True, exist_ok=True)
            (entry / "moon.pkg").touch()
        shutil.copytree(self.sdk / "platform/web/js", legacy / "platform/web/js")
        for adapter in ("store.mjs", "page_input.mjs"):
            shutil.copy2(self.sdk / "platform/web" / adapter, legacy / "platform/web" / adapter)
        (self.project / "app/moon.pkg").write_text(
            'import { "z23cc/nativebit", "z23cc/nativebit/element" }', encoding="utf-8"
        )
        (self.project / "web/moon.pkg").write_text(
            'import { "z23cc/nativebit/platform/web" }', encoding="utf-8"
        )
        self.invoke("doctor", "--target", "web", "--sdk", legacy.name, moon=True)

    def test_web_build_error_names_the_source_and_preserves_the_lock(self):
        self.invoke("pin")
        before = self.lock.read_bytes()
        with (self.project / "app/counter.mbt").open("a", encoding="utf-8") as source:
            source.write("\nfn invalid_edit(\n")
        self.assertTrue((self.sdk / "scripts/dev_preview.mjs").is_file())
        report = self.cwd / "diagnostics.txt"
        with patch.dict(os.environ, NATIVEBIT_DEV_DIAGNOSTICS=str(report)):
            output = self.invoke(
                "package", "--target", "web", "--out-dir", "Site", "--locked",
                moon=True, error="moon build failed for web",
            )
        summary = report.read_text(encoding="utf-8")
        self.assertRegex(summary.replace("\\", "/"), r"app/counter\.mbt:\d+:\d+")
        self.assertLessEqual(len(summary.splitlines()), 3)
        self.assertNotIn(str(self.cwd), summary)
        self.assertNotIn("fn invalid_edit(", summary)
        self.assertRegex(output, r"app/counter\.mbt:\d+:\d+")
        self.assertIn("fn invalid_edit(", output)
        self.assertNotIn('"$message_type"', output)
        self.assertFalse((self.cwd / "Site").exists())
        self.assertEqual(self.lock.read_bytes(), before)

    def test_rejects_project_and_output_inside_extraction(self):
        before = snapshot(self.sdk)
        result = python(self.sdk / CLI, "new", self.sdk / "Q", cwd=self.cwd, moon=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("outside", result.stderr)
        self.invoke("pin")
        self.invoke("package", "--target", "web", "--locked", "--out-dir", self.sdk / "site",
                    error="outside")
        self.assertEqual(snapshot(self.sdk), before)

    def test_target_requires_sources_and_web_host(self):
        self.invoke("pin")
        source = self.project / "web/main.mbt"
        source.rename(source.with_name("custom.mbt"))
        self.invoke("doctor", "--target", "web", "--locked", moon=True)
        source.with_name("custom.mbt").unlink()
        self.invoke("doctor", "--target", "web", "--locked", error="web sources")
        self.invoke("package", "--target", "web", "--out-dir", "out", "--locked",
                    error="web sources")
        self.assertFalse((self.project / "_build").exists())
        source.write_text("// restored", encoding="utf-8")
        (self.sdk / MANIFEST).unlink()
        (self.sdk / "platform/web/js/nb_web_host.mjs").unlink()
        self.invoke("doctor", "--target", "web", error="nb_web_host.mjs")

    def test_new_rejects_a_modified_template_before_creating_project(self):
        template = self.sdk / "templates/counter/app/counter.mbt.in"
        template.write_bytes(template.read_bytes() + b"\n// edited\n")
        result = python(self.sdk / CLI, "new", "another", cwd=self.cwd, moon=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(template.name, result.stderr)
        self.assertFalse((self.cwd / "another").exists())

    def test_original_option_order_and_benchmark_loader(self):
        result = python(self.sdk / CLI, "--template", "counter", "new", "another", cwd=self.cwd)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.cwd / "another/app/moon.pkg").is_file())
        result = subprocess.run(
            [sys.executable, "-B", "-c",
             ("from bench.mac_logviewer import load_nativebit; from pathlib import Path; "
             "assert 'counter' in load_nativebit(Path.cwd()).TEMPLATES")],
            cwd=self.sdk, capture_output=True, check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_locked_commands_require_pin_before_writing(self):
        out = self.cwd / "Web 输出"
        before = snapshot(self.project)
        commands = {
            "doctor": (),
            "check": (),
            "probe": (),
            "run": ("--target", "web"),
            "dev": ("--target", "web", "--poll-interval", "0.1", "--debounce", "0.1"),
            "package": ("--target", "web", "--out-dir", out),
        }
        for command, args in commands.items():
            with self.subTest(command=command):
                self.invoke(command, "--locked", *args, error=LOCK)
                self.assertEqual(snapshot(self.project), before)
                self.assertFalse(out.exists())

        self.invoke("pin", sdk=ROOT, error="checkout")
        self.assertEqual(snapshot(self.project), before)
        self.invoke("pin")
        pinned = snapshot(self.project)
        self.invoke("check", "--locked", sdk=ROOT, error="checkout")
        self.assertEqual(snapshot(self.project), pinned)

    def test_invalid_lock_is_preserved_and_valid_lock_can_be_updated(self):
        self.lock.write_bytes(b'{"format": 2}')
        before = snapshot(self.project)
        self.invoke("pin", error=LOCK)
        self.invoke("check", "--locked", error=LOCK)
        self.assertEqual(snapshot(self.project), before)

        self.lock.unlink()
        self.invoke("pin")
        first = self.lock.read_bytes()
        update_sdk_file(self.sdk, "notes.txt", b"new snapshot")
        self.invoke("pin")
        self.assertNotEqual(self.lock.read_bytes(), first)
        self.invoke("doctor", "--locked", moon=True)

    def test_locked_check_rejects_modified_missing_and_extra_sdk_files(self):
        self.invoke("pin")
        before = snapshot(self.project)
        for change in ("modified", "missing", "extra"):
            with self.subTest(change=change):
                sdk = self.unpack(change)
                path = sdk / ("extra.mbt" if change == "extra" else "packages/nativebit/task/task_slot.mbt")
                if change == "missing":
                    path.unlink()
                else:
                    path.write_bytes(b"// unexpected SDK source\n")
                if change != "extra":
                    self.invoke("doctor", sdk=sdk, error=path.name)
                    self.invoke("pin", sdk=sdk, error=path.name)
                self.invoke("check", "--locked", sdk=sdk, error=path.name)
                self.assertEqual(snapshot(self.project), before)

    def test_check_allows_unpinned_and_warns_on_a_different_snapshot(self):
        self.invoke("check", moon=True)
        self.assertFalse(self.lock.exists())
        self.invoke("pin")
        pin = self.lock.read_bytes()
        self.invoke("check", "--locked", moon=True)

        other = self.unpack("Other SDK 快照")
        update_sdk_file(other, "snapshot.txt", b"another SDK with the same version\n")
        before = snapshot(self.project)
        self.invoke("check", "--locked", sdk=other, error=LOCK)
        self.assertEqual(snapshot(self.project), before)
        output = self.invoke("check", sdk=other, moon=True)
        self.assertIn("warning", output)
        self.assertIn(LOCK, output)
        self.assertEqual(self.lock.read_bytes(), pin)


if __name__ == "__main__":
    unittest.main()

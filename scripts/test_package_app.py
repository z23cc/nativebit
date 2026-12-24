"""Check external NativeBit app packages without launching an app."""

import os
import json
import plistlib
import runpy
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch

import nativebit
import package_app

CLI = Path(__file__).resolve().with_name("package_app.py")
MODULE = "outside/counter"
DESKTOP_BINARY = b"compiled desktop app"


class PackageAppTests(unittest.TestCase):
    def test_full_page_wheel_boundary(self):
        for name in nativebit.TEMPLATES:
            page = nativebit.template_files(name)[Path("web/index.html")]
            self.assertIn(b"html,body { overscroll-behavior:none }", page, name)

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.project = self.root / "外部 Counter project"
        self.output = self.root / "release files"
        with redirect_stdout(StringIO()):
            nativebit.new(self.project, "counter")
        (self.project / "private.txt").write_text("user notes", encoding="utf-8")
        (self.project / "web" / "private.mjs").write_text(
            "// private", encoding="utf-8"
        )

    def args(self, target):
        return ["--target", target, "--out-dir", str(self.output)]

    def invoke_mocked(self, *args, host="darwin", build=None, ok=True):
        output = StringIO()
        with (
            patch.object(sys, "argv", [str(CLI), str(self.project), *args]),
            patch.object(sys, "platform", host),
            patch.object(
                subprocess, "run", return_value=subprocess.CompletedProcess([], 0)
            ),
            patch.object(nativebit, "build_app", side_effect=build) as build_app,
            redirect_stdout(output),
            redirect_stderr(output),
            self.assertRaises(SystemExit) as exit_status,
        ):
            runpy.run_path(str(CLI), run_name="__main__")
        if ok:
            self.assertIn(exit_status.exception.code, (None, 0), output.getvalue())
        else:
            self.assertNotIn(exit_status.exception.code, (None, 0), output.getvalue())
        return build_app

    def run_checked(self, *command, cwd):
        result = subprocess.run(
            command,
            cwd=cwd,
            env={**os.environ, "PYTHONUTF8": "1"},
            check=False,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=180,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def package(self, target):
        self.run_checked(
            sys.executable,
            "-B",
            str(CLI),
            self.project.name,
            "--target",
            target,
            "--out-dir",
            self.output.name,
            cwd=self.root,
        )

    def assert_layout(self, *names):
        files = {Path(name) for name in names}
        directories = {
            parent for path in files for parent in path.parents if parent != Path(".")
        }
        self.assertTrue(self.output.is_dir())
        self.assertFalse(self.output.is_symlink())
        entries = {
            entry.relative_to(self.output): stat.S_IFMT(entry.lstat().st_mode)
            for entry in self.output.rglob("*")
        }
        self.assertEqual(
            entries,
            {
                **dict.fromkeys(files, stat.S_IFREG),
                **dict.fromkeys(directories, stat.S_IFDIR),
            },
        )

    def assert_no_output(self):
        self.assertFalse(os.path.lexists(self.output))

    def test_requires_explicit_target_and_output(self):
        for args in (
            ("--out-dir", str(self.output)),
            ("--target", "web"),
            self.args("ios"),
        ):
            with self.subTest(args=args):
                self.invoke_mocked(*args, ok=False).assert_not_called()
                self.assert_no_output()

    def test_rejects_missing_or_unsupported_format_before_build(self):
        marker = self.project / "nativebit.json"
        marker.unlink()
        self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
        self.assert_no_output()
        marker.write_text('{"format": 2}', encoding="utf-8")
        self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
        self.assert_no_output()

    def test_desktop_targets_require_matching_hosts(self):
        for target, host in (("macos", "win32"), ("windows", "darwin")):
            with self.subTest(target=target, host=host):
                self.invoke_mocked(
                    *self.args(target), host=host, ok=False
                ).assert_not_called()
                self.assert_no_output()

    def test_preserves_existing_output_directory_without_building(self):
        self.output.mkdir()
        self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
        self.assertEqual(list(self.output.iterdir()), [])

        notes = self.output / "notes.txt"
        notes.write_bytes(b"existing user data")
        self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
        self.assertEqual(list(self.output.iterdir()), [notes])
        self.assertEqual(notes.read_bytes(), b"existing user data")

    def test_preserves_existing_output_file_without_building(self):
        self.output.write_bytes(b"existing user data")
        self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
        self.assertEqual(self.output.read_bytes(), b"existing user data")

    def test_preserves_dangling_output_symlink_without_building(self):
        missing = self.root / "missing directory"
        try:
            self.output.symlink_to(missing.name, target_is_directory=True)
        except OSError as error:
            if sys.platform == "win32" and error.winerror == 1314:
                self.skipTest("Windows did not grant symlink creation permission")
            raise

        self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
        self.assertEqual(self.output.readlink(), Path(missing.name))
        self.assertFalse(missing.exists())

    def test_build_failure_leaves_no_output(self):
        for target, host, command in (
            ("web", "darwin", ["moon", "build"]),
            (
                "windows",
                "win32",
                [sys.executable, "build_windows_host.py", "--build-only"],
            ),
        ):
            with self.subTest(target=target):
                error = subprocess.CalledProcessError(1, command)
                self.invoke_mocked(
                    *self.args(target),
                    host=host,
                    build=error,
                    ok=False,
                ).assert_called_once()
                self.assert_no_output()

    def test_packaging_failure_leaves_no_output(self):
        def build(work, project, module, target, *, release):
            self.assertEqual((project, module, target), (self.project, MODULE, "web"))
            self.assertIs(release, True)
            (project / "web" / "app.mjs").unlink()
            wasm = work / "built.wasm"
            wasm.write_bytes(b"compiled wasm")
            return wasm

        self.invoke_mocked(
            *self.args("web"), build=build, ok=False
        ).assert_called_once()
        self.assert_no_output()

    def test_folder_associations(self):
        marker = self.project / "nativebit.json"
        def config(folders):
            marker.write_text(json.dumps({"format": 1, "launch": {"folders": folders}}))
            return nativebit.launch_config(self.project)
        with self.assertRaisesRegex(ValueError, "folders"):
            config("false")
        launch = config(True)
        key = launch["app"]["identifier"]
        info = self.output / "counter.app/Contents/Info.plist"
        (info.parent / "MacOS").mkdir(parents=True)
        (info.parent / "MacOS/counter").touch()
        info.write_bytes(plistlib.dumps({}))
        package_app.stage_launch(self.output, "macos", "counter", launch)
        self.assertEqual(plistlib.loads(info.read_bytes())["CFBundleDocumentTypes"][0]["LSItemContentTypes"], ["public.folder"])
        package_app.stage_launch(self.output, "windows", "counter", launch)
        reg = (self.output / "associations.reg").read_text(encoding="utf-16")
        self.assertIn(fr"Directory\shell\{key}\command", reg)
        self.assertIn("--nb-file", reg)
        package_app.linux_entries(self.output, "counter", launch)
        self.assertIn("MimeType=inode/directory;", (self.output / f"{key}-file.desktop").read_text())

    @unittest.skipUnless(sys.platform == "darwin", "Apple signing tools")
    def test_linked_camera_needs_reason_and_entitlement(self):
        marker = self.project / "nativebit.json"
        for value in ("", " ", "a\0b", False, None, "a" * 321):
            marker.write_text(json.dumps({"format": 1, "app": {"camera": value}}))
            with self.assertRaises(ValueError):
                nativebit.launch_config(self.project)
        marker.write_text(json.dumps({"format": 1, "app": {"camera": "Video chat"}}))
        fixture = self.root / "camera"
        subprocess.run(["/usr/bin/clang", "-x", "c", "-", "-o", fixture], check=True,
                       input=b'__attribute__((used,section("__DATA,__nbcamera"))) const char c=1; int main(void){return 0;}')
        config = nativebit.launch_config(self.project)
        self.output.mkdir()
        package_app.stage_macos(self.output, fixture, "counter", config["app"])
        with self.assertRaisesRegex(ValueError, "app.camera"):
            package_app.stage_launch(self.output, "macos", "counter", {})
        package_app.stage_launch(self.output, "macos", "counter", config)
        bundle = self.output / "counter.app"
        self.assertEqual(plistlib.loads((bundle/"Contents/Info.plist").read_bytes())["NSCameraUsageDescription"], "Video chat")
        package_app.strip_and_sign(bundle/"Contents/MacOS/counter", bundle)
        grants = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", bundle])
        self.assertTrue(plistlib.loads(grants)["com.apple.security.device.camera"])

    def test_recording_requires_a_reason(self):
        marker = self.project / "nativebit.json"
        for value in ("", " ", "a\0b", False, None, "a" * 321):
            marker.write_text(json.dumps({"format": 1, "app": {"microphone": value}}))
            with self.assertRaises(ValueError):
                nativebit.launch_config(self.project)
        marker.write_text(json.dumps({"format": 1, "app": {"microphone": "Record a memo"}}))
        self.invoke_mocked(*self.args("macos"), build=self.desktop_build("macos"))
        plist = self.output / "counter.app/Contents/Info.plist"
        self.assertEqual(plistlib.loads(plist.read_bytes())["NSMicrophoneUsageDescription"], "Record a memo")

    @unittest.skipUnless(sys.platform == "darwin", "Apple signing tools")
    def test_audio_input_entitlement_only_with_usage_description(self):
        fixture = self.root / "stub"
        subprocess.run(["/usr/bin/clang", "-x", "c", "-", "-o", fixture], check=True,
                       input=b"int main(void) { return 0; }")
        for enabled in (False, True):
            pkg = self.output / str(enabled)
            pkg.mkdir(parents=True)
            info = nativebit.launch_config(self.project)["app"]
            package_app.stage_macos(pkg, fixture, "counter", info)
            bundle = pkg / "counter.app"
            binary = bundle / "Contents/MacOS/counter"
            binary.chmod(0o755)
            if enabled:
                package_app.stage_launch(pkg, "macos", "counter", {"microphone": "Record a memo"})
            package_app.strip_and_sign(binary, bundle)
            data = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", bundle])
            entitlements = plistlib.loads(data) if data else {}
            self.assertEqual(entitlements.get("com.apple.security.device.audio-input", False), enabled)

    def test_linux_entries(self):
        from xml.etree import ElementTree as xml
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp)
            package_app.linux_entries(dest, "counter", {
                "app": {"identifier": "org.notes", "name": "A & B"},
                "schemes": ["web+notes"], "types": [{"mime": "text/x-note", "name": "A & B",
                                                        "extensions": ["note", "note2"]}]})
            self.assertIn("Exec=counter\n", (dest / "org.notes.desktop").read_text())
            for flag, pattern, mime in [("url", "%u", "x-scheme-handler/web+notes"),
                                        ("file", "%U", "text/x-note")]:
                entry = (dest / f"org.notes-{flag}.desktop").read_text()
                option = "files" if flag == "file" else flag
                self.assertIn(f"Exec=counter --nb-{option} {pattern}\nMimeType={mime};", entry)
            doc = xml.parse(dest / "org.notes.xml")
            self.assertEqual([n.get("pattern") for n in doc.findall(".//{*}glob")], ["*.note", "*.note2"])

    def test_app_metadata_for_package_and_development(self):
        default = nativebit.launch_config(self.project)["app"]
        self.assertEqual(default["name"], "counter")
        self.assertEqual(default["version"], "0.1.0")
        app = {"accessory": True, "name": "笔记 & Notes", "identifier": "org.notes", "build": "42"}
        marker = self.project / "nativebit.json"
        marker.write_text(json.dumps({"format": 1, "app": app}), encoding="utf-8")
        self.invoke_mocked(*self.args("macos"), build=self.desktop_build("macos"))
        base = self.output / "counter.app/Contents"
        plist = plistlib.loads((base / "Info.plist").read_bytes())
        self.assertTrue(plist["LSUIElement"])
        self.assertEqual(plist["CFBundleVersion"], "42")
        self.assertEqual(plist["CFBundleIdentifier"], "org.notes")
        self.assertEqual(plist["CFBundleName"], "笔记 & Notes")
        self.assertEqual((base / "Resources/nativebit.info").read_bytes().decode("utf-16-le").split("\0"),
                         ["笔记 & Notes", "0.1.0", "42", "org.notes"])
        for key, bad in (("identifier", "bad id"), ("name", "a\0b"), ("build", "1/2"), ("accessory", "yes")):
            marker.write_text(json.dumps({"format": 1, "app": {key: bad}}), encoding="utf-8")
            with self.assertRaises(ValueError):
                nativebit.launch_config(self.project)

    def test_launch_metadata_and_no_registration(self):
        marker = self.project / "nativebit.json"
        config = {"schemes": ["web+notes", "notes"], "types": [
            {"name": "Note", "extensions": ["note", "nt"], "mime": "application/x-note"}]}
        marker.write_text(json.dumps({"format": 1, "launch": config}), encoding="utf-8")
        binary = self.root / "binary"
        binary.write_bytes(b"not executable")
        (self.project / "web/app.mjs").write_text('import "./js/launch.mjs"', encoding="utf-8")
        def build(*args, **kwargs):
            return binary
        for target, host in [("windows", "win32"), ("web", "darwin"), ("macos", "darwin")]:
            self.output = self.root / ("output " + target)
            self.invoke_mocked(*self.args(target), host=host, build=build)
        plist = plistlib.loads((self.output / "counter.app/Contents/Info.plist").read_bytes())
        self.assertEqual(plist["CFBundleURLTypes"][0]["CFBundleURLSchemes"], config["schemes"])
        self.assertEqual(plist["UTImportedTypeDeclarations"][0]["UTTypeTagSpecification"]
                         ["public.filename-extension"], ["note", "nt"])
        reg = (self.root / "output windows/associations.reg").read_text(encoding="utf-16")
        self.assertIn(r"HKEY_CURRENT_USER\Software\Classes\web+notes", reg)
        self.assertIn(r"\.nt\OpenWithProgids", reg)
        self.assertIn(r'counter.exe\" --nb-url \"%1\"', reg)
        self.assertIn(r'counter.exe\" --nb-file \"%1\"', reg)
        site = self.root / "output web"
        manifest = json.loads((site / "app.webmanifest").read_text(encoding="utf-8"))
        self.assertEqual(manifest["protocol_handlers"], [{"protocol":"web+notes","url":"./index.html?nb-url=%s"}])
        self.assertEqual(manifest["file_handlers"][0]["accept"], {"application/x-note":[".note", ".nt"]})
        page = (site / "index.html").read_text(encoding="utf-8")
        self.assertIn("app.webmanifest", page)
        self.assertIn('<meta name="nativebit-app" content="[&quot;counter&quot;, &quot;0.1.0&quot;', page)

    def test_launch_rejects_injection_and_duplicate_declarations(self):
        for config in [{"schemes":["file"]}, {"schemes":["a]\n[bad"]}, {"schemes":["a1","a1"]},
                       {"types":[{"name":"foo","extensions":["foo\""],"mime":"text/plain"}]}]:
            (self.project / "nativebit.json").write_text(json.dumps({"format":1,"launch":config}), encoding="utf-8")
            self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
            self.assert_no_output()

    def test_page_metadata_is_written_and_escaped(self):
        (self.project / "web" / "cover.png").write_bytes(b"png")
        page = {"description": 'A "quoted" </script> app', "image": "cover.png",
                "language": "zh-Hans", "url": "https://example.com/app"}
        (self.project / "nativebit.json").write_text(
            json.dumps({"format": 1, "page": page}), encoding="utf-8")
        binary = self.root / "binary"
        binary.write_bytes(b"not executable")
        self.invoke_mocked(*self.args("web"), build=lambda *a, **k: binary)
        staged = (self.output / "index.html").read_text(encoding="utf-8")
        self.assertIn('<html lang="zh-Hans">', staged)
        self.assertIn("A &quot;quoted&quot; &lt;/script&gt; app", staged)
        self.assertNotIn('content="A "quoted"', staged)
        self.assertIn('<meta property="og:image" content="https://example.com/app/cover.png">', staged)
        self.assertIn('<meta property="og:url" content="https://example.com/app">', staged)
        self.assertEqual((self.output / "cover.png").read_bytes(), b"png")
        self.assertIn('<meta name="twitter:card" content="summary_large_image">', staged)
        self.assertIn('<meta property="og:title" content="NativeBit Counter">', staged)

    def test_page_rejects_hostile_values(self):
        (self.project / "web" / "cover.png").write_bytes(b"png")
        for page in [{"description": "line\nbreak"}, {"description": "x" * 321},
                     {"image": "http://example.com/x.png"}, {"image": "missing.png"},
                     {"image": "cover.png"}, {"language": "x"}, {"url": "https://exa mple.com"},
                     {"url": 'https://example.com/"'}, {"unknown": 1}]:
            (self.project / "nativebit.json").write_text(
                json.dumps({"format": 1, "page": page}), encoding="utf-8")
            self.invoke_mocked(*self.args("web"), ok=False).assert_not_called()
            self.assert_no_output()

    def test_page_backslash_and_title_entities(self):
        index = self.project / "web" / "index.html"
        index.write_text(index.read_text(encoding="utf-8").replace(
            "NativeBit Counter", "A &amp; B"), encoding="utf-8")
        page = {"description": r"back \1 and \g<0> slash"}
        (self.project / "nativebit.json").write_text(
            json.dumps({"format": 1, "page": page}), encoding="utf-8")
        binary = self.root / "binary"
        binary.write_bytes(b"not executable")
        self.invoke_mocked(*self.args("web"), build=lambda *a, **k: binary)
        staged = (self.output / "index.html").read_text(encoding="utf-8")
        self.assertIn(r'content="back \1 and \g&lt;0&gt; slash"', staged)
        self.assertIn('<meta property="og:title" content="A &amp; B">', staged)
        self.assertNotIn("amp;amp;", staged)

    def test_no_page_leaves_index_byte_identical(self):
        binary = self.root / "binary"
        binary.write_bytes(b"not executable")
        self.invoke_mocked(*self.args("web"), build=lambda *a, **k: binary)
        staged = (self.output / "index.html").read_bytes()
        source = (self.project / "web" / "index.html").read_bytes()
        self.assertEqual(staged, source)

    def test_notify_stages_launch_and_root_worker_only_on_import(self):
        wasm = self.root / "built.wasm"
        wasm.write_bytes(b"wasm")
        (self.project / "web/app.mjs").write_text('import "./js/notify.mjs";', encoding="utf-8")
        nativebit.stage_web(self.output, self.project, wasm)
        self.assertTrue((self.output / "js/launch.mjs").is_file())
        self.assertTrue((self.output / "notify-worker.mjs").is_file())
        self.assertFalse((self.output / "js/indicators.mjs").exists())

    def test_web_adapters_are_staged_only_when_imported(self):
        wasm = self.root / "built.wasm"
        wasm.write_bytes(b"\x00asm")
        entry = self.project / "web/app.mjs"
        web = nativebit.SDK / "platform/web"
        adapters = {path.name for path in web.glob("*.mjs")} - {"notify.mjs", "notify-worker.mjs"}
        self.assertIn("http_client.mjs", adapters)
        for name in sorted(adapters):
            with self.subTest(adapter=name):
                output = self.root / f"site {name}"
                entry.write_text(f'import {{ connect }} from "./js/{name}";\n', encoding="utf-8")
                nativebit.stage_web(output, self.project, wasm)
                self.assertEqual(
                    (output / "js" / name).read_bytes(),
                    (web / name).read_bytes(),
                )
                staged = {path.name for path in (output / "js").iterdir()}
                # Files and stored values share the folder name of an app in the browser's file system.
                with_it = {
                    "files.mjs": {"store.mjs"},
                    "web_images.mjs": {"host_views.mjs"},
                    "web_page.mjs": {"host_views.mjs"},
                }.get(name, set())
                self.assertEqual(staged & adapters, {name} | with_it)
        entry.write_text('import "./js/not_there.mjs";', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "missing Web asset"):
            nativebit.stage_web(self.root / "site missing", self.project, wasm)

    def test_explorer_requires_web_files_module(self):
        explorer = self.root / "Explorer"
        with redirect_stdout(StringIO()):
            nativebit.new(explorer, "explorer")
        (explorer / "web/files.mjs").unlink()
        wasm = self.root / "built.wasm"
        wasm.write_bytes(b"\x00asm\x01\x00\x00\x00")

        with (
            patch.object(
                subprocess, "run", return_value=subprocess.CompletedProcess([], 0)
            ),
            patch.object(nativebit, "build_app", return_value=wasm),
            self.assertRaisesRegex((OSError, ValueError), r"missing web/files\.mjs"),
        ):
            package_app.package(explorer, "web", self.output)
        self.assert_no_output()

    def test_explorer_requires_worker_only_when_referenced(self):
        explorer = self.root / "Explorer"
        with redirect_stdout(StringIO()):
            nativebit.new(explorer, "explorer")
        web = explorer / "web"
        (web / "files-worker.mjs").unlink(missing_ok=True)
        wasm = self.root / "built.wasm"
        wasm.write_bytes(b"\x00asm\x01\x00\x00\x00")
        build = explorer / "_build"
        build.mkdir()
        worker_reference = 'new Worker(new URL("./files-worker.mjs", import.meta.url));\n'

        with (
            patch.object(
                subprocess, "run", return_value=subprocess.CompletedProcess([], 0)
            ),
            patch.object(nativebit, "build_app", return_value=wasm),
        ):
            for importer in (None, "app.mjs", "files.mjs", "bare-url", "legacy-comment"):
                with self.subTest(importer=importer):
                    for name, content in (
                        ("app.mjs", 'import "./files.mjs";\n'),
                        ("files.mjs", "export {};\n"),
                    ):
                        if name == importer:
                            content += worker_reference
                        if name == "app.mjs" and importer == "bare-url":
                            content += worker_reference.replace("./files-worker", "files-worker")
                        if name == "files.mjs" and importer == "legacy-comment":
                            content += "// No ./files-worker.mjs needed in this FileReader build.\n"
                        (web / name).write_text(content, encoding="utf-8")
                    self.output = self.root / f"site-{importer}"
                    if importer in (None, "legacy-comment"):
                        package_app.package(explorer, "web", self.output)
                        self.assertEqual(
                            (self.output / "files.mjs").read_bytes(),
                            (web / "files.mjs").read_bytes(),
                        )
                        self.assertFalse((self.output / "files-worker.mjs").exists())
                    else:
                        with self.assertRaisesRegex(
                            (OSError, ValueError), r"web[/\\]files-worker\.mjs"
                        ):
                            package_app.package(explorer, "web", self.output)
                        self.assert_no_output()
                        self.assertEqual(list(build.iterdir()), [])

    def desktop_build(self, expected_target):
        def build(work, project, module, target, *, release):
            self.assertEqual(
                (project, module, target), (self.project, MODULE, expected_target)
            )
            self.assertIs(release, True)
            binary = work / "platform_entry.exe"
            binary.write_bytes(DESKTOP_BINARY)
            binary.chmod(0o755)
            (work / "generated.c").write_text("// compiler output", encoding="utf-8")
            (work / "temporary.pdb").write_bytes(b"debug symbols")
            return binary

        return build

    def test_macos_packages_executable_and_plist(self):
        self.invoke_mocked(
            *self.args("macos"),
            build=self.desktop_build("macos"),
        ).assert_called_once()
        executable = "counter.app/Contents/MacOS/counter"
        info = "counter.app/Contents/Info.plist"
        self.assert_layout(executable, info, "counter.app/Contents/Resources/nativebit.info", "symbols/counter")
        self.assertEqual((self.output / "symbols/counter").read_bytes(), DESKTOP_BINARY)
        self.assertEqual((self.output / executable).read_bytes(), DESKTOP_BINARY)
        if os.name != "nt":
            self.assertTrue(os.access(self.output / executable, os.X_OK))
        plist = plistlib.loads((self.output / info).read_bytes())
        self.assertEqual(plist["CFBundleExecutable"], "counter")
        self.assertNotIn("LSUIElement", plist)
        self.assertNotIn("NSMicrophoneUsageDescription", plist)
        self.assertEqual(plist["CFBundlePackageType"], "APPL")

    @unittest.skipUnless(sys.platform == "darwin", "requires macOS and Xcode tools")
    def test_macos_packaged_counter_symbols_resolve_a_local_function(self):
        self.package("macos")
        bundle = self.output / "counter.app"
        shipped = bundle / "Contents/MacOS/counter"
        symbols = self.output / "symbols/counter"

        def run(*args):
            return self.run_checked(*args, cwd=self.root)

        run("codesign", "--verify", "--strict", bundle)
        self.assertLess(shipped.stat().st_size, symbols.stat().st_size)
        self.assertEqual(run("/usr/bin/dwarfdump", "--uuid", shipped).split()[1],
                         run("/usr/bin/dwarfdump", "--uuid", symbols).split()[1])
        base = run("otool", "-l", shipped).split("segname __TEXT", 1)[1].split()[1]
        locals_ = [line.split() for line in run("/usr/bin/nm", "-n", symbols).splitlines()
                   if " t _" in line]
        address, _, name = locals_[0]
        self.assertNotIn(" t " + name + "\n", run("/usr/bin/nm", "-n", shipped))
        self.assertIn(name[1:], run("atos", "-o", symbols, "-l", base, "0x" + address))

    def test_windows_packages_executable_and_app_info(
        self,
    ):
        self.invoke_mocked(
            *self.args("windows"),
            host="win32",
            build=self.desktop_build("windows"),
        ).assert_called_once()
        self.assert_layout("counter.exe", "nativebit.info")
        self.assertEqual((self.output / "counter.exe").read_bytes(), DESKTOP_BINARY)

    @unittest.skipUnless(sys.platform == "win32", "WARP smoke test requires Windows")
    def test_windows_packaged_counter_passes_warp_smoke(self):
        arch = os.environ.get("VSCMD_ARG_TGT_ARCH") or os.environ.get("Platform", "")
        if (
            arch.lower() != "x64"
            or not all(
                shutil.which(tool) for tool in ("cl.exe", "lib.exe", "link.exe", "moon")
            )
            or not os.environ.get("WindowsSdkDir")
            or not os.environ.get("WindowsSDKVersion")
        ):
            self.skipTest(
                "requires MoonBit and an x64 MSVC developer shell with the Windows SDK"
            )
        self.package("windows")
        output = self.run_checked(
            str(self.output / "counter.exe"), "--smoke", cwd=self.output
        )
        self.assertIn("NATIVEBIT_SMOKE_OK warp=true count=1", output)

    @unittest.skipUnless(shutil.which("moon"), "requires MoonBit CLI")
    def test_web_packages_only_the_standalone_site(self):
        self.package("web")
        copies = {
            "index.html": self.project / "web" / "index.html",
            "app.mjs": self.project / "web" / "app.mjs",
            "js/store.mjs": nativebit.SDK / "platform/web/store.mjs",
            "js/page_input.mjs": nativebit.SDK / "platform/web/page_input.mjs",
        }
        web_js = nativebit.SDK / "platform/web/js"
        copies.update(
            {f"js/{source.name}": source for source in web_js.glob("nb_*.mjs")}
        )
        self.assertIn("js/nb_web_host.mjs", copies)
        self.assert_layout(*copies, "web.wasm")
        for name, source in copies.items():
            with self.subTest(name=name):
                self.assertEqual((self.output / name).read_bytes(), source.read_bytes())
        wasm = (self.output / "web.wasm").read_bytes()
        self.assertEqual(wasm[:8], b"\x00asm\x01\x00\x00\x00")
        self.assertGreater(len(wasm), 8)


if __name__ == "__main__":
    unittest.main()

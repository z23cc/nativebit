"""Exercise the SDK CLI from a separate consumer directory."""

import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import suppress
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import urlopen

CLI = Path(__file__).resolve().with_name("nativebit.py")
WORKSPACE = b"members = []\n\n"
PROBE_OK = "NATIVEBIT_PROBE_OK"


def stop_web_process(process):
    if process.poll() is None:
        with suppress(ProcessLookupError):
            os.killpg(process.pid, signal.SIGINT)
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            with suppress(ProcessLookupError):
                os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=5)
            raise


class NativeBitTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.cwd = Path(directory.name) / "外部 工作目录"
        self.cwd.mkdir()
        self.project = self.cwd / "Counter 示例"

    def invoke(self, command, *args, ok=True):
        workspace = self.project / "moon.work"
        result = subprocess.run(
            [sys.executable, str(CLI), command, self.project.name, *args],
            cwd=self.cwd,
            env={**os.environ, "PYTHONUTF8": "1"},
            check=False,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=180,
        )
        output = result.stdout + result.stderr
        if command != "new":
            self.assertTrue(workspace.is_file(), output)
            self.assertEqual(workspace.read_bytes(), WORKSPACE)
        if ok:
            self.assertEqual(result.returncode, 0, output)
        else:
            self.assertNotEqual(result.returncode, 0, output)
        return result

    def new_project(self, *args):
        self.invoke("new", *args)
        self.assertFalse((self.project / "moon.work").exists())
        (self.project / "moon.work").write_bytes(WORKSPACE)

    def require_native_toolchain(self):
        if sys.platform == "win32":
            cl = shutil.which("cl.exe")
            arch = os.environ.get("VSCMD_ARG_TGT_ARCH") or (Path(cl).parent.name if cl else "")
            if not cl or arch.lower() not in {"x64", "amd64"}:
                self.skipTest("requires x64 MSVC cl.exe (run in an x64 developer shell)")

    def test_new_and_check_from_external_directory(self):
        self.new_project()
        for pattern in ("moon.pkg", "*.mbt"):
            for path in self.project.rglob(pattern):
                source = path.read_text(encoding="utf-8")
                self.assertNotIn("z23cc/nativebit/element", source, path)
                self.assertNotIn("@element", source, path)
        module = (self.project / "moon.mod").read_text(encoding="utf-8")
        self.assertRegex(module, r'(?m)^\s*name\s*=\s*"outside/counter"\s*$')
        subprocess.run(
            [
                sys.executable,
                CLI.with_name("check_core_semantic_purity.py"),
                "--app",
                self.project / "app",
            ],
            cwd=self.cwd,
            check=True,
        )
        interface = self.project / "app" / "pkg.generated.mbti"
        interface.write_bytes(b"// existing interface\n")
        for entry in ("macos/main.mbt", "windows/main.mbt", "web/main.mbt"):
            source = (self.project / entry).read_text(encoding="utf-8")
            self.assertNotRegex(source, r"\bnbax_v[234]\s*=\s*true\b", entry)
        self.invoke("check")
        self.assertEqual(interface.read_bytes(), b"// existing interface\n")

    def test_new_and_check_gallery(self):
        self.project = self.cwd / "Gallery 示例"
        self.new_project("--template", "gallery")
        files = {
            path.relative_to(self.project) for path in self.project.rglob("*") if path.is_file()
        }
        required = {
            Path("app/moon.pkg"),
            Path("app/gallery.mbt"),
            Path("moon.mod"),
            Path("nativebit.json"),
            Path("macos/main.mbt"),
            Path("macos/moon.pkg"),
            Path("macos/probe.mbt"),
            Path("windows/main.mbt"),
            Path("windows/moon.pkg"),
            Path("windows/probe.mbt"),
            Path("web/app.mjs"),
            Path("web/index.html"),
            Path("web/main.mbt"),
            Path("web/moon.pkg"),
        }
        self.assertEqual(required - files, set())
        # app/ is the SDK's Gallery package verbatim, its whitebox tests included.
        sdk_app = CLI.parents[1] / "examples" / "gallery_app"
        self.assertEqual(
            {path.name for path in (self.project / "app").iterdir()},
            {path.name for path in sdk_app.iterdir() if path.suffix != ".mbti"},
        )
        self.assertTrue(any((self.project / "app").glob("*_wbtest.mbt")))
        self.assertFalse(any(path.suffix == ".mbti" for path in files))
        module = (self.project / "moon.mod").read_text(encoding="utf-8")
        self.assertRegex(module, r'(?m)^\s*name\s*=\s*"outside/gallery"\s*$')
        for path in sorted(files):
            self.assertNotIn(b"@@NB_", (self.project / path).read_bytes(), str(path))
        for pattern in ("moon.pkg", "*.mbt"):
            for path in self.project.rglob(pattern):
                source = path.read_text(encoding="utf-8")
                self.assertNotIn("z23cc/nativebit/element", source, path)
                self.assertNotIn("z23cc/nativebit/examples", source, path)
                self.assertNotIn("@element", source, path)
        for entry, platform in (("macos", "macos"), ("windows", "windows"), ("web", "web")):
            source = (self.project / entry / "main.mbt").read_text(encoding="utf-8")
            self.assertIn(f'@app.Gallery::load(platform="{platform}")', source, entry)
            self.assertNotRegex(source, r"\bnbax_v\d\s*=", entry)
        subprocess.run(
            [
                sys.executable,
                CLI.with_name("check_core_semantic_purity.py"),
                "--app",
                self.project / "app",
            ],
            cwd=self.cwd,
            check=True,
        )

        self.invoke("check")

    def test_new_and_check_logviewer(self):
        self.project = self.cwd / "LogViewer 示例"
        self.new_project("--template", "logviewer")
        module = (self.project / "moon.mod").read_text(encoding="utf-8")
        self.assertRegex(module, r'(?m)^\s*name\s*=\s*"outside/logviewer"\s*$')
        for pattern in ("moon.pkg", "*.mbt"):
            for path in self.project.rglob(pattern):
                source = path.read_text(encoding="utf-8")
                self.assertNotIn("z23cc/nativebit/element", source, path)
                self.assertNotIn("@element", source, path)
        subprocess.run(
            [
                sys.executable,
                CLI.with_name("check_core_semantic_purity.py"),
                "--app",
                self.project / "app",
            ],
            cwd=self.cwd,
            check=True,
        )
        self.assertTrue(any((self.project / "app").glob("*_wbtest.mbt")))

        # The app owns its command queue; every entry loads it and runs it on Signal.
        for entry, run in (
            ("macos/main.mbt", r"@mac\.run_signal\s*\("),
            ("windows/main.mbt", r"@win_signal\.run_signal\s*\("),
            ("web/main.mbt", r"@host\.SignalWebEntry\[@app\.LogViewer\]"),
        ):
            source = (self.project / entry).read_text(encoding="utf-8")
            self.assertNotRegex(source, r"\bnbax_v[234]\s*=\s*true\b", entry)
            self.assertIn("@app.LogViewer::load(", source, entry)
            self.assertRegex(source, run, entry)
        commands = (self.project / "web" / "commands.mbt").read_text(encoding="utf-8")
        self.assertIn('#export_name("nb_wb_finish_copy")', commands)
        self.assertIn("driver.finish_copy(", commands)

        self.invoke("check")

    def test_template_argument_validation(self):
        result = self.invoke("new", "--template", "unknown", ok=False)
        self.assertEqual(result.returncode, 2)
        self.assertRegex(result.stderr, r"--template: invalid choice: 'unknown'")
        self.assertFalse(self.project.exists())

        self.project.mkdir()
        (self.project / "moon.work").write_bytes(WORKSPACE)
        for command in ("check", "probe", "run"):
            with self.subTest(command=command):
                result = self.invoke(command, "--template", "gallery", ok=False)
                self.assertEqual(result.returncode, 2)
                self.assertIn("--template is only available with new", result.stderr)

    def test_new_preserves_existing_directory(self):
        self.project.mkdir()
        original = self.project / "original.txt"
        original.write_bytes(b"consumer data")

        self.invoke("new", ok=False)

        self.assertEqual(list(self.project.iterdir()), [original])
        self.assertEqual(original.read_bytes(), b"consumer data")

    def test_new_preserves_dangling_directory_symlink(self):
        target = self.cwd / "missing target"
        try:
            self.project.symlink_to(target.name, target_is_directory=True)
        except OSError as error:
            if sys.platform == "win32" and error.winerror == 1314:
                self.skipTest("Windows did not grant symlink creation permission")
            raise

        self.invoke("new", ok=False)

        self.assertTrue(self.project.is_symlink())
        self.assertEqual(self.project.readlink(), Path(target.name))
        self.assertFalse(target.exists())

    def test_check_rejects_wrong_sdk_version(self):
        self.new_project()
        manifest = self.project / "moon.mod"
        source, replacements = re.subn(
            r'("z23cc/nativebit@\d+\.\d+\.)(\d+)(?=")',
            lambda match: f"{match[1]}{int(match[2]) + 1}",
            manifest.read_text(encoding="utf-8"),
        )
        self.assertEqual(replacements, 1)
        manifest.write_text(source, encoding="utf-8")

        self.invoke("check", ok=False)

    def test_check_rejects_zero_tests(self):
        self.new_project()
        (self.project / "app" / "counter_wbtest.mbt").unlink()

        self.invoke("check", ok=False)
        self.assertFalse((self.project / "app" / "pkg.generated.mbti").exists())

    def test_probe_uses_current_source(self):
        self.require_native_toolchain()
        self.new_project()
        if sys.platform not in {"darwin", "win32"}:
            result = self.invoke("probe", ok=False)
            self.assertNotIn(PROBE_OK, result.stdout)
            return

        result = self.invoke("probe")
        self.assertRegex(result.stdout, rf"\b{PROBE_OK} count=1\b")

        app = self.project / "app" / "counter.mbt"
        source = app.read_text(encoding="utf-8")
        self.assertIn("count + 1", source)
        updated = source.replace("count + 1", "count + 2", 1)
        app.write_text(updated, encoding="utf-8")

        result = self.invoke("probe")
        self.assertRegex(result.stdout, rf"\b{PROBE_OK} count=2\b")

        app.write_text(updated + "\n///|\nfn broken(\n", encoding="utf-8")
        result = self.invoke("probe", ok=False)
        self.assertNotIn(PROBE_OK, result.stdout)

    @unittest.skipUnless(sys.platform == "win32", "WARP probe requires Windows")
    def test_windows_warp_counter(self):
        self.require_native_toolchain()
        self.new_project()

        result = self.invoke("probe", "--warp")
        self.assertRegex(result.stdout, r"\bNATIVEBIT_SMOKE_OK warp=true count=1\b")

    @unittest.skipUnless(
        sys.platform in {"darwin", "win32"}, "Native probe requires macOS or Windows"
    )
    def test_probe_rejects_gallery(self):
        self.require_native_toolchain()
        self.new_project("--template", "gallery")

        result = self.invoke("probe", ok=False)
        output = result.stdout + result.stderr
        self.assertIn("NATIVEBIT_PROBE_UNSUPPORTED", output)
        self.assertNotIn(PROBE_OK, output)

    def test_run_rejects_legacy_project_without_marker(self):
        self.new_project()
        (self.project / "nativebit.json").unlink()

        result = self.invoke("run", ok=False)
        output = result.stdout + result.stderr
        self.assertIn("nativebit.json", output)
        self.assertNotIn(PROBE_OK, output)

    def test_run_rejects_invalid_size(self):
        self.require_native_toolchain()
        platform = {"darwin": "macos", "win32": "windows"}.get(sys.platform)
        for template, width, height in (("counter", 480, 320), ("gallery", 960, 720)):
            with self.subTest(template=template):
                self.project = self.cwd / f"{template.title()} 示例"
                self.new_project("--template", template)
                if platform:
                    entry = self.project / platform / "main.mbt"
                    source = entry.read_text(encoding="utf-8")
                    original_width = f"width={width}"
                    self.assertEqual(source.count(original_width), 1)
                    entry.write_text(source.replace(original_width, "width=0"), encoding="utf-8")

                result = self.invoke("run", ok=False)
                output = result.stdout + result.stderr
                if platform:
                    self.assertIn(f"InvalidWindowSize(0, {height})", output)
                else:
                    self.assertRegex(
                        output, r"(?i)unsupported|not supported|requires (?:macOS|Windows)"
                    )
                self.assertNotIn("NATIVEBIT_WINDOW_CLOSED", output)

    @unittest.skipUnless(os.environ.get("NATIVEBIT_TEST_WEB") == "1", "set NATIVEBIT_TEST_WEB=1")
    @unittest.skipUnless(os.name == "posix", "Web CLI shutdown test requires POSIX SIGINT")
    def test_web_counter(self):
        self.new_project()
        self.verify_web_project("counter", ("app/counter.mbt", "app/counter_wbtest.mbt"))

    @unittest.skipUnless(os.environ.get("NATIVEBIT_TEST_WEB") == "1", "set NATIVEBIT_TEST_WEB=1")
    @unittest.skipUnless(os.name == "posix", "Web CLI shutdown test requires POSIX SIGINT")
    def test_web_gallery(self):
        self.project = self.cwd / "Gallery 示例"
        self.new_project("--template", "gallery")
        tests = sorted((self.project / "app").glob("*_wbtest.mbt"))
        private_app_paths = (
            "app/moon.pkg", "app/gallery.mbt", *(f"app/{path.name}" for path in tests)
        )
        # The Elm host's NBAX v2..v4 opt-in refusals live on in test_web_nbax_v4.
        self.verify_web_project("gallery", private_app_paths)

    @unittest.skipUnless(os.environ.get("NATIVEBIT_TEST_WEB") == "1", "set NATIVEBIT_TEST_WEB=1")
    @unittest.skipUnless(os.name == "posix", "Web CLI shutdown test requires POSIX SIGINT")
    def test_web_logviewer(self):
        self.project = self.cwd / "LogViewer 示例"
        self.new_project("--template", "logviewer")
        private_app_paths = tuple(
            f"app/{path.name}" for path in sorted((self.project / "app").iterdir()) if path.is_file()
        )
        self.verify_web_project("logviewer", private_app_paths)

    @unittest.skipUnless(os.environ.get("NATIVEBIT_TEST_WEB") == "1", "set NATIVEBIT_TEST_WEB=1")
    @unittest.skipUnless(os.name == "posix", "Web CLI shutdown test requires POSIX SIGINT")
    def test_web_nbax(self):
        self.new_project()
        bench = CLI.parents[1] / "bench" / "web"
        for path in ("app/moon.pkg", "web/moon.pkg", "web/main.mbt"):
            shutil.copyfile(bench / "elm" / f"{path}.in", self.project / path)
        shutil.copyfile(bench / "nbax.mbt.in", self.project / "app" / "counter.mbt")
        (self.project / "app" / "counter_wbtest.mbt").unlink()
        private_app_paths = ("app/counter.mbt", "app/counter_wbtest.mbt", "app/moon.pkg")
        self.verify_web_project("nbax", private_app_paths, "--expect-rejection")

        entry = self.project / "web" / "main.mbt"
        source = entry.read_text(encoding="utf-8")
        constructor = "WebDriver::new()"
        self.assertEqual(source.count(constructor), 1, "Expected one default WebDriver")
        entry.write_text(
            source.replace(constructor, "WebDriver::new(nbax_v2=true)"), encoding="utf-8"
        )
        self.verify_web_project("nbax", private_app_paths)

    @unittest.skipUnless(os.environ.get("NATIVEBIT_TEST_WEB") == "1", "set NATIVEBIT_TEST_WEB=1")
    @unittest.skipUnless(os.name == "posix", "Web CLI shutdown test requires POSIX SIGINT")
    def test_web_nbax_v4(self):
        self.new_project()
        bench = CLI.parents[1] / "bench" / "web"
        for path in ("app/moon.pkg", "web/moon.pkg", "web/main.mbt"):
            shutil.copyfile(bench / "elm" / f"{path}.in", self.project / path)
        shutil.copyfile(bench / "nbax_v4.mbt.in", self.project / "app" / "counter.mbt")
        (self.project / "app" / "counter_wbtest.mbt").unlink()
        private_app_paths = ("app/counter.mbt", "app/counter_wbtest.mbt", "app/moon.pkg")
        entry = self.project / "web" / "main.mbt"
        source = entry.read_text(encoding="utf-8")
        constructor = "WebDriver::new()"
        self.assertEqual(source.count(constructor), 1, "Expected one default WebDriver")
        for opt_in, flag in (
            ("nbax_v2=true", "--expect-rejection"),
            ("nbax_v3=true", "--expect-v4-rejection"),
            ("nbax_v4=true", None),
        ):
            with self.subTest(opt_in=opt_in):
                entry.write_text(
                    source.replace(constructor, f"WebDriver::new({opt_in})"), encoding="utf-8"
                )
                self.verify_web_project("nbax_v4", private_app_paths, *filter(None, (flag,)))

    def verify_web_project(self, template, private_app_paths, *args):
        parent_workspace = self.cwd / "moon.work"
        parent_contents = b"members = []\n"
        parent_workspace.write_bytes(parent_contents)
        build = self.project / "_build"
        build.mkdir(exist_ok=True)
        sentinel = build / "existing.txt"
        sentinel.touch()
        stdout_path = self.cwd / "web.stdout"
        with (
            stdout_path.open("wb") as stdout,
            subprocess.Popen(
                [sys.executable, "-B", str(CLI), "run", self.project.name, "--target", "web"],
                cwd=self.cwd,
                env={**os.environ, "PYTHONUTF8": "1"},
                stdout=stdout,
                start_new_session=True,
            ) as server,
        ):
            try:
                deadline = time.monotonic() + 90
                while True:
                    output = stdout_path.read_text(encoding="utf-8", errors="replace")
                    match = re.search(r"(?m)^http://127\.0\.0\.1:[1-9]\d*/$", output)
                    if match:
                        break
                    self.assertIsNone(server.poll(), output)
                    if time.monotonic() >= deadline:
                        self.fail(f"Web CLI did not announce a URL\n{output}")
                    time.sleep(0.05)
                url = match[0]
                private_paths = (
                    "moon.mod",
                    *private_app_paths,
                    "platform/web/moon.pkg",
                    "js/test_web_js_unit.mjs",
                    "scripts/nativebit.py",
                )
                for path in private_paths:
                    with self.assertRaises(HTTPError, msg=path) as error:
                        urlopen(url + path, timeout=5).close()
                    error.exception.close()
                    self.assertIn(error.exception.code, (403, 404), path)

                verify = CLI.parents[1] / "bench" / "web" / f"verify_{template}.mjs"
                with subprocess.Popen(
                    ["node", str(verify), url, *args], cwd=self.cwd, start_new_session=True
                ) as browser:
                    try:
                        self.assertEqual(
                            browser.wait(timeout=120), 0, f"{template.title()} browser check failed"
                        )
                    finally:
                        stop_web_process(browser)
                self.assertIsNone(server.poll(), "Web CLI exited before SIGINT")
            finally:
                stop_web_process(server)
        self.assertEqual(
            server.returncode, 0, stdout_path.read_text(encoding="utf-8", errors="replace")
        )
        self.assertEqual(list(build.iterdir()), [sentinel])
        self.assertEqual(parent_workspace.read_bytes(), parent_contents)
        self.assertEqual((self.project / "moon.work").read_bytes(), WORKSPACE)


if __name__ == "__main__":
    unittest.main()

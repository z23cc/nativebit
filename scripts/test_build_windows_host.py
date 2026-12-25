"""Exercise the Windows host build CLI without MSVC or MoonBit."""

from __future__ import annotations

from contextlib import ExitStack, redirect_stderr, redirect_stdout
from io import BytesIO, StringIO, TextIOWrapper
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
with patch.dict(sys.modules, {"windows_acceptance": None}):
    import build_windows_host as build


class BuildWindowsHostTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.stderr = stack.enter_context(redirect_stderr(StringIO()))
        stack.enter_context(redirect_stdout(StringIO()))
        self.run_process = stack.enter_context(patch.object(
            build.subprocess, "run", return_value=subprocess.CompletedProcess([], 0),
        ))
        self.toolchain = stack.enter_context(patch.object(
            build, "toolchain", return_value=("cl.exe", "lib.exe", "link.exe"),
        ))

    def invoke(self, *args, platform="darwin", env=None):
        self.stderr.seek(0)
        self.stderr.truncate()
        with patch.object(sys, "argv", ["build_windows_host.py", *args]), \
                patch.object(sys, "platform", platform), \
                patch.dict(build.os.environ, env or {}, clear=True):
            return build.main()

    def test_build_only_requires_windows_even_without_moon(self):
        self.run_process.side_effect = FileNotFoundError("moon")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for args in ((), ("--build-root", str(root))):
                with self.subTest(args=args):
                    self.assertEqual(self.invoke("--build-only", *args), 1)
                    self.assertIn("--build-only requires Windows", self.stderr.getvalue())
                    self.assertEqual(list(root.iterdir()), [])
        self.assertFalse(any(
            tuple(call.args[0][:2]) == ("moon", "check")
            for call in self.run_process.call_args_list
        ))

    def test_build_root_requires_build_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(SystemExit) as error:
                self.invoke("--build-root", tmp)
        self.assertEqual(error.exception.code, 2)
        self.assertIn("--build-root requires --build-only", self.stderr.getvalue())
        self.run_process.assert_not_called()

    def test_non_windows_default_checks_windows_moon_packages(self):
        self.assertEqual(self.invoke(), 0, self.stderr.getvalue())
        self.assertIn(
            ("moon", "check", "--deny-warn", "--target", "native",
             "packages/nativebit/platform/windows/core", "packages/nativebit/platform/windows/signal",
             "examples/signal_min_win", "apps/workbench_win", "apps/workbench_gates"),
            [tuple(call.args[0]) for call in self.run_process.call_args_list],
        )

    def test_notify_uses_standard_coroutines_in_the_source_build(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(build, "ROOT", Path(tmp)):
            build.compile_obj("cl.exe", build.NATIVE / "nb_win_notify.cpp")
        self.assertIn("/std:c++20", self.run_process.call_args.args[0])

    def test_external_build_compiles_only_the_host_library(self):
        native = build.ROOT / "platform/windows/native"
        sources = [native / name for name in (
            "nb_win_d3d11.cpp",
            "nb_win_dwrite.cpp",
            "nb_win_image.cpp",
            "nb_win_video.cpp",
            "nb_win_camera.cpp", "nb_win_screen.cpp",
            "nb_win_views.cpp",
            "nb_win_web_page.cpp",
            "nb_win_web_file.cpp",
            "nb_win_web_view.cpp",
            "nb_win_web_loader.cpp",
            "nb_win_spell.cpp",
            "nb_win_pdf.cpp",
            "nb_win_services.cpp", "nb_win_gamepad.cpp",
            "nb_win_links.cpp",
            "nb_win_launch.cpp",
            "nb_win_notify.cpp",
            "nb_win_indicators.cpp",
            "nb_win_settings.cpp",
            "nb_win_http.cpp",
            "nb_win_socket.cpp",
            "nb_win_tcp.cpp",
            "nb_win_secrets.cpp",
            "nb_win_share.cpp",
            "nb_win_print.cpp",
            "nb_win_alert.cpp",
            "nb_win_outline.cpp",
            "nb_win_effect.cpp",
            "nb_win_ledger.cpp",
            "nb_win_window.cpp",
            "nb_win_tsf.cpp",
            "nb_win_uia.cpp",
            "nb_win_sound.cpp",
            "nb_win_playing.cpp", "nb_win_speech.cpp", "nb_win_hardware.cpp",
            "nb_win_families.cpp",
            "nb_win_machine.cpp",
            "nb_win_tray.cpp",
            "nb_win_recents.cpp",
            "nb_win_files.cpp",
            "nb_win_process.cpp",
        )]
        is_file = Path.is_file

        def is_sdk_file(path):
            return native / "tests" not in path.parents and is_file(path)

        with tempfile.TemporaryDirectory(prefix="nativebit build ") as tmp:
            root = Path(tmp).resolve()
            out = root / "_build/windows"
            with patch.object(Path, "is_file", is_sdk_file), \
                    patch.dict(sys.modules, {"windows_acceptance": None}):
                self.assertEqual(self.invoke(
                    "--build-only", "--build-root", str(root), platform="win32",
                    env={"VSCMD_ARG_TGT_ARCH": "x64"},
                ), 0, self.stderr.getvalue())
            self.toolchain.assert_called_once_with()

            commands = []
            for call in self.run_process.call_args_list:
                args = tuple(call.args[0])
                self.assertEqual(call.kwargs.get("cwd"), root, args)
                self.assertTrue(
                    args[0] in ("cl.exe", "lib.exe") or args == ("moon", "version"), args,
                )
                commands.append(args)

            compiles = [args for args in commands if args[0] == "cl.exe"]
            self.assertEqual(len(compiles), len(sources))
            self.assertCountEqual(
                [Path(arg) for args in compiles for arg in args[1:] if arg.endswith(".cpp")],
                sources,
            )
            objects = []
            for args in compiles:
                standard = "/std:c++20" if Path(args[-1]).name in ("nb_win_notify.cpp", "test_win_notify.cpp", "nb_win_share.cpp", "nb_win_playing.cpp", "test_win_playing.cpp", "nb_win_speech.cpp", "test_win_speech.cpp", "nb_win_pdf.cpp", "nb_win_screen.cpp", "test_win_screen.cpp") else "/std:c++17"
                self.assertEqual([a for a in args if a.startswith("/std:")], [standard])
                outputs = [Path(arg.removeprefix("/Fo")) for arg in args if arg.startswith("/Fo")]
                self.assertEqual(len(outputs), 1, args)
                self.assertTrue(outputs[0].is_relative_to(out), args)
                objects.extend(outputs)
            self.assertEqual(len(set(objects)), len(sources))

            archives = [args for args in commands if args[0] == "lib.exe"]
            self.assertEqual(len(archives), 1)
            self.assertEqual(
                [arg for arg in archives[0] if arg.startswith("/OUT:")],
                [f"/OUT:{out / 'libnb_host_win.lib'}"],
            )
            self.assertCountEqual([Path(arg) for arg in archives[0] if arg.endswith(".obj")], objects)

    def test_external_build_handles_chinese_paths_on_cp1252_stdout(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            for sdk_name, work_name in (("sdk", "构建"), ("源码", "work")):
                with self.subTest(sdk=sdk_name, work=work_name):
                    sdk, work = root / sdk_name, root / work_name
                    work.mkdir()
                    self.run_process.reset_mock()
                    with TextIOWrapper(BytesIO(), encoding="cp1252", errors="strict") as stdout, \
                            redirect_stdout(stdout), patch.object(build, "ROOT", sdk), \
                            patch.object(build, "require_sources"):
                        status = self.invoke(
                            "--build-only", "--build-root", str(work), platform="win32",
                            env={"VSCMD_ARG_TGT_ARCH": "x64"},
                        )
                    self.assertEqual(status, 0, self.stderr.getvalue())
                    tools = [call.args[0][0] for call in self.run_process.call_args_list]
                    self.assertIn("cl.exe", tools)
                    self.assertIn("lib.exe", tools)

    def test_external_build_rejects_x86(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self.invoke(
                "--build-only", "--build-root", tmp, platform="win32",
                env={"VSCMD_ARG_TGT_ARCH": "x86"},
            ), 1)
        self.assertRegex(self.stderr.getvalue(), r"x86.*x64 developer shell")

    def test_external_build_requires_an_existing_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "missing"
            self.assertEqual(self.invoke(
                "--build-only", "--build-root", str(root), platform="win32",
                env={"VSCMD_ARG_TGT_ARCH": "x64"},
            ), 1)
            self.assertIn("--build-root is not an existing directory", self.stderr.getvalue())
            self.assertIn(str(root.resolve()), self.stderr.getvalue())
            self.assertFalse(root.exists())


if __name__ == "__main__":
    unittest.main()

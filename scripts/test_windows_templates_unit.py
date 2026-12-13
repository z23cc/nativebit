"""Exercise Windows template verification without MoonBit or MSVC."""

import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch

import test_windows_templates as verifier

COUNTER_SMOKE = "NATIVEBIT_SMOKE_OK warp=true count=1"


class WindowsTemplateTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="Windows template tests ")
        self.addCleanup(scratch.cleanup)
        self.work = Path(scratch.name).resolve()
        self.projects = {}
        self.workspaces = {}
        self.binaries = {}
        self.smoke_runs = []
        self.desktop_tests = []
        self.smoke_output = f"diagnostic\r\n{COUNTER_SMOKE}\r\n"

    def build_host_library(self, _cc, _librarian, root):
        library = root / verifier.build_windows_host.LIB
        library.parent.mkdir(parents=True, exist_ok=True)
        library.write_bytes(b"test host library")
        return library

    def run_process(self, command, *, cwd, **kwargs):
        args = [str(arg) for arg in command]
        if args[0] == sys.executable:
            cli = verifier.nativebit.SDK / "scripts/nativebit.py"
            self.assertIn(str(cli), args)
            project = (cwd / args[args.index("new") + 1]).resolve()
            template = args[args.index("--template") + 1]
            self.assertTrue(project.is_relative_to(self.work), project)
            self.assertNotIn(project, self.projects)
            verifier.nativebit.new(project, template)
            self.projects[project] = template
        elif args[:3] == ["moon", "work", "use"]:
            self.assertTrue(cwd.is_relative_to(self.work), cwd)
            self.assertTrue((cwd / "moon.work").is_file())
            self.assertIn(str(verifier.nativebit.SDK), args[3:])
            project, = (project for project in self.projects if str(project) in args[3:])
            self.assertNotIn(cwd, self.workspaces)
            self.workspaces[cwd] = project
        elif args[:2] == ["moon", "test"]:
            project = self.workspaces[cwd]
            self.assertIn(str(project / "desktop"), args)
            self.assertEqual(args[args.index("--target") + 1], "native")
            self.assertEqual(kwargs["env"]["MOON_CC"], "cl.exe")
            self.assertTrue(kwargs["check"])
            self.desktop_tests.append(self.projects[project])
        elif args[:2] == ["moon", "build"]:
            project = self.workspaces[cwd]
            self.assertIn(str(project / "windows"), args[2:])
            self.assertIn("--release", args)
            self.assertEqual(args[args.index("--target") + 1], "native")
            self.assertEqual(kwargs["env"]["MOON_CC"], "cl.exe")
            local_library = cwd / verifier.build_windows_host.LIB
            self.assertEqual(local_library.read_bytes(), b"test host library")
            binary = cwd / "app.exe"
            binary.touch(exist_ok=False)
            self.binaries[binary] = self.projects[project]
            return subprocess.CompletedProcess(command, 0, json.dumps({
                "$message_type": "artifact",
                "package": verifier.nativebit.module_name(project / "moon.mod") + "/windows",
                "target_backend": "native",
                "path": binary.name,
            }) + "\n")
        else:
            binary = Path(args[0])
            self.assertIn(binary, self.binaries, args)
            self.assertEqual(args[1:], ["--smoke"])
            self.smoke_runs.append(self.binaries[binary])
            return subprocess.CompletedProcess(command, 0, self.smoke_output)
        return subprocess.CompletedProcess(command, 0, "")

    def verify(self, templates):
        host = verifier.build_windows_host
        with (
            patch.object(verifier.nativebit, "TEMPLATES", templates),
            patch.object(host, "require_x64"),
            patch.object(host, "toolchain", return_value=("cl.exe", "lib.exe", "link.exe")),
            patch.object(host, "build_library_into", side_effect=self.build_host_library) as build_library,
            patch.object(verifier.subprocess, "run", side_effect=self.run_process),
            redirect_stdout(StringIO()),
        ):
            verifier.verify_templates(self.work)
        build_library.assert_called_once_with("cl.exe", "lib.exe", self.work)

    def test_each_registered_template_links_in_its_own_workspace(self):
        templates = verifier.nativebit.TEMPLATES.copy()
        gallery = templates["gallery"]
        templates["future-template"] = gallery._replace(values={
            **gallery.values, "MODULE": "outside/future-template",
        })

        self.verify(templates)

        self.assertCountEqual(self.projects.values(), templates.keys())
        self.assertCountEqual(self.workspaces.values(), self.projects.keys())
        self.assertCountEqual(self.binaries.values(), templates.keys())
        self.assertEqual(self.smoke_runs, ["counter"])
        self.assertEqual(self.desktop_tests, ["explorer"])
        self.assertTrue(all(not workspace.exists() for workspace in self.workspaces))

    def test_counter_requires_exact_smoke_line_even_after_successful_exit(self):
        templates = {"counter": verifier.nativebit.TEMPLATES["counter"]}
        for output in (
            "diagnostic\n",
            "NATIVEBIT_SMOKE_OK warp=true count=10\n",
            "NATIVEBIT_SMOKE_OK warp=false count=1\n",
            f"diagnostic: {COUNTER_SMOKE}\n",
        ):
            with self.subTest(output=output):
                self.smoke_output = output
                with self.assertRaisesRegex(RuntimeError, "smoke"):
                    self.verify(templates)


if __name__ == "__main__":
    unittest.main()

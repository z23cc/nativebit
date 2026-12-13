#!/usr/bin/env python3
"""Link with MSVC, test the Explorer reader, and run the counter on WARP."""

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import build_windows_host
import nativebit


def build_template(project: Path, work: Path, cc: str) -> Path:
    # Keep Moon's workspace and the manifest's relative .lib path local to this consumer.
    (work / "moon.work").write_text("members = []\n", encoding="utf-8")
    subprocess.run(["moon", "work", "use", project, nativebit.SDK], cwd=work, check=True)
    module = nativebit.module_name(project / "moon.mod")
    build = subprocess.run(
        [
            "moon", "build", "--frozen", "--deny-warn", "--output-json",
            "--target", "native", "--release", project / "windows",
        ],
        cwd=work,
        env=dict(os.environ, MOON_CC=cc),
        stdout=subprocess.PIPE,
        encoding="utf-8",
        check=True,
    )
    return nativebit.artifact(build.stdout, f"{module}/windows", "native", work)


def verify_templates(work: Path) -> None:
    build_windows_host.require_x64()
    cc, librarian, _ = build_windows_host.toolchain()
    library = build_windows_host.build_library_into(cc, librarian, work)
    for template in sorted(nativebit.TEMPLATES):
        with tempfile.TemporaryDirectory(prefix=f"{template}-", dir=work) as tmp:
            workspace = Path(tmp)
            project = workspace / "Starter app"
            print(f"[{template}] Building external MSVC Release executable", flush=True)
            subprocess.run(
                [sys.executable, "-B", nativebit.SDK / "scripts/nativebit.py",
                 "new", project, "--template", template],
                cwd=workspace,
                check=True,
            )
            local_library = workspace / build_windows_host.LIB
            local_library.parent.mkdir(parents=True)
            shutil.copyfile(library, local_library)
            exe = build_template(project, workspace, cc)
            print(f"[{template}] Linked {exe.name}", flush=True)
            if template == "explorer":
                subprocess.run(
                    ["moon", "test", "--frozen", "--deny-warn", "--target", "native",
                     project / "desktop"],
                    cwd=workspace,
                    env=dict(os.environ, MOON_CC=cc),
                    check=True,
                    timeout=180,
                )
            if template == "counter":
                smoke = subprocess.run(
                    [exe, "--smoke"],
                    cwd=project,
                    stdout=subprocess.PIPE,
                    encoding="utf-8",
                    check=True,
                    timeout=60,
                )
                print(smoke.stdout, end="", flush=True)
                if "NATIVEBIT_SMOKE_OK warp=true count=1" not in smoke.stdout.splitlines():
                    raise RuntimeError("counter did not report the expected WARP smoke result")


def main() -> int:
    try:
        if sys.platform != "win32":
            raise RuntimeError("Windows template verification requires Windows x64 with MSVC")
        with tempfile.TemporaryDirectory(prefix="nativebit-templates-") as tmp:
            verify_templates(Path(tmp).resolve())
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        if isinstance(error, subprocess.CalledProcessError) and error.stdout:
            print(error.stdout, end="", file=sys.stderr)
        print(f"test_windows_templates: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

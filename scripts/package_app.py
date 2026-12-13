#!/usr/bin/env python3
"""Build a standalone NativeBit project into a new distribution directory."""

from __future__ import annotations

import argparse
import io
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import nativebit

DESKTOP_HOSTS = {"macos": "darwin", "windows": "win32"}


def stage_macos(output: Path, binary: Path, name: str, module: str) -> None:
    contents = output / f"{name}.app" / "Contents"
    executables = contents / "MacOS"
    executables.mkdir(parents=True)
    shutil.copy2(binary, executables / name)
    with (contents / "Info.plist").open("wb") as plist:
        plistlib.dump(
            {
                "CFBundleExecutable": name,
                "CFBundleIdentifier": re.sub(
                    r"[^A-Za-z0-9.-]", "-", module.replace("/", ".")
                ),
                "CFBundleInfoDictionaryVersion": "6.0",
                "CFBundleName": name,
                "CFBundlePackageType": "APPL",
                "NSHighResolutionCapable": True,
            },
            plist,
        )


def package(project: Path, target: str, output: Path) -> Path:
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"output path already exists: {output}")
    if not output.parent.is_dir():
        raise ValueError(
            f"output parent must be an existing directory: {output.parent}"
        )
    if target in DESKTOP_HOSTS and sys.platform != DESKTOP_HOSTS[target]:
        host = "macOS" if target == "macos" else "Windows x64 with MSVC"
        raise ValueError(f"{target} packaging requires {host}")

    project = project.resolve()
    if project == nativebit.SDK or project.is_relative_to(nativebit.SDK):
        raise ValueError("packaging requires a project outside the NativeBit SDK")
    marker = project / "nativebit.json"
    if not marker.is_file() or json.loads(marker.read_text(encoding="utf-8")) != {
        "format": 1
    }:
        raise ValueError("packaging requires a format 1 nativebit.json")
    module = nativebit.module_name(project / "moon.mod")
    name = module.rsplit("/", 1)[-1]
    if target in DESKTOP_HOSTS and not re.fullmatch(
        r"[A-Za-z0-9_][A-Za-z0-9_.-]*", name
    ):
        raise ValueError(
            f"module name cannot be used as an application filename: {module}"
        )

    build = project / "_build"
    if build.is_symlink():
        raise ValueError(f"expected a local build directory: {build}")
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="nativebit-", dir=build) as tmp:
        work = Path(tmp)
        (work / "moon.work").write_text("members = []\n", encoding="utf-8")
        subprocess.run(
            ["moon", "work", "use", project, nativebit.SDK], cwd=work, check=True
        )
        binary = nativebit.build_app(work, project, module, target, release=True)

        # Claim the path exclusively even if another build finished while Moon was running.
        output.mkdir()
        try:
            if target == "macos":
                stage_macos(output, binary, name, module)
            elif target == "windows":
                shutil.copy2(binary, output / f"{name}.exe")
            else:
                nativebit.stage_web(output, project, binary)
        except BaseException:
            shutil.rmtree(output)
            raise
    return output.absolute()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("--target", required=True, choices=[*DESKTOP_HOSTS, "web"])
    parser.add_argument("--out-dir", required=True, type=Path)
    args = parser.parse_args()
    print(package(args.project, args.target, args.out_dir))
    return 0


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"package_app: {exc}", file=sys.stderr)
        raise SystemExit(1)

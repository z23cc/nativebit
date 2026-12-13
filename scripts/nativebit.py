#!/usr/bin/env python3
"""Create and build a standalone NativeBit counter using this SDK checkout."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

SDK = Path(__file__).resolve().parents[1]
TEMPLATE = SDK / "templates/counter"


def field(manifest: str, name: str) -> str:
    match = re.search(rf'^\s*{name}\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if not match:
        raise ValueError(f"missing {name} in moon.mod")
    return match[1]


def module_name(manifest: Path) -> str:
    # moon work use can override even an incompatible version with just a warning.
    sdk = (SDK / "moon.mod").read_text(encoding="utf-8")
    project = manifest.read_text(encoding="utf-8")
    name = field(sdk, "name")
    expected = f"{name}@{field(sdk, 'version')}"
    imports = re.findall(r"\bimport\s*\{([^}]*)\}", re.sub(r"//.*", "", project))
    deps = [dep for block in imports for dep in re.findall(r'"([^"]+)"', block)]
    if [dep for dep in deps if dep.startswith(name + "@")] != [expected]:
        raise ValueError(f"{manifest} must import {expected}")
    return field(project, "name")


def new(project: Path) -> None:
    module_name(TEMPLATE / "moon.mod.in")
    project.mkdir()
    for source in TEMPLATE.rglob("*.in"):
        dest = project / source.relative_to(TEMPLATE).with_suffix("")
        dest.parent.mkdir(exist_ok=True)
        with dest.open("xb") as out:
            out.write(source.read_bytes())
    with (project / ".gitignore").open("x", encoding="utf-8") as ignore:
        ignore.write("_build/\n")
    print(f"Created {project}")


def check(work: Path, project: Path) -> None:
    app = project / "app"
    subprocess.run(
        ["moon", "check", "--frozen", "--no-mbti", "--deny-warn", "--target", "all", app],
        cwd=work,
        check=True,
    )
    result = subprocess.run(
        ["moon", "test", "--frozen", "--target", "all", app],
        cwd=work,
        check=False,
        stdout=subprocess.PIPE,
        encoding="utf-8",
    )
    print(result.stdout, end="")
    result.check_returncode()
    passed = set(
        re.findall(
            r"^Total tests: \d+, passed: [1-9]\d*, failed: 0[^\n]*\[([\w-]+)\]$",
            result.stdout,
            re.MULTILINE,
        )
    )
    missing = {"wasm", "wasm-gc", "js", "native"} - passed
    if missing:
        raise ValueError("no passing tests for " + ", ".join(sorted(missing)))


def executable(output: str, package: str, work: Path) -> Path:
    artifacts = []
    for line in output.splitlines():
        item = json.loads(line)
        if (
            isinstance(item, dict)
            and item.get("$message_type") == "artifact"
            and item.get("package") == package
            and item.get("target_backend") == "native"
        ):
            artifacts.append(item.get("path"))
    if len(artifacts) != 1 or not isinstance(artifacts[0], str):
        raise ValueError(f"expected one native build artifact for {package}")
    path = (work / artifacts[0]).resolve()
    if not path.is_relative_to(work) or not path.is_file():
        raise ValueError(f"missing or external build artifact: {path}")
    return path


def build_macos(work: Path, project: Path, module: str) -> Path:
    subprocess.run(
        ["bash", SDK / "scripts/build_macos_host.sh", "--build-root", work], cwd=work, check=True
    )
    build = subprocess.run(
        [
            "moon",
            "build",
            "--frozen",
            "--deny-warn",
            "--output-json",
            "--target",
            "native",
            project / "macos",
        ],
        cwd=work,
        check=False,
        stdout=subprocess.PIPE,
        encoding="utf-8",
    )
    if build.returncode:
        print(build.stdout, file=sys.stderr, end="")
        build.check_returncode()
    return executable(build.stdout, f"{module}/macos", work)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["new", "check", "probe", "run"])
    parser.add_argument("project", type=Path)
    args = parser.parse_args()
    if args.command == "new":
        new(args.project)
        return 0
    project = args.project.resolve()
    if args.command == "run":
        # The earlier probe-only starter used the same SDK version and exited
        # successfully without opening a window.
        marker = project / "nativebit.json"
        if not marker.is_file() or json.loads(marker.read_text(encoding="utf-8")) != {"format": 1}:
            raise ValueError(
                "run requires a format 1 nativebit.json and matching entry point. "
                "Use new in a fresh directory and copy your app/ sources into it."
            )
    if args.command in ("probe", "run") and sys.platform != "darwin":
        raise ValueError(f"{args.command} requires macOS")
    module = module_name(project / "moon.mod")
    build = project / "_build"
    if build.is_symlink():
        raise ValueError(f"expected a local build directory: {build}")
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="nativebit-", dir=build) as tmp:
        work = Path(tmp)
        # Seed the workspace here so moon cannot discover or edit a parent moon.work.
        (work / "moon.work").write_text("members = []\n", encoding="utf-8")
        subprocess.run(["moon", "work", "use", project, SDK], cwd=work, check=True)
        if args.command == "check":
            check(work, project)
            return 0
        binary = build_macos(work, project, module)
        command = [binary, "--probe"] if args.command == "probe" else [binary]
        return subprocess.run(command, cwd=project, check=False).returncode


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"nativebit: {exc}", file=sys.stderr)
        raise SystemExit(1)

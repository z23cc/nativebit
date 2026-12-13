#!/usr/bin/env python3
"""Create and build a standalone NativeBit counter using this SDK checkout."""

from __future__ import annotations

import argparse
import functools
import http.server
import io
import json
import mimetypes
import os
import re
import shutil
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


def consumer_module(project: str, sdk: str) -> str:
    # moon work use can override even an incompatible version with just a warning.
    name = field(sdk, "name")
    expected = f"{name}@{field(sdk, 'version')}"
    imports = re.findall(r"\bimport\s*\{([^}]*)\}", re.sub(r"//.*", "", project))
    deps = [dep for block in imports for dep in re.findall(r'"([^"]+)"', block)]
    if [dep for dep in deps if dep.startswith(name + "@")] != [expected]:
        raise ValueError(f"consumer moon.mod must import {expected}")
    return field(project, "name")


def module_name(manifest: Path) -> str:
    return consumer_module(
        manifest.read_text(encoding="utf-8"), (SDK / "moon.mod").read_text(encoding="utf-8")
    )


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


def artifact(output: str, package: str, backend: str, work: Path) -> Path:
    artifacts = []
    for line in output.splitlines():
        item = json.loads(line)
        if (
            isinstance(item, dict)
            and item.get("$message_type") == "artifact"
            and item.get("package") == package
            and item.get("target_backend") == backend
        ):
            artifacts.append(item.get("path"))
    if len(artifacts) != 1 or not isinstance(artifacts[0], str):
        raise ValueError(f"expected one {backend} build artifact for {package}")
    path = (work / artifacts[0]).resolve()
    if not path.is_relative_to(work) or not path.is_file():
        raise ValueError(f"missing or external build artifact: {path}")
    return path


def build_app(work: Path, project: Path, module: str, target: str) -> Path:
    entry = project / target
    if not (entry / "moon.pkg").is_file():
        raise ValueError(
            f"missing {target}/moon.pkg. Use new in a fresh directory and copy your app/ sources into it."
        )
    env = os.environ.copy()
    backend = "native"
    flags = []
    if target == "macos":
        subprocess.run(
            ["bash", SDK / "scripts/build_macos_host.sh", "--build-root", work],
            cwd=work,
            check=True,
        )
    elif target == "windows":
        cc = shutil.which("cl.exe")
        if not cc:
            raise ValueError("Windows requires an x64 Visual Studio developer shell")
        env["MOON_CC"] = cc
        subprocess.run(
            [
                sys.executable,
                "-B",
                SDK / "scripts/build_windows_host.py",
                "--build-only",
                "--build-root",
                work,
            ],
            cwd=work,
            check=True,
        )
    else:
        backend = "wasm-gc"
        flags = ["--release", "--strip"]
    build = subprocess.run(
        [
            "moon",
            "build",
            "--frozen",
            "--deny-warn",
            "--output-json",
            "--target",
            backend,
            *flags,
            entry,
        ],
        cwd=work,
        env=env,
        check=False,
        stdout=subprocess.PIPE,
        encoding="utf-8",
    )
    if build.returncode:
        print(build.stdout, file=sys.stderr, end="")
        build.check_returncode()
    return artifact(build.stdout, f"{module}/{target}", backend, work)


def serve_web(work: Path, project: Path, wasm: Path) -> None:
    site = work / "site"
    (site / "js").mkdir(parents=True)
    for name in ("index.html", "app.mjs"):
        shutil.copyfile(project / "web" / name, site / name)
    for source in (SDK / "platform/web/js").glob("nb_*.mjs"):
        shutil.copyfile(source, site / "js" / source.name)
    shutil.copyfile(wasm, site / "web.wasm")
    mimetypes.add_type("text/javascript", ".mjs")
    mimetypes.add_type("application/wasm", ".wasm")
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(site))
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        print(f"http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["new", "check", "probe", "run"])
    parser.add_argument("project", type=Path)
    parser.add_argument("--target", choices=["web"], help="serve a Web build with run")
    parser.add_argument("--warp", action="store_true", help="probe an offscreen Windows counter")
    args = parser.parse_args()
    if args.target and args.command != "run":
        parser.error("--target web is only available with run")
    if args.warp and (args.command != "probe" or sys.platform != "win32"):
        parser.error("--warp requires probe on Windows x64")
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
    target = args.target or {"darwin": "macos", "win32": "windows"}.get(sys.platform, "")
    if args.command in ("probe", "run") and not target:
        raise ValueError(
            f"{args.command} requires macOS or Windows x64. For Web use run PROJECT --target web."
        )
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
        binary = build_app(work, project, module, target)
        if target == "web":
            serve_web(work, project, binary)
            return 0
        command = [binary]
        if args.command == "probe":
            command.append("--smoke" if args.warp else "--probe")
        return subprocess.run(command, cwd=project, check=False).returncode


if __name__ == "__main__":
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"nativebit: {exc}", file=sys.stderr)
        raise SystemExit(1)

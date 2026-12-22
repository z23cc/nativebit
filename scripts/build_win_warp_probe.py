#!/usr/bin/env python3
"""Build and run the WARP probe from an x64 Visual Studio developer shell."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

from repo_layout import package_id

ROOT = Path(__file__).resolve().parent.parent
SOURCE = Path("platform/windows/native/nb_warp_probe.cpp")
OUT = Path("_build/windows")
EXAMPLE = "experiments/win_warp_probe"
PACKAGE = package_id(EXAMPLE)
SUMMARY_PREFIX = b"WARP_PROBE_OK "


def run(*args: str, **kwargs) -> subprocess.CompletedProcess:
    return subprocess.run(args, cwd=ROOT, check=True, **kwargs)


def build_library(compiler: str) -> dict[str, str]:
    cc = shutil.which(f"{compiler}.exe")
    librarian = shutil.which("lib.exe")
    sdk_root = os.environ.get("WindowsSdkDir")
    sdk_version = os.environ.get("WindowsSDKVersion", "").rstrip("\\/")
    if not cc or not librarian or not sdk_root or not sdk_version:
        raise RuntimeError(
            f"Open an x64 Visual Studio developer shell with {compiler}.exe, "
            "lib.exe and the Windows SDK on its configured paths."
        )

    sdk_header = Path(sdk_root) / "Include" / sdk_version / "um" / "d3d11.h"
    if not sdk_header.is_file():
        raise RuntimeError(f"Windows SDK header not found: {sdk_header}")
    print(f"Windows SDK {sdk_version} ({sdk_root})", flush=True)
    if msvc_version := os.environ.get("VCToolsVersion"):
        print(f"MSVC toolset {msvc_version}", flush=True)
    print(f"Native compiler: {cc}", flush=True)
    print(f"Librarian: {librarian}", flush=True)
    if compiler == "clang-cl":
        run(cc, "--version")

    (ROOT / OUT).mkdir(parents=True, exist_ok=True)
    obj = OUT / "nb_warp_probe.obj"
    lib = OUT / "nb_warp_probe.lib"
    (ROOT / lib).unlink(missing_ok=True)
    run(
        cc,
        *(["/Bv"] if compiler == "cl" else []),
        "/nologo", "/c", "/W4", "/WX", "/EHsc", "/std:c++17", "/MT",
        f"/Fo{obj}", str(SOURCE),
    )
    run(librarian, "/nologo", f"/OUT:{lib}", str(obj))
    print(f"Built {lib}", flush=True)
    return dict(os.environ, MOON_CC=cc)


def build_example(env: dict[str, str]) -> Path:
    build = run(
        "moon", "build", "--target", "native", "--release", "--deny-warn",
        "--output-json", EXAMPLE, env=env, stdout=subprocess.PIPE, text=True,
    )
    for line in build.stdout.splitlines():
        if line.startswith("{"):
            message = json.loads(line)
            if (message.get("$message_type") == "artifact"
                    and message.get("package") == PACKAGE
                    and message.get("target_backend") == "native"):
                return Path(message["path"])
        print(line, flush=True)
    raise RuntimeError(f"MoonBit did not report a native executable for {PACKAGE}")


def readback(executable: Path) -> tuple[bytes, bytes]:
    result = run(str(executable), "--dump-rgba", stdout=subprocess.PIPE)
    lines = result.stdout.splitlines()
    if len(lines) != 2 or not lines[0].startswith(SUMMARY_PREFIX):
        raise RuntimeError("Expected a WARP probe summary and an RGBA readback line")
    summary, rgba_hex = lines
    rgba = bytes.fromhex(rgba_hex.decode("ascii"))
    if len(rgba) != 160 * 120 * 4:
        raise RuntimeError(f"Unexpected RGBA readback length: {len(rgba)}")
    return summary, rgba


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compiler", choices=("cl", "clang-cl"), default="cl")
    parser.add_argument("--build-only", action="store_true", help="Only build the Windows static library")
    args = parser.parse_args()

    try:
        run("moon", "version", "--all")
        if sys.platform != "win32":
            run("moon", "check", "--deny-warn", "--target", "native", EXAMPLE)
            print("MoonBit type check passed. MSVC and D3D11 WARP require Windows.")
            return 0

        env = build_library(args.compiler)
        if args.build_only:
            return 0

        run("moon", "test", "--target", "native", "--release", "--deny-warn", EXAMPLE, env=env)
        first = readback(build_example(env))
        print(first[0].decode("ascii"), flush=True)
        second = readback(build_example(env))
        print(second[0].decode("ascii"), flush=True)
        if first != second:
            raise RuntimeError("WARP probe summaries or RGBA bytes differ between runs")
        print(f"WARP readback is identical across two runs ({len(first[1])} RGBA bytes)")
        return 0
    except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
        if isinstance(error, subprocess.CalledProcessError) and error.stdout:
            print(error.stdout, file=sys.stderr)
        print(f"WARP probe: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

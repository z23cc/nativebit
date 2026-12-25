#!/usr/bin/env python3
"""Build and verify the Phase 4.1 Windows x64 host.

On Windows (x64 Visual Studio developer shell):
  1. cl.exe /W4 /WX /EHsc /MT C++17 (C++20 for WinRT notifications) every nb_win_*.cpp -> _build/windows/libnb_host_win.lib
  2. build and run the damage planner, WARP renderer, and shell/TSF/UIA tests
  3. build apps/workbench_win and run --ci-smoke (WARP), then run each script of
     apps/workbench_gates once except `builtin`, which must produce byte-identical
     output in two runs.
  4. check W2/W5 mutations on WARP, running from the extracted kit with --package.

`--build-only --build-root W` compiles only the host library sources into
W/_build/windows/libnb_host_win.lib and writes nothing into this checkout.

Elsewhere: MoonBit type check of the Windows packages plus a syntax compile of this script.
`--build-only` and the probes fail outside Windows.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

from repo_layout import package_id

ROOT = Path(__file__).resolve().parent.parent
NATIVE = Path("platform/windows/native")
TESTS = NATIVE / "tests"
OUT = Path("_build/windows")
LIB = OUT / "libnb_host_win.lib"
EXAMPLE = "apps/workbench_win"
GATES = "apps/workbench_gates"
HOST_PACKAGES = ("packages/nativebit/platform/windows/core", "packages/nativebit/platform/windows/signal")
MOON_PACKAGES = (*HOST_PACKAGES, "examples/signal_min_win", EXAMPLE, GATES)

LANE_A_SOURCES = (
    "nb_win_d3d11.cpp", "nb_win_dwrite.cpp", "nb_win_image.cpp", "nb_win_outline.cpp", "nb_win_effect.cpp")
LANE_B_SOURCES = ("nb_win_ledger.cpp", "nb_win_window.cpp", "nb_win_tsf.cpp", "nb_win_uia.cpp")
HOST_SOURCES = LANE_A_SOURCES + LANE_B_SOURCES + (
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
    "nb_win_files.cpp",
    "nb_win_process.cpp",
    "nb_win_links.cpp",
    "nb_win_launch.cpp",
    "nb_win_notify.cpp",
    "nb_win_indicators.cpp",
    "nb_win_settings.cpp",
    "nb_win_http.cpp",
    "nb_win_socket.cpp",
    "nb_win_tcp.cpp",
    "nb_win_secrets.cpp",
    "nb_win_sound.cpp",
    "nb_win_playing.cpp", "nb_win_speech.cpp", "nb_win_hardware.cpp",
    "nb_win_families.cpp",
    "nb_win_machine.cpp",
    "nb_win_tray.cpp",
    "nb_win_recents.cpp",
    "nb_win_share.cpp",
    "nb_win_print.cpp",
    "nb_win_alert.cpp",
)

# Lane A (D3D11 / DXGI / DirectWrite / D2D / WIC) + Lane B (Win32 shell / DWM / IMM / TSF / UIA).
# Keep in sync with apps/workbench_win/moon.pkg `cc-link-flags`.
SYSTEM_LIBS = (
    "d3d11.lib", "d3dcompiler.lib", "dxgi.lib", "dwrite.lib", "d2d1.lib", "windowscodecs.lib",
    "ole32.lib", "uuid.lib",
    "user32.lib", "gdi32.lib", "dwmapi.lib", "shell32.lib", "shlwapi.lib", "imm32.lib",
    "uiautomationcore.lib", "oleaut32.lib", "advapi32.lib",
)

TEST_TARGETS = (
    # (exe name, lane sources, extra test sources, pass marker)
    ("test_win_web_loader", ("nb_win_web_loader.cpp",), ("test_win_web_loader.cpp",), "WIN_LOADER_TEST_PASS"),
    ("test_win_views", HOST_SOURCES, ("test_win_views.cpp",), "WIN_VIEWS_TEST_PASS"),
    ("test_win_pdf", ("nb_win_pdf.cpp",), ("test_win_pdf.cpp",), "PDF_READER_PASS"),
    ("test_win_damage", (), ("test_win_damage.cpp",), "WIN_DAMAGE_TEST_PASS"),
    ("test_win_web_state", (), ("test_win_web_state.cpp",), "WIN_WEB_STATE_PASS"),
    ("test_win_render_dwrite", LANE_A_SOURCES,
     ("test_stubs_lane_a.cpp", "test_win_render_dwrite.cpp"), "WIN_RENDER_DWRITE_TEST_PASS"),
    ("test_win_hardware", (), ("test_win_hardware.cpp",), "WIN_HARDWARE_PASS"),
    ("test_win_sound", (), ("test_win_sound.cpp",), "WIN_SOUND_TEST_PASS"),
    ("test_win_speech", (), ("test_win_speech.cpp",), "WIN_SPEECH_TEST_PASS"),
    ("test_win_notify", (), ("test_win_notify.cpp",), "WIN_NOTIFY_PASS"),
    ("test_win_playing", (), ("test_win_playing.cpp",), "WIN_PANEL_TEST_PASS"),
    ("test_win_screen", LANE_A_SOURCES + ("nb_win_video.cpp",),
     ("test_stubs_lane_a.cpp", "test_win_screen.cpp"), "WIN_SCREEN_PASS"),
    ("test_win_video", LANE_A_SOURCES,
     ("test_stubs_lane_a.cpp", "test_win_video.cpp"), "WIN_VIDEO_TEST_PASS"),
    ("test_win_shell_tsf_uia", LANE_B_SOURCES,
     ("test_stubs_lane_b.cpp", "test_win_shell_tsf_uia.cpp"), "WIN_SHELL_TSF_UIA_TEST_PASS"),
)

CORE_SCRIPT = "builtin"
SCRIPTS = (
    CORE_SCRIPT, "ime-scroll-retry", "vl-100k", "stream-flood", "focus-keymap", "nested-menu",
    "cmd-palette-ime", "theme-hotswap", "spring-motion", "inspector-ext", "multi-window-shell",
    "editor-varlist", "surface-ext", "ax-tree",
)
CI_SMOKE_MARKER = "WIN_WORKBENCH_CI_SMOKE_PASS"


def cl_flags(source: Path) -> tuple[str, ...]:
    # C++/WinRT needs standard coroutines with current MSVC.
    standard = "/std:c++20" if source.name in ("nb_win_notify.cpp", "test_win_notify.cpp", "nb_win_share.cpp", "nb_win_playing.cpp", "test_win_playing.cpp", "nb_win_speech.cpp", "test_win_speech.cpp", "nb_win_pdf.cpp", "nb_win_screen.cpp", "test_win_screen.cpp") else "/std:c++17"
    return "/nologo", "/c", "/W4", "/WX", "/EHsc", standard, "/MT"


def run(*args: str, **kwargs) -> subprocess.CompletedProcess:
    print("+ " + " ".join(args), flush=True)
    return subprocess.run(args, cwd=ROOT, check=True, **kwargs)


def require_sources(library_only: bool = False) -> None:
    missing = [str(NATIVE / s) for s in HOST_SOURCES if not (ROOT / NATIVE / s).is_file()]
    if not library_only:
        missing += [str(TESTS / s) for _, _, extra, _ in TEST_TARGETS for s in extra
                    if not (ROOT / TESTS / s).is_file()]
    if missing:
        raise RuntimeError(
            "Missing Windows host sources (merge Lane A d3d11/dwrite and Lane B shell first):\n  "
            + "\n  ".join(missing)
        )


def toolchain() -> tuple[str, str, str]:
    cc = shutil.which("cl.exe")
    librarian = shutil.which("lib.exe")
    linker = shutil.which("link.exe")
    sdk_root = os.environ.get("WindowsSdkDir")
    sdk_version = os.environ.get("WindowsSDKVersion", "").rstrip("\\/")
    if not cc or not librarian or not linker or not sdk_root or not sdk_version:
        raise RuntimeError(
            "Open an x64 Visual Studio developer shell with cl.exe, lib.exe, link.exe "
            "and the Windows SDK on its configured paths."
        )
    for header in ("d3d11.h", "msctf.h", "uiautomationcore.h"):
        path = Path(sdk_root) / "Include" / sdk_version / "um" / header
        if not path.is_file():
            raise RuntimeError(f"Windows SDK header not found: {path}")
    print(f"Windows SDK {sdk_version}", flush=True)
    if msvc_version := os.environ.get("VCToolsVersion"):
        print(f"MSVC toolset {msvc_version}", flush=True)
    return cc, librarian, linker


def require_x64() -> None:
    arch = os.environ.get("VSCMD_ARG_TGT_ARCH") or os.environ.get("Platform") or ""
    if arch.lower() != "x64":
        raise RuntimeError(
            f"MSVC targets {arch or 'an unknown architecture'}; open an x64 developer shell "
            "(vcvars64.bat or VsDevCmd.bat -arch=x64)."
        )


def build_library_into(cc: str, librarian: str, build_root: Path) -> Path:
    """Build only the host library under build_root, with absolute paths and cwd=build_root."""
    out = build_root / OUT
    (out / "obj").mkdir(parents=True, exist_ok=True)
    objs = []
    for name in HOST_SOURCES:
        obj = out / "obj" / (Path(name).stem + ".obj")
        source = ROOT / NATIVE / name
        print(f"+ cl.exe {NATIVE / name}", flush=True)
        subprocess.run([cc, *cl_flags(source), f"/I{ROOT / NATIVE}", f"/Fo{obj}", str(source)],
                       cwd=build_root, check=True)
        objs.append(obj)
    lib = out / LIB.name
    lib.unlink(missing_ok=True)
    subprocess.run([librarian, "/nologo", f"/OUT:{lib}", *map(str, objs)],
                   cwd=build_root, check=True)
    print(f"Built {LIB}", flush=True)
    return lib


def compile_obj(cc: str, source: Path) -> Path:
    obj = OUT / "obj" / (source.stem + ".obj")
    (ROOT / obj).parent.mkdir(parents=True, exist_ok=True)
    run(cc, *cl_flags(source), f"/I{NATIVE}", f"/Fo{obj}", str(source))
    return obj


def build_library(cc: str, librarian: str) -> dict[str, Path]:
    objs = {s: compile_obj(cc, NATIVE / s) for s in HOST_SOURCES}
    (ROOT / LIB).unlink(missing_ok=True)
    run(librarian, "/nologo", f"/OUT:{LIB}", *(str(o) for o in objs.values()))
    print(f"Built {LIB}", flush=True)
    return objs


def build_and_run_test(cc: str, linker: str, objs: dict[str, Path], name: str,
                       lane_sources: tuple[str, ...], extra: tuple[str, ...], marker: str) -> None:
    test_objs = [objs[s] for s in lane_sources]
    test_objs += [compile_obj(cc, TESTS / s) for s in extra]
    exe = OUT / f"{name}.exe"
    run(linker, "/nologo", "/SUBSYSTEM:CONSOLE", f"/OUT:{exe}",
        "/MANIFEST:EMBED", f"/MANIFESTINPUT:{NATIVE / 'views.manifest'}",
        *(str(o) for o in test_objs), *SYSTEM_LIBS)
    result = run(str(ROOT / exe), stdout=subprocess.PIPE, text=True)
    print(result.stdout, end="", flush=True)
    if marker not in result.stdout:
        raise RuntimeError(f"{name}.exe did not print {marker}")


def build_and_run_tests(cc: str, linker: str, objs: dict[str, Path]) -> None:
    """Run every target, so one failure does not hide the next one."""
    failed = []
    for target in TEST_TARGETS:
        try:
            build_and_run_test(cc, linker, objs, *target)
        except (RuntimeError, subprocess.CalledProcessError) as error:
            print(f"{getattr(error, 'stdout', None) or ''}{target[0]}: {error}", flush=True)
            failed.append(target[0])
    if failed:
        raise RuntimeError(f"Failed Windows tests: {', '.join(failed)}")


def build_example(env: dict[str, str], example: str = EXAMPLE) -> Path:
    package = package_id(example)
    build = run(
        "moon", "build", "--target", "native", "--release", "--deny-warn",
        "--output-json", example, env=env, stdout=subprocess.PIPE, text=True,
    )
    for line in build.stdout.splitlines():
        if line.startswith("{"):
            message = json.loads(line)
            if (message.get("$message_type") == "artifact"
                    and message.get("package") == package
                    and message.get("target_backend") == "native"):
                return Path(message["path"])
        print(line, flush=True)
    raise RuntimeError(f"MoonBit did not report a native executable for {package}")


def run_example(exe: Path, *args: str) -> bytes:
    return run(str(exe), *args, stdout=subprocess.PIPE).stdout


def verify_example(exe: Path, gates: Path) -> None:
    smoke = run_example(exe, "--ci-smoke").decode("utf-8", "replace")
    print(smoke, end="", flush=True)
    if CI_SMOKE_MARKER not in smoke:
        raise RuntimeError(f"--ci-smoke did not print {CI_SMOKE_MARKER}")
    for script in SCRIPTS:
        out = run_example(gates, "--script", script)
        print(f"--script {script}: {len(out)} bytes", flush=True)
        if script == CORE_SCRIPT:
            if run_example(gates, "--script", script) != out:
                raise RuntimeError(f"--script {script} output differs between two runs")
            print(f"--script {script} is byte-identical across two runs ({len(out)} bytes)")


def package_kit(exe: Path, probe: Path, output: Path) -> None:
    files = {"NativeBit.exe": exe, "focus_probe.exe": probe}
    for name in ("LICENSE", "docs/windows-acceptance.md", "scripts/windows_acceptance.py",
                 "bench/electron-baseline/package.json", "bench/electron-baseline/main.js",
                 "bench/electron-baseline/preload.js", "bench/electron-baseline/renderer.js",
                 "bench/electron-baseline/index.html"):
        files[name] = ROOT / name
    output.parent.mkdir(parents=True, exist_ok=True)
    sums = []
    with zipfile.ZipFile(output, "w") as archive:
        for name, source in sorted(files.items()):
            data = source.read_bytes()
            sums.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")
            archive.writestr(zipfile.ZipInfo(name), data, compress_type=zipfile.ZIP_DEFLATED)
        archive.writestr(zipfile.ZipInfo("SHA256SUMS"), "".join(sums))


def verify_workloads(exe: Path) -> None:
    smoke = subprocess.run([exe, "--bench-smoke"], cwd=exe.parent, check=True,
                           stdout=subprocess.PIPE, timeout=90).stdout
    if b"WIN_BENCH_SMOKE_PASS" not in smoke or b"BENCH_JSON:" in smoke:
        raise RuntimeError("WARP must complete W1/W2/W5 without publishing live timings")
    print(smoke.decode("utf-8", "replace"), end="", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--build-only", action="store_true",
                      help="Only build _build/windows/libnb_host_win.lib")
    parser.add_argument("--build-root", type=Path,
                        help="With --build-only: existing directory that receives _build/windows "
                             "(nothing is written into this checkout)")
    mode.add_argument("--package", action="store_true",
                      help="Build and check the standalone Windows x64 acceptance ZIP")
    mode.add_argument("--present-probe", action="store_true",
                      help="Record DXGI frame statistics on one physical Windows display")
    mode.add_argument("--focus-probe", action="store_true",
                      help="Open the workbench and a second HWND for manual mixed-DPI IME checks")
    args = parser.parse_args()
    if args.build_root is not None and not args.build_only:
        parser.error("--build-root requires --build-only")

    try:
        source = Path(__file__).resolve()
        compile(source.read_text(encoding="utf-8"), str(source), "exec")
        if sys.platform != "win32":
            if args.build_only:
                raise RuntimeError("--build-only requires Windows x64 with MSVC")
            if args.focus_probe or args.present_probe or args.package:
                raise RuntimeError("Windows probes and packaging require Windows x64")
        if args.build_root is not None:
            # Library only: no MoonBit, examples or tests, and no process runs in this checkout.
            build_root = args.build_root.resolve()
            if not build_root.is_dir():
                raise RuntimeError(f"--build-root is not an existing directory: {build_root}")
            require_sources(library_only=True)
            cc, librarian, _ = toolchain()
            require_x64()
            build_library_into(cc, librarian, build_root)
            return 0
        run("moon", "version")
        if sys.platform != "win32":
            run("moon", "check", "--deny-warn", "--target", "native", *MOON_PACKAGES)
            print("MoonBit type check passed. MSVC, D3D11 WARP, TSF and UIA require Windows x64.")
            return 0

        require_sources()
        cc, librarian, linker = toolchain()
        objs = build_library(cc, librarian)
        if args.build_only:
            return 0
        if args.present_probe:
            from windows_acceptance import present_probe
            present_probe(build_example(dict(os.environ, MOON_CC=cc)), ROOT / OUT)
            return 0
        probe = OUT / "focus_probe.exe"
        obj = compile_obj(cc, TESTS / "focus_probe.cpp")
        run(linker, "/nologo", "/SUBSYSTEM:CONSOLE", f"/OUT:{probe}", str(obj), "user32.lib")
        if args.focus_probe:
            from windows_acceptance import focus_probe
            exe = build_example(dict(os.environ, MOON_CC=cc))
            return focus_probe(exe, ROOT / probe)
        build_and_run_tests(cc, linker, objs)
        # Keep the host library's platform-specific link flags out of the SDK package.
        links = subprocess.list2cmdline([
            str(ROOT / LIB), *SYSTEM_LIBS, "/MANIFEST:EMBED", f"/MANIFESTINPUT:{ROOT / NATIVE / 'views.manifest'}",
        ])
        run("moon", "test", "--target", "native", "--release", "--deny-warn", *HOST_PACKAGES,
            env=dict(os.environ, MOON_CC=cc, LINK=links))
        exe = build_example(dict(os.environ, MOON_CC=cc))
        verify_example(exe, build_example(dict(os.environ, MOON_CC=cc), GATES))
        if args.package:
            output = ROOT / "_build/dist/NativeBit-windows-x64-acceptance.zip"
            package_kit(exe, ROOT / probe, output)
            with tempfile.TemporaryDirectory() as staging:
                with zipfile.ZipFile(output) as archive:
                    archive.extractall(staging)
                verify_workloads(Path(staging) / "NativeBit.exe")
                run(sys.executable, str(Path(staging) / "scripts/windows_acceptance.py"), "--help")
            print(f"Acceptance kit: {output}")
        else:
            verify_workloads(exe.resolve())
        print("Windows host build and verification passed.")
        return 0
    except (OSError, RuntimeError, ValueError, SyntaxError,
            subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        if isinstance(error, subprocess.CalledProcessError) and error.stdout:
            out = error.stdout
            print(out.decode("utf-8", "replace") if isinstance(out, bytes) else out,
                  file=sys.stderr)
        print(f"build_windows_host: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

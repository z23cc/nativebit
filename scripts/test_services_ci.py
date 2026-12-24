"""Test the foreground pump and shell only on disposable GitHub runners."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

from build_windows_host import LIB, SYSTEM_LIBS


def oversize(exe, cwd):
    import ctypes
    import winreg

    volume = ctypes.create_unicode_buffer(64)
    if not ctypes.windll.kernel32.GetVolumeNameForVolumeMountPointW(Path(cwd).anchor, volume, len(volume)):
        raise ctypes.WinError()
    start = volume.value.index("{")
    path = r"Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume" + "\\" + volume.value[start:start+38]
    user = winreg.HKEY_CURRENT_USER
    access = winreg.KEY_QUERY_VALUE | winreg.KEY_SET_VALUE
    try:
        key = winreg.OpenKey(user, path, 0, access)
        created = False
    except FileNotFoundError:
        key = winreg.CreateKeyEx(user, path, 0, access)
        created = True
    with key:
        old = {}
        try:
            for name, value in [("MaxCapacity", 1), ("NukeOnDelete", 0)]:
                try:
                    previous = winreg.QueryValueEx(key, name)
                except FileNotFoundError:
                    previous = None
                winreg.SetValueEx(key, name, 0, winreg.REG_DWORD, value)
                old[name] = previous
                assert winreg.QueryValueEx(key, name) == (value, winreg.REG_DWORD)
            print("[services] MaxCapacity=1 MiB NukeOnDelete=0 file=20 MiB", flush=True)
            # Start a fresh process after changing the volume settings.
            subprocess.run([exe, "oversize"], check=True, cwd=cwd, timeout=60)
        finally:
            for name, previous in old.items():
                if previous is None:
                    winreg.DeleteValue(key, name)
                else:
                    winreg.SetValueEx(key, name, 0, previous[1], previous[0])
            if created and winreg.QueryInfoKey(key)[:2] == (0, 0):
                winreg.DeleteKey(user, path)


def main():
    root = Path(__file__).resolve().parents[1]
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("requires a hosted GitHub runner")
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as cwd:
        subprocess.run(["moon", "test", "--target", "native", "--deny-warn",
                        "packages/nativebit/platform/services/store"], cwd=root, check=True)
        probe = Path(cwd) / "secret.exe"
        if sys.platform == "win32":
            # The D2D target only writes to memory, even if a real printer is installed.
            subprocess.run(["moon", "run", "--target", "native", "tests/print_stream"], cwd=root, check=True)
            (Path(cwd) / "pages.bin").write_bytes((root / "_build/pages.bin").read_bytes())
            control = Path(cwd) / "control.exe"
            subprocess.run(["cl", "/std:c++17", "/EHsc", "/MT", root / "tests/pdf_suite/stream.cpp",
                            root / LIB, *SYSTEM_LIBS, "/Fe:" + str(control)], cwd=cwd, check=True)
            subprocess.run([control], cwd=cwd, check=True, timeout=30)
            with zipfile.ZipFile(Path(cwd) / "result.xps") as xps:
                pages = [xps.read(f) for f in xps.namelist() if f.lower().endswith(".fpage")]
                assert len(pages) == 2 and all(b"Path" in page for page in pages), xps.namelist()
            print("D2D_PRINT_STREAM_PASS pages=2")
            compile_secret = ["cl", "/std:c++17", "/EHsc", "/MT", root / "tests/services/test_secrets.cpp",
                              root / LIB, *SYSTEM_LIBS, "/Fe:" + str(probe)]
        else:
            compile_secret = ["clang", "-fobjc-arc", "-fmodules", root / "tests/services/test_secrets.m",
                              "-framework", "Foundation", "-framework", "Security", "-o", probe]
        subprocess.run(compile_secret, cwd=cwd, check=True)
        subprocess.run([probe], cwd=cwd, timeout=30, check=True)
        source = root / "tests/services/system.cpp"
        exe = Path(cwd) / "services.exe"
        if sys.platform == "win32":
            build = ["cl", "/std:c++17", "/EHsc", "/MT", "/D_CRT_SECURE_NO_WARNINGS",
                     source, root / LIB, *SYSTEM_LIBS, "/Fe:" + str(exe)]
        else:
            build = ["clang++", "-std=c++17", "-x", "objective-c++", source, "-x", "none", root / "_build/macos/libnb_host_macos.a", "-o", exe]
            for name in "Foundation AppKit Metal QuartzCore CoreText CoreGraphics ImageIO UniformTypeIdentifiers".split():
                build.extend(["-framework", name])
        subprocess.run(build, check=True, cwd=cwd)
        if sys.platform == "win32":
            # Like a packaged app, take just the EXE, leaving any linker sidecar behind.
            package = Path(cwd) / "packaged"
            package.mkdir()
            exe = exe.rename(package / exe.name)
        try:
            subprocess.run([exe], check=True, cwd=cwd, timeout=60)
        finally:
            if sys.platform == "win32":
                oversize(exe, cwd)


if __name__ == "__main__":
    main()

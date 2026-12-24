"""Hosted runners only. Use a fresh identity and throwaway processes on both hosts."""
import csv
import os
import socket
import subprocess as sp
import sys
import tempfile
import time
import uuid
from pathlib import Path

from build_windows_host import LIB, SYSTEM_LIBS


def probe(exe):
    key = "nb" + uuid.uuid4().hex
    peers = []

    def launch(*args, single=True, **env):
        p = sp.Popen([exe, *args], stdin=sp.PIPE, stdout=sp.PIPE, cwd=exe.parent,
                     env=dict(os.environ, NB_TEST_KEY=key if single else "", **env))
        peers.append(p)
        return p

    def line(p):
        result = p.stdout.readline()
        assert result, p.poll()
        return result.strip().decode()

    def send(p, data):
        p.stdin.write(data)
        p.stdin.flush()

    def take(p):
        send(p, b"?")
        return bytes.fromhex(line(p)).decode("utf-16-le")

    def close(p):
        p.stdin.close()
        assert p.wait(5) == 0

    def primary(p):
        assert line(p) == "primary"
        return p

    def forward(*args):
        p = launch(*args)
        assert line(p) == "secondary"
        close(p)

    try:
        first, second = [launch(arg, NB_RACE="1") for arg in ("first", "second")]
        for p in (first, second):
            assert line(p) == "ready"
        for p in (first, second):
            send(p, b"!")
        roles = [line(first), line(second)]
        assert sorted(roles) == ["primary", "secondary"], roles
        owner = (first, second)[roles.index("primary")]
        cwd = take(owner).split("\0")[0]
        assert Path(cwd[1:]).samefile(exe.parent), cwd
        assert take(owner) == cwd + "\0" + ("second" if owner == first else "first")
        assert not take(owner)
        for _ in range(2):
            other = primary(launch("separate", single=False))
            assert take(other) == cwd + "\0separate"
            close(other)
        assert not take(owner)
        print("[launch] simultaneous election, acknowledged argv/cwd, opt-out passed", flush=True)
        if sys.platform == "win32":
            import ctypes
            sid = next(csv.reader([sp.check_output(["whoami", "/user", "/fo", "csv", "/nh"]).decode(errors="replace")]))[-1]
            path = "\\\\.\\pipe\\NativeBit-" + sid + "-" + key
            kernel = ctypes.windll.kernel32
            kernel.CreateFileW.restype = ctypes.c_void_p

            def connect(flags):
                for _ in range(100):
                    fd = kernel.CreateFileW(path, 0xc0000000, 0, None, 3, flags, None)
                    if fd != ctypes.c_void_p(-1).value:
                        return ctypes.c_void_p(fd)
                    time.sleep(.02)
                raise ctypes.WinError()

            anon = connect(0x100000)  # SECURITY_SQOS_PRESENT | SECURITY_ANONYMOUS
            size = ctypes.c_ulong()
            kernel.WriteFile(anon, b"\x02\0\0\0X\0", 6, ctypes.byref(size), None)
            kernel.CloseHandle(anon)
            idle = connect(0)
        else:
            directory = Path(sp.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()) / "nb-launch"
            assert directory.stat().st_mode & 0o777 == 0o700
            assert directory.stat().st_uid == os.getuid()
            path = str(directory / ("s-" + key))
            idle = socket.socket(socket.AF_UNIX)
            idle.connect(path)
        t = time.monotonic()
        forward("--nb-url", "web+notes://warm")
        assert time.monotonic() - t < 5
        if sys.platform == "win32":
            kernel.CloseHandle(idle)
        else:
            idle.close()
        forward("--nb-file", "some file.txt")
        forward("--nb-task", "42")
        assert take(owner) == cwd + "\0--nb-url\0web+notes://warm"
        assert take(owner) == cwd + "\0--nb-file\0some file.txt"
        assert take(owner) == cwd + "\0--nb-task\0" + "42"
        cold = primary(launch("--nb-task", "42", single=False))
        assert take(cold) == cwd + "\0--nb-task\0" + "42"
        close(cold)
        assert not take(owner)
        print("[launch] silent client timed out, warm FIFO passed", flush=True)
        owner.kill()
        owner.wait(5)
        owner = primary(launch())
        assert not take(owner)
        for i in range(64):
            forward(str(i))
        fallback = primary(launch("retry"))
        assert take(fallback) == cwd + "\0retry"
        close(fallback)
        for i in range(64):
            assert take(owner) == cwd + "\0" + str(i)
        assert take(owner) == "!" and not take(owner)
        close(owner)
        print("[launch] crash recovery, overflow and unacknowledged local start passed", flush=True)
        (exe.parent / "notes.txt").write_text("CI")
        app = primary(launch(single=False, NB_APPKIT="1", NB_TASKS="1"))
        assert line(app) == "RECENTS_PASS"
        if sys.platform == "darwin":
            assert [take(app) for _ in range(4)] == ["uweb+notes://one", "f/a b\0/second", "r", "v"]
            assert take(app) == "t42"
            (directory / ("l-" + key)).unlink()
            print("[launch] AppKit delegate cold URL, paths and reopen passed", flush=True)
        close(app)
        print("[launch] recents and tasks passed", flush=True)
    finally:
        for p in peers:
            if p.poll() is None:
                p.kill()
                p.wait()


def main():
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("requires a hosted GitHub runner")
    root = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"]) as cwd:
        exe = Path(cwd) / "launch.exe"
        source = root / "tests/services/launch.cpp"
        if sys.platform == "win32":
            build = ["cl", "/std:c++17", "/EHsc", "/MT", "/D_CRT_SECURE_NO_WARNINGS", source,
                     root / LIB, *SYSTEM_LIBS, "/Fe:" + str(exe)]
        else:
            build = ["clang++", "-std=c++17", "-fobjc-arc", "-x", "objective-c++", source, "-x", "none",
                     root / "_build/macos/libnb_host_macos.a", "-o", exe]
            for name in "Foundation AppKit Metal QuartzCore CoreText CoreGraphics ImageIO UniformTypeIdentifiers".split():
                build.extend(["-framework", name])
        sp.run(build, check=True, cwd=cwd)
        probe(exe)


if __name__ == "__main__":
    main()

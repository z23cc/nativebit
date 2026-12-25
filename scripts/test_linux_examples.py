"""Exercise the extracted programs against both compositors, sharing the CI host object."""

import os
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

from package_linux_examples import examples

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    package = root / "apps.tar.gz"
    examples(package, test_host=Path(sys.argv[1]))
    with tarfile.open(package) as bundle:
        bundle.extractall(root, filter="data")
    apps = root / "nativebit"
    links = subprocess.check_output(["readelf", "-d", apps / "counter"])
    for library in (b"libwebkitgtk", b"libsoup", b"libpulse", b"libsndfile", b"libgst", b"libspeechd", b"libasound"):
        assert library not in links, links
    probe = subprocess.check_output([apps / "counter", "--probe"], text=True)
    assert "NATIVEBIT_PROBE_OK count=1" in probe
    for name in ("gallery", "logviewer", "explorer"):
        output = subprocess.check_output([apps / name, "--probe"], timeout=30, text=True)
        assert "NATIVEBIT_PROBE_OK" in output, output
    for backend in ("x11", "wayland"):
        prefix = ["dbus-run-session", "--"]
        if backend == "x11":
            prefix.extend(["xvfb-run", "-a"])
        for args in (["counter"], ["gallery"], ["logviewer"], ["explorer"], ["catalog"], ["catalog", "--workbench"]):
            command = [*prefix, f"./{args[0]}", *args[1:], "--smoke"]
            output = subprocess.check_output(command, cwd=apps, timeout=30, text=True,
                                             env=dict(os.environ, GDK_BACKEND=backend))
            assert "NATIVEBIT_SMOKE_OK" in output, output
            print("LINUX_ARCHIVE_PASS", backend, *args)

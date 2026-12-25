"""Use the pinned SDK and Runtime on Windows CI, with and without the loader."""
import ctypes
from pathlib import Path
import re
import subprocess
import tempfile
import updates
from webview2_fixture import fetch_loader, install_runtime, ROOT

native = ROOT / "platform/windows/native"
with tempfile.TemporaryDirectory(prefix="NativeBit long folder ") as folder:
    out = Path(folder).resolve()
    exe = out / "profile loader test.exe"
    subprocess.run(["cl", "/nologo", "/W4", "/WX", "/MT", "/EHsc", "/std:c++17", f"/I{native}",
                    f"/Fe:{exe}", native / "nb_win_web_loader.cpp", native / "tests/test_win_web_loader.cpp",
                    "ole32.lib", "uuid.lib", "shell32.lib", "user32.lib"], cwd=out, check=True)
    subprocess.run([exe], cwd=out, check=True)
    fetch_loader(out)
    import sys
    code = "import ctypes; v=ctypes.c_wchar_p(); exit(int(ctypes.WinDLL(r'" + str(out / "WebView2Loader.dll") + "').GetAvailableCoreWebView2BrowserVersionString(None,ctypes.byref(v))!=0))"
    if subprocess.run([sys.executable, "-c", code], cwd=out).returncode:
        install_runtime(out)
    short = ctypes.create_unicode_buffer(32768)
    assert ctypes.windll.kernel32.GetShortPathNameW(str(exe), short, len(short))
    profiles = []
    for program, mode in [(str(exe), "private"), (short.value, "normal"), (str(exe), "normal")]:
        print("starting", program, flush=True)
        proc = subprocess.run([program, mode], cwd=out, stdout=subprocess.PIPE, text=True, timeout=45)
        print(proc.stdout, flush=True)
        proc.check_returncode()
        match = re.search(r"profile=(.+)", proc.stdout)
        assert match
        profiles.append(Path(match[1]))
    assert profiles[1].samefile(profiles[2]) and profiles[0] != profiles[1]
    assert len(profiles[1].name) < 60
    print("same profile", profiles[1], "distinct short path", short.value != str(exe))
    # An app that updates itself has the loader in its versioned folder only.
    folder = out / "assets-0123456789abcdef"
    folder.mkdir()
    (out / "WebView2Loader.dll").rename(folder / "WebView2Loader.dll")
    updates.windows_resource(exe, {(10, 30001): "\0".join(["App", "1.0.0", "1", "id", folder.name]).encode("utf-16-le")})
    subprocess.run([exe, "normal"], cwd=out, check=True, timeout=45)

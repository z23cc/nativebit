"""The pinned WebView2 loader and the Runtime for the Windows tests. Applications bring their own."""
import hashlib
import os
from pathlib import Path
import subprocess
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SDK = "1.0.3537.50"
DIGEST = "5ea526bbd728adda0da4d31219267e96460494a427e4894c4e09d9f320f4b9aa"


def fetch_loader(out):
    package = out / "sdk.zip"
    urllib.request.urlretrieve(
        f"https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/{SDK}/microsoft.web.webview2.{SDK}.nupkg",
        package,
    )
    if hashlib.sha256(package.read_bytes()).hexdigest() != DIGEST:
        raise RuntimeError("WebView2 SDK digest mismatch")
    with zipfile.ZipFile(package) as sdk:
        (out / "WebView2Loader.dll").write_bytes(sdk.read("build/native/x64/WebView2Loader.dll"))


def install_runtime(out):
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise RuntimeError("Evergreen Runtime missing; installation is CI-only")
    print("Installing Microsoft's Evergreen Runtime on this runner")
    setup = out / "MicrosoftEdgeWebview2Setup.exe"
    urllib.request.urlretrieve("https://go.microsoft.com/fwlink/p/?LinkId=2124703", setup)
    subprocess.run(["powershell", "-NoProfile", "-Command",
        "$s=Get-AuthenticodeSignature .\\MicrosoftEdgeWebview2Setup.exe; "
        "if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation,') {exit 1}"
    ], check=True, cwd=out)
    subprocess.run([setup, "/silent", "/install"], check=True, timeout=180)

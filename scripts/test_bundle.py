"""Exercise real icon resources and asset lookup without opening a window."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import wave
import zipfile
import zlib

import bundle
import nativebit
import updates


def png(w=1024, h=1024):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    pixels = (b"\0" + b"\x26\x62\xdc" * w) * h
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))


PROBE = r'''
///|
#borrow(path)
extern "C" fn probe(path : String, n : Int) -> Int = "asset_probe"

///|
fn main {
  let info = @desktop.app_info().unwrap()
  for name in ["font/Regular.ttf", "sample sound.wav"] {
    let path = @launch.asset(name, info~).unwrap()
    println(path)
    println(probe(path, path.length()))
  }
}
'''

STUB = r'''
#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#ifdef _WIN32
#include <windows.h>
int32_t asset_probe(uint16_t *path, int32_t n) {
  for (int side = 16; side <= 256; side *= 16) {
    HICON h = LoadImageW(GetModuleHandleW(NULL), MAKEINTRESOURCEW(1), IMAGE_ICON, side, side, 0);
    ICONINFO icon;
    BITMAP bm;
    if (!h || !GetIconInfo(h, &icon) || !GetObjectW(icon.hbmColor, sizeof bm, &bm)
        || bm.bmWidth != side || bm.bmHeight != side) return -2;
    DeleteObject(icon.hbmColor);
    DeleteObject(icon.hbmMask);
    DestroyIcon(h);
  }
  wchar_t buf[32768];
  if (n >= 32768) return -1;
  memcpy(buf, path, n*2);
  buf[n] = 0;
  FILE *f = _wfopen(buf, L"rb");
#else
#include <CoreFoundation/CoreFoundation.h>
int32_t asset_probe(uint16_t *path, int32_t n) {
  char buf[4096];
  CFStringRef s = CFStringCreateWithCharacters(NULL, path, n);
  if (!CFStringGetFileSystemRepresentation(s, buf, sizeof buf)) return -1;
  CFRelease(s);
  FILE *f = fopen(buf, "rb");
#endif
  if (!f) return -1;
  fseek(f, 0, SEEK_END);
  int32_t size = (int32_t)ftell(f);
  fclose(f);
  return size;
}
'''


READER = r"""
#include "stage.c"
int main(void) {
    unsigned char buf[16384];
    if (fread(buf,1,32,stdin)!=32) return 1;
    int64_t h=nb_stage_new(buf,(uint8_t *)"1.0.0",5);
    if (h==0 || h==-1) return 2;
    size_t n;
    while ((n=fread(buf,1,sizeof buf,stdin))) if (!nb_stage_write(h,buf,(int)n)) return 3;
    if (!nb_stage_finish(h)) return 4;
    int result=0;
    while (!(result=nb_stage_poll(h,buf))) {
#ifdef _WIN32
        Sleep(1);
#else
        usleep(1000);
#endif
    }
#ifndef _WIN32
    // The unpacked fixture is ad hoc. Validation must refuse it after extraction.
    if (result==-4) {
        uint8_t *meta=((Stage *)(intptr_t)h)->meta;
        fwrite(meta,1,strnlen((char *)meta,16384),stdout);
        result=0;
    } else if (result>0) return 9;
#else
    if (result>0) fwrite(buf,1,result,stdout);
#endif
    nb_stage_drop(h);
    return result<0?-result+4:0;
}
"""


class BundleTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.project = self.root / "project"
        nativebit.new(self.project, "counter")
        self.src = self.project / "My files"
        (self.src / "font").mkdir(parents=True)
        shutil.copyfile(nativebit.SDK / "apps/catalog/fonts/Regular.ttf", self.src / "font/Regular.ttf")
        with wave.open(str(self.src / "sample sound.wav"), "wb") as f:
            f.setparams((1, 2, 8000, 0, "NONE", ""))
            f.writeframes(bytes(800))
        self.icon = self.project / "icon.png"
        self.icon.write_bytes(png())
        self.marker = self.project / "nativebit.json"
        self.marker.write_text(json.dumps(dict(format=1, app=dict(icon="icon.png"), assets="My files",
            updates=dict(feed="https://example.org/release.json", publicKey="049696b8a909fe9da9d83a0c0f223653ed2311408d649106ff93c312219a01ff8868a9413c4e7c499068dc1d0e6c14df8536df52db6988bc8f9b4b5521dfb69efd"))))
        self.out = self.root / "output"

    @unittest.skipUnless(sys.platform == "darwin" and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted",
                         "disposable macOS runner only")
    def test_signed_dmg(self):
        import ctypes
        import secrets
        import shlex
        import package_app
        def run(*cmd):
            result = subprocess.run(cmd, capture_output=True, cwd=self.root, stdin=subprocess.DEVNULL)
            self.assertEqual(result.returncode, 0, Path(cmd[0]).name)
            return result.stdout

        search = ("security", "list-keychains", "-d", "user")
        before = run(*search)
        old = shlex.split(before.decode())
        def restore():
            run(*search, "-s", *old)
            self.assertEqual(run(*search), before)

        chain = self.root / "private.keychain-db"
        password = secrets.token_hex(20)
        security = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
        ref = ctypes.c_void_p()
        self.assertEqual(security.SecKeychainCreate(os.fsencode(chain), len(password), password.encode(),
                                                   False, None, ctypes.byref(ref)), 0)
        self.addCleanup(lambda: self.assertEqual(security.SecKeychainDelete(ref), 0))
        (self.root / "openssl.cnf").write_text("""[req]
prompt = no
distinguished_name = dn
x509_extensions = sign
[dn]
CN = NativeBit temporary signing test
[sign]
basicConstraints = critical,CA:TRUE
keyUsage = critical,digitalSignature,keyCertSign
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
""")
        run("/usr/bin/openssl", "req", "-newkey", "rsa:2048", "-x509", "-sha256", "-nodes", "-days", "1",
            "-config", "openssl.cnf", "-keyout", "key", "-out", "cert")
        identity = hashlib.sha1(run("/usr/bin/openssl", "x509", "-in", "cert", "-outform", "DER")).hexdigest().upper()
        run("/usr/bin/openssl", "pkcs12", "-export", "-in", "cert", "-inkey", "key",
            "-out", "test.p12", "-passout", "pass:" + password)
        run("security", "import", "test.p12", "-k", chain, "-P", password, "-T", "/usr/bin/codesign")
        run("security", "unlock-keychain", "-p", password, chain)
        run("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", password, chain)

        # macOS 26 also searches the user list when codesign gets an explicit keychain.
        self.addCleanup(restore)
        run(*search, "-s", chain, *old)
        hashes = run("security", "find-identity", "-p", "codesigning", chain)
        self.assertIn(identity.encode(), hashes)
        self.assertNotIn(identity.encode(), run("security", "find-identity", "-v", "-p", "codesigning", chain))
        (self.root / "main.c").write_text("int main(void) { return 0; }")
        run("clang", "main.c", "-o", "fixture")
        self.out.mkdir()
        package_app.stage_macos(self.out, self.root / "fixture", "counter", nativebit.launch_config(self.project)["app"])
        app = self.out / "counter.app"
        image = app.with_suffix(".dmg")
        tool = package_app.release_tool
        def offline(cmd, *args):
            if cmd == "/usr/bin/xcrun":
                return b'{"status":"Accepted"}'
            if "--timestamp" in args:
                args = ["--keychain", chain, *("--timestamp=none" if a == "--timestamp" else a for a in args)]
                # Only this fixture uses the temporary identity. Keep codesign diagnostics here.
                return subprocess.run([cmd, *args], check=True, stdin=subprocess.DEVNULL).stdout
            return tool(cmd, *args)
        with patch.object(package_app, "release_tool", offline):
            package_app.strip_and_sign(app / "Contents/MacOS/counter", app, identity)
            package_app.disk_image(app, identity, ("test", "", "", ""))
        run("hdiutil", "verify", image)
        for target in (app, image):
            run("codesign", "--verify", "--strict", f'-R=certificate leaf = H"{identity}"', target)
        self.assertNotIn(os.fsencode(image), run("hdiutil", "info", "-plist"))
        print("SIGNED_DMG_PASS private keychain, untrusted certificate, offline timestamp and notary")

    @unittest.skipUnless(sys.platform == "win32" and os.getenv("RUNNER_ENVIRONMENT") == "github-hosted",
                         "disposable Windows runner only")
    def test_signed_msix(self):
        import package_app
        import uuid
        store = "NativeBit" + uuid.uuid4().hex
        def ps(code):
            script = "$ErrorActionPreference='Stop'\n$name=$env:NB_TEST_STORE\n" + code
            return subprocess.check_output(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script],
                                           cwd=self.out, env=dict(os.environ, NB_TEST_STORE=store)).decode().strip()
        self.out.mkdir()
        (self.root / "main.c").write_text("int main(void) { return 0; }")
        subprocess.run(["cl", "/nologo", "main.c", f"/Fe{self.out / 'counter.exe'}"], cwd=self.root, check=True)
        self.addCleanup(ps, r"""
        if ([Security.Cryptography.CngKey]::Exists($name)) { [Security.Cryptography.CngKey]::Open($name).Delete() }
        $key = "HKCU:\Software\Microsoft\SystemCertificates\$name"
        if (Test-Path $key) { Remove-Item $key -Recurse -Force }
        """)
        identity = ps(r"""
        $key = [Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::Rsa, $name)
        $rsa = [Security.Cryptography.RSACng]::new($key)
        $req = [Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$name", $rsa,
            [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $oids = [Security.Cryptography.OidCollection]::new()
        [void]$oids.Add([Security.Cryptography.Oid]::new("1.3.6.1.5.5.7.3.3"))
        $req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($oids,$true))
        $cert = $req.CreateSelfSigned([DateTimeOffset]::Now.AddMinutes(-5),[DateTimeOffset]::Now.AddDays(1))
        $store = [Security.Cryptography.X509Certificates.X509Store]::new($name, "CurrentUser")
        $store.Open("ReadWrite")
        $store.Add($cert)
        $store.Close()
        $cert.Thumbprint
        """)
        self.assertRegex(identity, "^[A-F0-9]{40}$")
        tool = package_app.release_tool
        rejected = []
        def offline(cmd, *args):
            if cmd == "signtool.exe":
                if args[0] == "sign":
                    return tool(cmd, "sign", "/s", store, *args[1:])
                with self.assertRaises(ValueError):
                    tool(cmd, *args)  # The runner must not trust this certificate.
                rejected.append(args[-1].suffix)
                return
            return tool(cmd, *args)
        with patch.object(package_app, "release_tool", offline):
            package_app.windows_package(self.out / "counter.exe", nativebit.launch_config(self.project),
                                        identity, "CN=" + store)
        self.assertEqual(rejected, [".exe", ".msix"])
        with zipfile.ZipFile(self.out / "counter.msix") as z:
            self.assertEqual(z.read("counter.exe"), (self.out / "counter.exe").read_bytes())
            (self.out / "cms").write_bytes(z.read("AppxSignature.p7x")[4:])
        self.assertEqual(ps(r"""
        Add-Type -AssemblyName System.Security
        $cms = [Security.Cryptography.Pkcs.SignedCms]::new()
        $cms.Decode([IO.File]::ReadAllBytes((Resolve-Path cms).Path))
        $cms.CheckSignature($true)
        $cms.SignerInfos[0].Certificate.Thumbprint
        $exe = [Security.Cryptography.X509Certificates.X509Certificate]::CreateFromSignedFile((Resolve-Path counter.exe).Path)
        $exe.GetCertHashString()
        """).splitlines(), [identity, identity])
        print("SIGNED_MSIX_PASS real SignTool signatures, temporary store, untrusted chain rejected")

    def test_web_and_invalid_icon(self):
        self.out.mkdir()
        wasm = self.root / "app.wasm"
        wasm.write_bytes(b"test")
        nativebit.stage_web(self.out, self.project, wasm)
        html = (self.out / "index.html").read_text()
        self.assertIn('rel="apple-touch-icon"', html)
        self.assertIn('rel="icon"', html)
        self.assertEqual((self.out / "icon.png").read_bytes(), png())
        self.assertEqual(bundle.content_name(bundle.files(self.src)),
                         bundle.content_name(bundle.files(self.out / "assets")))
        for invalid in (png(16, 16), png(1024, 128), png()[:33], b"bad"):
            self.icon.write_bytes(invalid)
            with self.assertRaisesRegex(ValueError, "1024 x 1024 PNG"):
                nativebit.launch_config(self.project)

    def test_bad_names_links_and_limits(self):
        for invalid in ("/dir", "../dir", "C:/dir", "a\\b", "."):
            with self.assertRaises(ValueError):
                bundle.source(self.project, invalid)
        for bad in (".private", "bad#", "junk%", "aux.wav"):
            p = self.src / bad
            p.touch()
            with self.assertRaises(ValueError):
                bundle.files(self.src)
            p.unlink()
        if os.name != "nt":
            link = self.src / "link"
            link.symlink_to(self.icon)
            with self.assertRaises(ValueError):
                bundle.files(self.src)
            link.unlink()
        with patch.object(Path, "iterdir", return_value=[self.src/"font",self.src/"FONT"]):
            with self.assertRaisesRegex(ValueError,"colliding"):
                bundle.files(self.src)
        with (self.src / "huge").open("wb") as f:
            f.truncate(256 << 20)
        with self.assertRaisesRegex(ValueError, "256 MiB"):
            bundle.files(self.src)

    def test_folder_is_named_for_contents_and_paths(self):
        old = bundle.content_name(bundle.files(self.src))
        self.assertRegex(old, "^assets-[0-9a-f]{16}$")
        (self.src / "sample sound.wav").rename(self.src / "b.wav")
        renamed = bundle.content_name(bundle.files(self.src))
        self.assertNotEqual(old, renamed)
        (self.src / "b.wav").write_bytes(b"new")
        self.assertNotEqual(renamed, bundle.content_name(bundle.files(self.src)))

    @unittest.skipUnless(sys.platform in ("darwin","win32"),"desktop only")
    def test_real_package(self):
        target = "windows" if sys.platform == "win32" else "macos"
        entry = self.project / target
        pkg = entry / "moon.pkg"
        imports = '''import {
  "z23cc/nativebit/platform/services/launch" @desktop,
  "z23cc/nativebit/services/launch",
}
'''
        pkg.write_text(imports + pkg.read_text().split("}",1)[1].replace("options(",
                       'options(\n  "native-stub": ["asset_probe.c"],'))
        (entry / "probe.mbt").unlink(missing_ok=True)
        (entry / "main.mbt").write_text(PROBE)
        (entry / "asset_probe.c").write_text(STUB)
        subprocess.run([sys.executable, "-B", nativebit.SDK / "scripts/nativebit.py", "package",
                        self.project, "--target", target, "--out-dir", self.out], check=True)
        archive = self.root / "app.zip"
        if target == "windows":
            exe = self.out / "counter.exe"
            folder = bundle.content_name(bundle.files(self.src))
            assets = self.out / folder
            updates.archive(exe, archive)
            prefix = folder
        else:
            app = self.out / "counter.app"
            exe = app / "Contents/MacOS/counter"
            prefix = "Contents/Resources/assets"
            assets = app / prefix
            subprocess.run(["codesign","--verify","--strict",app],check=True)
            plist = plistlib.loads((app/"Contents/Info.plist").read_bytes())
            self.assertEqual(plist["CFBundleIconFile"],"AppIcon.icns")
            self.assertEqual((assets.parent/"AppIcon.icns").read_bytes()[:4], b"icns")
            with patch("updates.subprocess.run"):
                updates.archive(app, archive)
        result = subprocess.check_output([exe],encoding="utf-8").splitlines()
        print(result)
        with zipfile.ZipFile(archive) as z:
            for i, (name, src) in enumerate(bundle.files(self.src)):
                self.assertTrue((assets / name).samefile(Path(result[2*i])))
                self.assertEqual(int(result[2*i+1]),src.stat().st_size)
                self.assertEqual(z.read(f"{prefix}/{name}"),src.read_bytes())
        self.probe_staging(archive, prefix)
        if target == "windows":
            (assets / "sample sound.wav").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "contents changed"):
                updates.archive(exe, self.root / "other.zip")


    def probe_staging(self, archive, prefix):
        # Exercise the shipped native reader against a real package, then
        # independently rehash malformed ZIPs to reach the structural checks.
        src = nativebit.SDK / "packages/nativebit/platform/updates"
        probe = self.root / "probe.c"
        exe = self.root / "bin/probe.exe"
        exe.parent.mkdir()
        probe.write_text(READER)
        if os.name == "nt":
            with zipfile.ZipFile(archive) as z:
                version = json.loads(z.read("nativebit.update"))["version"]
            probe.write_text(READER.replace('"1.0.0",5',f'"{version}",{len(version)}').replace("int main(void) {", """#include <fcntl.h>
int main(void) {
    _setmode(_fileno(stdin),_O_BINARY); _setmode(_fileno(stdout),_O_BINARY);"""))
            subprocess.run(["cl", "/nologo", f"/I{src}", probe, "bcrypt.lib", f"/Fe{exe}"], cwd=self.root,check=True)
        else:
            subprocess.run(["clang","-Wall","-Werror","-I",src,probe,"-framework","CoreFoundation","-o",exe],check=True)

        def run(data, code=6, digest=None):
            result = subprocess.run([exe], input=(digest or hashlib.sha256(data).digest())+data,
                                    capture_output=True,timeout=20)
            self.assertEqual(result.returncode,code,result.stderr)
            self.assertFalse(list(self.root.rglob(".nb-update-*")))
            return result.stdout

        data = archive.read_bytes()
        self.assertEqual(json.loads(run(data,0))["feed"],"https://example.org/release.json")
        run(data,5,bytes(32))
        run(data[:-1])
        run(data.replace(b"sample sound.wav",b"../escapedxx.wav"))
        self.assertFalse((self.root / "escapedxx.wav").exists())
        with zipfile.ZipFile(archive) as z:
            files = [(i.filename,z.read(i)) for i in z.infolist()]
        for name in ["/a", ".x", "aux.txt", "a/../b", "font/regular.ttf", "FONT/Other.ttf", "font\\\\x", "a:stream"]:
            with zipfile.ZipFile(self.root/"test.zip","w") as z:
                for key,value in files:
                    z.writestr(key,value)
                z.writestr(prefix+"/"+name,b"x")
            run((self.root/"test.zip").read_bytes())
        for kind in ["link","compression","extra"]:
            with zipfile.ZipFile(self.root/"test.zip","w") as z:
                for key,value in files:
                    z.writestr(key,value)
                entry=zipfile.ZipInfo("extra" if kind=="extra" else prefix+"/other")
                if kind=="link": entry.external_attr=0o120777<<16
                if kind=="compression": entry.compress_type=zipfile.ZIP_DEFLATED
                z.writestr(entry,b"x")
            run((self.root/"test.zip").read_bytes())


if __name__ == "__main__":
    unittest.main()

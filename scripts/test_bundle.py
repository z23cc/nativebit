"""Exercise real icon resources and asset lookup without opening a window."""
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
        if target == "windows":
            (assets / "sample sound.wav").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "contents changed"):
                updates.archive(exe, self.root / "other.zip")


if __name__ == "__main__":
    unittest.main()

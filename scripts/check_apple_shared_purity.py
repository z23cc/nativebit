#!/usr/bin/env python3
"""Phase 4 Wave 1 CI Gate: `apple-shared-purity` (`docs/phase4-spec.md` §3.2).

1. Scans every .h/.m under `platform/apple/native/` (tests included) and fails on any reference to
   AppKit / Cocoa or AppKit-only classes (NSWindow, NSView, NSImage, NSColor, NSFont,
   NSBitmapImageRep, ...), in code and comments alike.
2. With --build-iossim: cross-compiles `platform/apple/native/*.m` for the iOS simulator with
   `-fobjc-arc -Wall -Wextra -Werror -O2`, archives `_build/iossim/libnb_apple_shared_iossim.a`,
   asserts every object is tagged LC_BUILD_VERSION platform IOSSIMULATOR, and links the
   `test_apple_shared_smoke` executable against it.
3. With --run-iossim (implies --build-iossim): runs that smoke executable on a booted simulator
   via `xcrun simctl spawn booted`.
"""

from __future__ import annotations

import argparse
import pathlib
import re
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
APPLE_DIR = REPO_ROOT / "platform" / "apple" / "native"
OUT_DIR = REPO_ROOT / "_build" / "iossim"
IOS_MIN = "17.0"

FORBIDDEN = re.compile(
    r"AppKit|Cocoa|UIKit|"
    r"\bNS(?:Window|View|Image|Color|Font|BitmapImageRep|Graphics|Screen|Application|App\b|"
    r"Event|Pasteboard|Menu|Panel|Responder|Bezier|Accessibility|Cursor|TextInput)\w*"
)

FLAGS = ["-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-O2"]
SHARED_FRAMEWORKS = [
    "-framework", "Foundation", "-framework", "Metal", "-framework", "QuartzCore",
    "-framework", "CoreText", "-framework", "CoreGraphics", "-framework", "ImageIO",
]


def scan_purity() -> int:
    files = sorted(p for p in APPLE_DIR.rglob("*") if p.suffix in (".h", ".m"))
    if not files:
        print(f"FAIL: no sources found under {APPLE_DIR}", file=sys.stderr)
        return 1
    bad = 0
    for path in files:
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            m = FORBIDDEN.search(line)
            if m:
                rel = path.relative_to(REPO_ROOT)
                print(f"FAIL: {rel}:{lineno}: forbidden UI-toolkit reference '{m.group(0)}'", file=sys.stderr)
                bad += 1
    if bad:
        return 1
    print(f"APPLE_SHARED_PURITY_OK ({len(files)} files, 0 AppKit references)")
    return 0


def run(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, cwd=REPO_ROOT, capture_output=True, text=True)
    if proc.returncode != 0 or proc.stderr.strip():
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"FAIL: {' '.join(cmd)} (exit {proc.returncode}, warnings/errors above)")
    return proc.stdout


def build_iossim() -> pathlib.Path:
    sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"]).strip()
    arch = run(["uname", "-m"]).strip()
    triple = f"{'arm64' if arch == 'arm64' else 'x86_64'}-apple-ios{IOS_MIN}-simulator"
    clang = ["xcrun", "-sdk", "iphonesimulator", "clang", "-target", triple, "-isysroot", sdk, *FLAGS]
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    objs: list[str] = []
    for src in sorted(APPLE_DIR.glob("*.m")):
        obj = OUT_DIR / f"{src.stem}.o"
        run([*clang, "-c", str(src.relative_to(REPO_ROOT)), "-o", str(obj.relative_to(REPO_ROOT))])
        load_cmds = run(["otool", "-l", str(obj)])
        if not re.search(r"^\s*platform\s+(7|IOSSIMULATOR)\s*$", load_cmds, re.MULTILINE):
            raise SystemExit(f"FAIL: {obj.name} is not tagged LC_BUILD_VERSION platform IOSSIMULATOR")
        objs.append(str(obj.relative_to(REPO_ROOT)))

    lib = OUT_DIR / "libnb_apple_shared_iossim.a"
    lib.unlink(missing_ok=True)
    run(["xcrun", "-sdk", "iphonesimulator", "libtool", "-static", "-D", "-o",
         str(lib.relative_to(REPO_ROOT)), *objs])

    smoke = OUT_DIR / "test_apple_shared_smoke"
    run([
        *clang, "-I.",
        "platform/apple/native/tests/test_apple_shared_smoke.m",
        "platform/apple/native/tests/nb_apple_test_stubs.m",
        str(lib.relative_to(REPO_ROOT)),
        *SHARED_FRAMEWORKS,
        "-o", str(smoke.relative_to(REPO_ROOT)),
    ])
    print(f"IOSSIM_BUILD_OK ({triple}, -Werror, 0 warnings): {lib.relative_to(REPO_ROOT)} + {smoke.relative_to(REPO_ROOT)}")
    return smoke


def run_iossim(smoke: pathlib.Path) -> None:
    proc = subprocess.run(
        ["xcrun", "simctl", "spawn", "booted", str(smoke)], cwd=REPO_ROOT, capture_output=True, text=True
    )
    sys.stdout.write(proc.stdout)
    sys.stderr.write(proc.stderr)
    if proc.returncode != 0 or "APPLE_SHARED_SMOKE_PASS" not in proc.stdout:
        raise SystemExit(f"FAIL: iOS simulator smoke run (exit {proc.returncode})")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--build-iossim", action="store_true", help="cross-compile and link for the iOS simulator")
    ap.add_argument("--run-iossim", action="store_true", help="also run the smoke binary on a booted simulator")
    args = ap.parse_args()

    if scan_purity() != 0:
        return 1
    if args.build_iossim or args.run_iossim:
        smoke = build_iossim()
        if args.run_iossim:
            run_iossim(smoke)
    return 0


if __name__ == "__main__":
    sys.exit(main())

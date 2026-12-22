#!/usr/bin/env python3
"""iOS-P1 probe build (`docs/phase4-spec.md` §2.3 / §4.2 / §6.2 P-IOS-1).

Builds the MoonBit `experiments/ios_probe` foreign library (real `@engine` + `@signal` + `@widgets` +
`@wb_app`) and the zero-AppKit `platform/apple/native/` layer into device (arm64-apple-ios) and
simulator (arm64-apple-ios-simulator) slices with the Xcode SDK clang only:

  1. `moon build --target native --release` emits one whole-program C file; moon's own archive
     (macOS mimalloc + simdutf objects) is never used.
  2. Runtime C: runtime.c + scalar utf.c (no MOONBIT_USE_SIMDUTF) + backtrace.c + a copy of env.c
     patched getentropy -> SecRandomCopyBytes after an exact SHA-256 lock check
     (`platform/ios_probe/env_c_patch.json`). ~/.moon is never modified.
  3. `_build/ios_probe/<sdk>/libnb_ios_probe.a`; every archive member must be tagged IOS /
     IOSSIMULATOR (0 MACOS), then `NativeBitIOSProbe.xcframework`.
  4. Minimal UIKit `NativeBitIOSProbe.app` per slice, checked for platform tags and iOS-only
     system-framework dependencies (0 AppKit).
  5. Host smoke: the identical library sources (real UIKit SF Symbol hooks) built for Mac Catalyst
     and run on this Mac: UIKit-on-macOS evidence for the shared chain, never iOS evidence. It also
     writes synthetic §8 admission sessions through the app's recorder and checks them with
     `scripts/check_ios_admission.py`. Skip with --skip-host-smoke.

--build-only (default) prints IOS_PROBE_BUILD_OK. --run-sim additionally boots an iPhone simulator,
installs the app and runs `--selftest` (expects IOS_PROBE_SELFTEST_OK); without an iOS simulator
runtime it skips with exit 0 unless --require-sim is given.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass

import check_ios_admission

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "_build" / "ios_probe"
PROBE_DIR = ROOT / "platform" / "ios_probe"
APPLE_DIR = ROOT / "platform" / "apple" / "native"
PATCH_LOCK = PROBE_DIR / "env_c_patch.json"
PACKAGE = "experiments/ios_probe"
PACKAGE_FQN = "z23cc/nativebit_experiments/ios_probe"
APP_NAME = "NativeBitIOSProbe"
BUNDLE_ID = "dev.nativebit.iosprobe"
IOS_MIN = "17.0"
MOON_EXPORTS = ("moonbit_init", "nb_ios_probe_abi_version", "nb_ios_probe_stat",
                "nb_ios_probe_run_workbench")

# moon's own native flags, minus -DMOONBIT_USE_SIMDUTF and the macOS-only mimalloc allocator.
MOON_C_FLAGS = ["-fwrapv", "-fno-strict-aliasing", "-ffp-contract=off", "-Wno-unused-value", "-O2",
                "-DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_SYSTEM"]
STRICT_FLAGS = ["-Wall", "-Wextra", "-Werror", "-O2"]
OBJC_FLAGS = ["-fobjc-arc", *STRICT_FLAGS]
RUNTIME_SOURCES = ("runtime.c", "utf.c", "backtrace.c")
PROBE_LIB_SOURCES = ("nb_ios_probe_selftest.m", "nb_ios_probe_hooks_ios.m", "nb_ios_probe_shell_caps.c",
                     "nb_ios_admission.m")
FRAMEWORKS = ("UIKit", "Foundation", "Metal", "QuartzCore", "CoreText", "CoreGraphics", "ImageIO",
              "Security")
ALLOWED_DYLIBS = re.compile(
    r"^(/System/Library/Frameworks/(UIKit|Foundation|CoreFoundation|Metal|QuartzCore|CoreText|"
    r"CoreGraphics|ImageIO|Security)\.framework/\S+|/usr/lib/libobjc\.A\.dylib|"
    r"/usr/lib/libSystem\.B\.dylib)$"
)


@dataclass(frozen=True)
class Slice:
    sdk: str
    triple: str
    platform: str
    bundle_platform: str


SLICES = (
    Slice("iphoneos", f"arm64-apple-ios{IOS_MIN}", "IOS", "iPhoneOS"),
    Slice("iphonesimulator", f"arm64-apple-ios{IOS_MIN}-simulator", "IOSSIMULATOR", "iPhoneSimulator"),
)


def rel(path: pathlib.Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def run(cmd: list[str], *, strict: bool = False, timeout: float | None = None,
        cwd: pathlib.Path = ROOT) -> subprocess.CompletedProcess:
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    if proc.returncode != 0 or (strict and proc.stderr.strip()):
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"FAIL: {' '.join(cmd)} (exit {proc.returncode})")
    return proc


def sha256(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def moon_home() -> pathlib.Path:
    return pathlib.Path(os.environ.get("MOON_HOME", pathlib.Path.home() / ".moon"))


def check_toolchain(lock: dict) -> dict[str, str]:
    moon = run(["moon", "version"]).stdout.strip().splitlines()[0]
    if not moon.startswith(lock["moon_version"]):
        raise SystemExit(f"FAIL: moon version drift: got '{moon}', locked '{lock['moon_version']}'. "
                         "Re-validate the env.c patch and update platform/ios_probe/env_c_patch.json.")
    info = {"moon": moon}
    for s in SLICES:
        sdk_path = run(["xcrun", "--sdk", s.sdk, "--show-sdk-path"]).stdout.strip()
        sdk_ver = run(["xcrun", "--sdk", s.sdk, "--show-sdk-version"]).stdout.strip()
        info[s.sdk] = f"{sdk_ver} ({sdk_path})"
    info["xcode"] = " ".join(run(["xcodebuild", "-version"]).stdout.split())
    info["clang"] = run(["xcrun", "clang", "--version"]).stdout.splitlines()[0]
    return info


def build_moonbit() -> pathlib.Path:
    proc = run(["moon", "build", "--target", "native", "--release", "--deny-warn", "--output-json",
                PACKAGE])
    artifact = None
    for line in proc.stdout.splitlines():
        if line.startswith("{"):
            msg = json.loads(line)
            if (msg.get("$message_type") == "artifact" and msg.get("package") == PACKAGE_FQN
                    and msg.get("target_backend") == "native"):
                artifact = pathlib.Path(msg["path"])
    if artifact is None:
        raise SystemExit(f"FAIL: moon reported no native foreign library for {PACKAGE_FQN}")
    c_files = sorted(artifact.parent.glob("*.c"))
    if len(c_files) != 1:
        raise SystemExit(f"FAIL: expected exactly one generated .c next to {artifact}, got {c_files}")
    generated = c_files[0]
    text = generated.read_text(encoding="utf-8")
    for sym in MOON_EXPORTS:
        if not re.search(rf"\b{sym}\s*\(", text):
            raise SystemExit(f"FAIL: generated C {rel(generated)} does not define {sym}")
    print(f"MoonBit C: {rel(generated)} ({generated.stat().st_size:,} B, {text.count(chr(10)):,} lines)")
    return generated


def patch_env_c(lock: dict) -> pathlib.Path:
    src = moon_home() / lock["source"]
    got = sha256(src)
    if got != lock["source_sha256"]:
        raise SystemExit(f"FAIL: {src} SHA-256 {got} != locked {lock['source_sha256']} "
                         "(moon runtime changed; re-validate the iOS env.c patch).")
    text = src.read_text(encoding="utf-8")
    for r in lock["replacements"]:
        n = text.count(r["old"])
        if n != r["count"]:
            raise SystemExit(f"FAIL: env.c patch anchor {r['old']!r} found {n}x, expected {r['count']}x")
        text = text.replace(r["old"], r["new"])
    if "getentropy" in text or "<sys/random.h>" in text:
        raise SystemExit("FAIL: patched env.c still references getentropy / <sys/random.h>")
    dst = OUT / "runtime" / "env.c"
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(text, encoding="utf-8")
    patched = sha256(dst)
    if patched != lock["patched_sha256"]:
        raise SystemExit(f"FAIL: patched env.c SHA-256 {patched} != locked {lock['patched_sha256']}")
    for name, want in lock.get("unpatched_runtime_sources_sha256", {}).items():
        have = sha256(moon_home() / name)
        if have != want:
            print(f"WARN: {name} SHA-256 {have} differs from the recorded {want}")
    print(f"env.c lock OK: {got[:16]}... -> patched {patched[:16]}... "
          f"({sum(r['count'] for r in lock['replacements'])} edits, getentropy -> SecRandomCopyBytes)")
    return dst


@dataclass(frozen=True)
class Job:
    src: pathlib.Path
    obj: pathlib.Path
    flags: tuple[str, ...]
    strict: bool
    group: str


def compile_jobs(jobs: list[Job], clang: list[str]) -> dict[str, int]:
    warnings: dict[str, int] = {}

    def one(job: Job) -> tuple[Job, str]:
        job.obj.parent.mkdir(parents=True, exist_ok=True)
        proc = run([*clang, *job.flags, "-c", str(job.src), "-o", str(job.obj)], strict=job.strict)
        return job, proc.stderr

    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        for job, stderr in pool.map(one, jobs):
            n = stderr.count("warning:")
            if n:
                warnings[rel(job.src)] = n
    return warnings


def slice_jobs(s_out: pathlib.Path, generated: pathlib.Path, env_c: pathlib.Path) -> list[Job]:
    inc = ["-I", str(moon_home() / "include")]
    moon_flags = (*inc, *MOON_C_FLAGS)
    jobs = [Job(generated, s_out / "obj" / "moon-ios_probe.o", moon_flags, False, "moonbit")]
    for name in RUNTIME_SOURCES:
        src = moon_home() / "lib" / "runtime" / name
        jobs.append(Job(src, s_out / "obj" / f"rt-{src.stem}.o", moon_flags, False, "runtime"))
    jobs.append(Job(env_c, s_out / "obj" / "rt-env.o", moon_flags, False, "runtime"))
    for src in sorted(APPLE_DIR.glob("*.m")):
        jobs.append(Job(src, s_out / "obj" / f"apple-{src.stem}.o", ("-I", str(ROOT), *OBJC_FLAGS),
                        True, "apple_shared"))
    for name in PROBE_LIB_SOURCES:
        src = PROBE_DIR / name
        flags = OBJC_FLAGS if src.suffix == ".m" else ["-std=c11", *STRICT_FLAGS]
        jobs.append(Job(src, s_out / "obj" / f"probe-{src.stem}.o", ("-I", str(ROOT), *flags), True,
                        "ios_host"))
    return jobs


def build_platforms(path: pathlib.Path) -> list[str]:
    out = run(["xcrun", "vtool", "-show-build", str(path)]).stdout
    return re.findall(r"^\s*platform\s+(\S+)\s*$", out, re.MULTILINE)


def verify_archive(lib: pathlib.Path, s: Slice) -> int:
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        tmp_dir = pathlib.Path(tmp)
        run(["xcrun", "ar", "-x", str(lib)], cwd=tmp_dir)
        members = sorted(p for p in tmp_dir.iterdir() if p.suffix == ".o")
        listed = [m for m in run(["xcrun", "ar", "-t", str(lib)]).stdout.split() if m.endswith(".o")]
        if not members or len(members) != len(listed):
            raise SystemExit(f"FAIL: {rel(lib)} extracted {len(members)} objects, lists {len(listed)}")
        tally: dict[str, int] = {}
        for m in members:
            plats = build_platforms(m)
            load = run(["xcrun", "otool", "-l", str(m)]).stdout
            if "LC_VERSION_MIN_MACOSX" in load or "LC_BUILD_VERSION" not in load:
                raise SystemExit(f"FAIL: {lib.name}:{m.name} lacks LC_BUILD_VERSION or carries macOS min")
            key = ",".join(plats) or "NONE"
            tally[key] = tally.get(key, 0) + 1
            if plats != [s.platform]:
                raise SystemExit(f"FAIL: {lib.name}:{m.name} is tagged {plats}, expected [{s.platform}]")
        macos = sum(v for k, v in tally.items() if "MACOS" in k)
        if macos:
            raise SystemExit(f"FAIL: {rel(lib)} carries {macos} MACOS objects")
        print(f"  vtool {rel(lib)}: {len(members)}/{len(members)} objects {s.platform}, 0 MACOS")
        return len(members)


def check_binary(exe: pathlib.Path, s: Slice) -> list[str]:
    plats = build_platforms(exe)
    if plats != [s.platform]:
        raise SystemExit(f"FAIL: {rel(exe)} platform {plats}, expected [{s.platform}]")
    deps = [line.split(" (")[0].strip() for line in run(["xcrun", "otool", "-L", str(exe)]).stdout.splitlines()[1:]]
    bad = [d for d in deps if not ALLOWED_DYLIBS.match(d) or "AppKit" in d]
    if bad:
        raise SystemExit(f"FAIL: {rel(exe)} links non-iOS-allowlisted libraries: {bad}")
    return deps


def git_commit() -> str:
    proc = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True)
    commit = proc.stdout.strip() if proc.returncode == 0 else "unknown"
    dirty = subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True,
                           text=True).stdout.strip()
    return f"{commit}-dirty" if dirty else commit


def bundle_app(s: Slice, s_out: pathlib.Path, exe: pathlib.Path, stamp: dict) -> pathlib.Path:
    app = s_out / f"{APP_NAME}.app"
    shutil.rmtree(app, ignore_errors=True)
    app.mkdir(parents=True)
    shutil.copy2(exe, app / APP_NAME)
    with (PROBE_DIR / "Info.plist").open("rb") as f:
        info = plistlib.load(f)
    sdk_ver = run(["xcrun", "--sdk", s.sdk, "--show-sdk-version"]).stdout.strip()
    info.update({
        "CFBundleSupportedPlatforms": [s.bundle_platform],
        "DTPlatformName": s.sdk,
        "DTSDKName": f"{s.sdk}{sdk_ver}",
        "DTPlatformVersion": sdk_ver,
        **stamp,
    })
    with (app / "Info.plist").open("wb") as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
    (app / "PkgInfo").write_text("APPL????", encoding="ascii")
    run(["codesign", "--force", "--sign", "-", "--timestamp=none", str(app)])
    return app


def build_slice(s: Slice, generated: pathlib.Path, env_c: pathlib.Path, stamp: dict) -> dict:
    s_out = OUT / s.sdk
    shutil.rmtree(s_out / "obj", ignore_errors=True)
    sdk = run(["xcrun", "--sdk", s.sdk, "--show-sdk-path"]).stdout.strip()
    clang = ["xcrun", "-sdk", s.sdk, "clang", "-target", s.triple, "-isysroot", sdk]
    jobs = slice_jobs(s_out, generated, env_c)
    t0 = time.monotonic()
    warnings = compile_jobs(jobs, clang)
    compile_s = time.monotonic() - t0

    lib = s_out / "libnb_ios_probe.a"
    lib.unlink(missing_ok=True)
    run(["xcrun", "-sdk", s.sdk, "libtool", "-static", "-no_warning_for_no_symbols", "-o", str(lib),
         *[str(j.obj) for j in jobs]])
    members = verify_archive(lib, s)
    syms = run(["xcrun", "nm", "-g", "--defined-only", str(lib)]).stdout
    for sym in (*MOON_EXPORTS, "nb_host_app_create", "nb_apple_measure_sf_symbol",
                "nb_ios_probe_selftest_main"):
        if not re.search(rf"\s_{sym}$", syms, re.MULTILINE):
            raise SystemExit(f"FAIL: {rel(lib)} does not export _{sym}")

    exe = s_out / APP_NAME
    run([*clang, "-I", str(ROOT), *OBJC_FLAGS, str(PROBE_DIR / "nb_ios_probe_app.m"), str(lib),
         *[a for f in FRAMEWORKS for a in ("-framework", f)], "-Wl,-dead_strip", "-o", str(exe)],
        strict=True)
    deps = check_binary(exe, s)
    stripped = s_out / f"{APP_NAME}.stripped"
    shutil.copy2(exe, stripped)
    run(["xcrun", "strip", "-x", str(stripped)])
    app = bundle_app(s, s_out, exe, stamp)
    check_binary(app / APP_NAME, s)
    vt = run(["xcrun", "vtool", "-show-build", str(app / APP_NAME)]).stdout
    minos = re.search(r"minos\s+(\S+)", vt)
    sdkv = re.search(r"\bsdk\s+(\S+)", vt)

    groups: dict[str, int] = {}
    for j in jobs:
        groups[j.group] = groups.get(j.group, 0) + j.obj.stat().st_size
    seg = run(["xcrun", "size", "-m", str(exe)]).stdout
    text_seg = re.search(r"Segment __TEXT: (\d+)", seg)
    print(f"  {s.sdk}: {members} objects, lib {lib.stat().st_size:,} B, app exe "
          f"{exe.stat().st_size:,} B (stripped {stripped.stat().st_size:,} B), "
          f"compile {compile_s:.1f}s, minos {minos.group(1) if minos else '?'}, "
          f"sdk {sdkv.group(1) if sdkv else '?'}")
    return {
        "sdk": s.sdk,
        "platform": s.platform,
        "triple": s.triple,
        "objects": members,
        "lib": rel(lib),
        "lib_bytes": lib.stat().st_size,
        "lib_sha256": sha256(lib),
        "app": rel(app),
        "exe_bytes": exe.stat().st_size,
        "exe_stripped_bytes": stripped.stat().st_size,
        "exe_text_segment_bytes": int(text_seg.group(1)) if text_seg else None,
        "object_bytes_by_group": groups,
        "deps": deps,
        "minos": minos.group(1) if minos else None,
        "sdk_version": sdkv.group(1) if sdkv else None,
        "third_party_warnings": warnings,
        "compile_seconds": round(compile_s, 1),
    }


def build_xcframework(results: list[dict]) -> dict:
    headers = OUT / "headers"
    shutil.rmtree(headers, ignore_errors=True)
    headers.mkdir(parents=True)
    shutil.copy2(PROBE_DIR / "nb_ios_probe.h", headers / "nb_ios_probe.h")
    xcf = OUT / f"{APP_NAME}.xcframework"
    shutil.rmtree(xcf, ignore_errors=True)
    cmd = ["xcodebuild", "-create-xcframework"]
    for r in results:
        cmd += ["-library", str(ROOT / r["lib"]), "-headers", str(headers)]
    run([*cmd, "-output", str(xcf)])
    with (xcf / "Info.plist").open("rb") as f:
        libs = plistlib.load(f)["AvailableLibraries"]
    seen = sorted((lib["SupportedPlatform"], lib.get("SupportedPlatformVariant", "device"),
                   ",".join(lib["SupportedArchitectures"])) for lib in libs)
    if seen != [("ios", "device", "arm64"), ("ios", "simulator", "arm64")]:
        raise SystemExit(f"FAIL: unexpected xcframework slices {seen}")
    by_sha = {r["lib_sha256"] for r in results}
    for lib in libs:
        path = xcf / lib["LibraryIdentifier"] / lib["LibraryPath"]
        if sha256(path) not in by_sha:
            raise SystemExit(f"FAIL: {rel(path)} differs from the verified slice archives")
    print(f"  xcframework {rel(xcf)}: {', '.join(f'{p}-{v}' for p, v, _ in seen)} (archives byte-identical)")
    return {"path": rel(xcf), "slices": [f"{p}-{v}-{a}" for p, v, a in seen]}


def host_smoke(generated: pathlib.Path, env_c: pathlib.Path) -> list[str]:
    """Mac Catalyst build of the identical library sources (real UIKit SF Symbol hooks) + run."""
    arch = run(["uname", "-m"]).stdout.strip()
    s_out = OUT / "host_smoke"
    shutil.rmtree(s_out, ignore_errors=True)
    sdk = run(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).stdout.strip()
    ios_support = pathlib.Path(sdk) / "System" / "iOSSupport"
    clang = ["xcrun", "-sdk", "macosx", "clang", "-target", f"{arch}-apple-ios{IOS_MIN}-macabi",
             "-isysroot", sdk, "-iframework", str(ios_support / "System/Library/Frameworks"),
             "-isystem", str(ios_support / "usr/include")]
    jobs = slice_jobs(s_out, generated, env_c)
    jobs.append(Job(PROBE_DIR / "host_smoke_main.c", s_out / "obj" / "probe-main.o",
                    ("-I", str(ROOT), "-std=c11", *STRICT_FLAGS), True, "ios_host"))
    compile_jobs(jobs, clang)
    exe = s_out / "ios_probe_host_smoke"
    run([*clang, *[str(j.obj) for j in jobs], "-F", str(ios_support / "System/Library/Frameworks"),
         "-L", str(ios_support / "usr/lib"), *[a for f in FRAMEWORKS for a in ("-framework", f)],
         "-o", str(exe)], strict=True)
    if build_platforms(exe) != ["MACCATALYST"]:
        raise SystemExit(f"FAIL: {rel(exe)} is not a Mac Catalyst binary")
    snap = s_out / "workbench_host_smoke.png"
    lines = []
    for extra, want in (({"NB_IOS_PROBE_SNAPSHOT": str(snap)}, "accepted=2"),
                        ({"NB_IOS_PROBE_FORCE_NO_METAL": "1"}, "METAL_DEVICE=nil(forced)")):
        env = dict(os.environ, **extra)
        proc = subprocess.run([str(exe)], cwd=ROOT, capture_output=True, text=True, timeout=120,
                              env=env)
        sys.stdout.write("  " + proc.stdout.replace("\n", "\n  ").rstrip() + "\n")
        ok = [ln for ln in proc.stdout.splitlines() if ln.startswith("IOS_PROBE_SELFTEST_OK")]
        if proc.returncode != 0 or not ok or want not in ok[0]:
            sys.stderr.write(proc.stderr)
            raise SystemExit(f"FAIL: Mac Catalyst host smoke {extra} (exit {proc.returncode})")
        lines.append(ok[0])
    print(f"  snapshot: {rel(snap)}")
    lines.append(check_admission_exporter(exe))
    return lines


def check_admission_exporter(exe: pathlib.Path) -> str:
    """Synthetic sessions from the app's own recorder must round-trip through the §8 validator."""
    out = OUT / "host_smoke" / "admission"
    proc = subprocess.run([str(exe), "--admission-synthetic", str(out)], cwd=ROOT,
                          capture_output=True, text=True, timeout=60)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout + proc.stderr)
        raise SystemExit(f"FAIL: synthetic admission export (exit {proc.returncode})")
    good = check_ios_admission.evaluate(check_ios_admission.load_jsonl(out / "pass_120hz.jsonl"))
    slow = check_ios_admission.evaluate(check_ios_admission.load_jsonl(out / "fail_60hz.jsonl"))
    # Synthetic evidence must never pass the gate itself: only the device check may reject 120 Hz.
    good_ok = (good["runs_passed"] == 3 and good["streak"] == [1, 2, 3] and not good["pass"]
               and good["reasons"] == ["device model 'synthetic' is not an iPhone/iPad identifier"])
    slow_ok = (slow["runs_passed"] == 0 and not slow["pass"] and all(
        any("fast share" in x for x in r["reasons"]) and any("60 Hz" in x for x in r["reasons"])
        for r in slow["runs"]))
    if not (good_ok and slow_ok):
        raise SystemExit("FAIL: admission exporter/validator disagree:\n"
                         + check_ios_admission.summary_line(good) + "\n"
                         + check_ios_admission.summary_line(slow))
    line = (f"IOS_ADMISSION_EXPORT_OK synthetic_120hz=3/3 runs pass, device rejected; "
            f"synthetic_60hz=0/3 runs pass ({rel(out)})")
    print(f"  {line}")
    return line


def find_simulator() -> tuple[str, str, bool] | None:
    runtimes = json.loads(run(["xcrun", "simctl", "list", "runtimes", "-j"]).stdout)["runtimes"]
    ios = {r["identifier"]: r for r in runtimes
           if r.get("isAvailable") and (r.get("platform") == "iOS" or r["name"].startswith("iOS"))}
    if not ios:
        return None
    devices = json.loads(run(["xcrun", "simctl", "list", "devices", "available", "-j"]).stdout)["devices"]
    candidates = []
    for rid, devs in devices.items():
        if rid not in ios:
            continue
        for d in devs:
            if d.get("isAvailable", True) and d["name"].startswith("iPhone"):
                candidates.append((d["state"] == "Booted", ios[rid].get("version", ""), d["udid"],
                                   f"{d['name']} / {ios[rid]['name']}"))
    if not candidates:
        return None
    candidates.sort(key=lambda c: (c[0], [int(x) for x in re.findall(r"\d+", c[1])]), reverse=True)
    booted, _, udid, label = candidates[0]
    return udid, label, booted


def run_sim(app: pathlib.Path, require: bool) -> str | None:
    found = find_simulator()
    if found is None:
        msg = "no available iOS simulator runtime/iPhone device (xcrun simctl list runtimes)"
        if require:
            raise SystemExit(f"FAIL: --require-sim: {msg}")
        print(f"IOS_PROBE_SIM_SKIPPED reason=\"{msg}\"")
        return None
    udid, label, booted = found
    print(f"Simulator: {label} ({udid}){' [already booted]' if booted else ''}")
    if not booted:
        run(["xcrun", "simctl", "boot", udid])
    run(["xcrun", "simctl", "bootstatus", udid, "-b"], timeout=900)
    run(["xcrun", "simctl", "install", udid, str(app)], timeout=300)
    container = run(["xcrun", "simctl", "get_app_container", udid, BUNDLE_ID, "app"]).stdout.strip()
    exe = pathlib.Path(container) / APP_NAME
    proc = subprocess.run(["xcrun", "simctl", "spawn", udid, str(exe), "--selftest"], cwd=ROOT,
                          capture_output=True, text=True, timeout=300)
    sys.stdout.write(proc.stdout)
    sys.stderr.write(proc.stderr)
    ok = [ln for ln in proc.stdout.splitlines() if ln.startswith("IOS_PROBE_SELFTEST_OK")]
    if proc.returncode != 0 or not ok:
        raise SystemExit(f"FAIL: simulator --selftest (exit {proc.returncode})")
    # UIKit bring-up: launch the real app, give it time to present, capture a screenshot.
    ui_log = OUT / "iphonesimulator" / "ui_launch.log"
    ui_log.unlink(missing_ok=True)
    launch = run(["xcrun", "simctl", "launch", "--terminate-running-process",
                  f"--stdout={ui_log}", udid, BUNDLE_ID])
    time.sleep(8)
    shot = OUT / "iphonesimulator" / "ui_launch.png"
    shot_proc = subprocess.run(["xcrun", "simctl", "io", udid, "screenshot", str(shot)],
                               capture_output=True, text=True)
    alive = subprocess.run(["xcrun", "simctl", "spawn", udid, "launchctl", "list"],
                           capture_output=True, text=True).stdout
    running = BUNDLE_ID in alive
    subprocess.run(["xcrun", "simctl", "terminate", udid, BUNDLE_ID], capture_output=True)
    print(f"IOS_PROBE_SIM_UI launch=\"{launch.stdout.strip()}\" running_after_8s={int(running)} "
          f"screenshot={rel(shot) if shot_proc.returncode == 0 else 'failed'}")
    if not running:
        raise SystemExit("FAIL: UIKit app did not stay running 8s after simctl launch")
    if "metal_available=1" in ok[0]:
        log = ui_log.read_text(errors="replace") if ui_log.exists() else ""
        if not re.search(r"^IOS_PROBE_UI drawable=[1-9]\d*x[1-9]\d* status=0$", log, re.MULTILINE):
            raise SystemExit(f"FAIL: no accepted UIKit drawable submission in {rel(ui_log)}: {log[-512:]}")
        print("IOS_PROBE_SIM_DRAWABLE_OK")
    return ok[0]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--build-only", action="store_true", help="build and verify only (default)")
    mode.add_argument("--run-sim", action="store_true", help="also run --selftest on an iOS simulator")
    ap.add_argument("--require-sim", action="store_true", help="with --run-sim: fail instead of skipping")
    ap.add_argument("--skip-host-smoke", action="store_true", help="skip the Mac Catalyst host smoke run")
    args = ap.parse_args()
    if args.require_sim and not args.run_sim:
        ap.error("--require-sim needs --run-sim")
    if sys.platform != "darwin":
        raise SystemExit("FAIL: the iOS probe needs macOS with Xcode")

    lock = json.loads(PATCH_LOCK.read_text(encoding="utf-8"))
    OUT.mkdir(parents=True, exist_ok=True)
    tools = check_toolchain(lock)
    for k, v in tools.items():
        print(f"{k}: {v}")
    generated = build_moonbit()
    env_c = patch_env_c(lock)
    stamp = {"NBBuildCommit": git_commit(), "NBEnvCPatchedSHA256": lock["patched_sha256"]}
    results = []
    for s in SLICES:
        print(f"Building {s.sdk} ({s.triple})")
        results.append(build_slice(s, generated, env_c, stamp))
    xcf = build_xcframework(results)
    smoke = None
    if not args.skip_host_smoke:
        print("Mac Catalyst host smoke (UIKit-on-macOS evidence for the shared chain, NOT iOS):")
        smoke = host_smoke(generated, env_c)

    summary = {"toolchain": tools, "env_c_sha256": lock["source_sha256"],
               "env_c_patched_sha256": lock["patched_sha256"], "slices": results, "xcframework": xcf,
               "host_smoke": smoke, "stamp": stamp}
    (OUT / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print("IOS_PROBE_BUILD_OK " + " ".join(
        f"{r['sdk']}={r['objects']}obj/{r['platform']}/0MACOS/lib={r['lib_bytes']}B/"
        f"exe={r['exe_bytes']}B/stripped={r['exe_stripped_bytes']}B" for r in results)
        + f" xcframework={xcf['path']} summary={rel(OUT / 'summary.json')}")

    if args.run_sim:
        sim = next(r for r in results if r["sdk"] == "iphonesimulator")
        run_sim(ROOT / sim["app"], args.require_sim)
    return 0


if __name__ == "__main__":
    sys.exit(main())

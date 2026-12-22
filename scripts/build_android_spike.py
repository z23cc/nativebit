#!/usr/bin/env python3
"""P4.5 Android spike build (`docs/phase4-spec.md` §4.3 / §6.2 P-AND-1).

Builds the MoonBit `experiments/android_spike` foreign library (real `@engine` + `@signal` + `@widgets`
+ `@wb_app`) and the thin Vulkan 1.1 offscreen renderer in `platform/android_spike/native/` with the
NDK clang only, for arm64-v8a and x86_64 at a minimum API level of 28:

  1. `moon build --target native --release` emits one whole-program C file; moon's own archive
     (host mimalloc + simdutf objects) is never used.
  2. Runtime C: runtime.c + scalar utf.c (no MOONBIT_USE_SIMDUTF) + backtrace.c + env.c, copied to
     _build/android_spike/runtime/ after an exact moon version + SHA-256 lock check
     (`platform/android_spike/runtime_patch.json`, currently zero replacements). ~/.moon is never
     modified.
  3. GLSL 450 -> SPIR-V with NDK glslc at build time, embedded as uint32 arrays.
  4. `_build/android_spike/jniLibs/<abi>/libnb_android_spike.so` (JNI, stripped) and
     `_build/android_spike/<abi>/nb_android_spike_cli` (adb shell self-test), checked with
     llvm-readelf: architecture, ELF type, 16 KB LOAD alignment, Android-system-only DT_NEEDED.
  5. `_build/android_spike/NativeBitAndroidSpike.apk`: aapt2 + javac + d8 + zipalign + apksigner,
     no Gradle, no network; v2/v3 signed with a debug key generated under _build/android_spike/.

--build-only (default) prints ANDROID_SPIKE_BUILD_OK. --run-emu additionally needs one booted adb
device or emulator: it runs the CLI (expects ANDROID_VULKAN_CLI_OK), installs and launches the APK
(expects ANDROID_APK_SELFTEST_OK with the process still alive), then removes what it installed.
Add --lifecycle N to rotate, return, go Home and resume N times in the same Activity. Every
visible window event must carry its Vulkan device, generation, per-frame GPU timestamps (NA when
the queue has none), density, currentTransform, transfer support and SUBOPTIMAL counts.
--require-physical-gpu additionally rejects emulators, cpu/virtual Vulkan and NA timestamps.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import math
import os
import pathlib
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import zipfile
from dataclasses import dataclass
from datetime import datetime, timezone

from probe_source import git_commit

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "_build" / "android_spike"
SPIKE_DIR = ROOT / "platform" / "android_spike"
NATIVE_DIR = SPIKE_DIR / "native"
APK_DIR = SPIKE_DIR / "apk"
PATCH_LOCK = SPIKE_DIR / "runtime_patch.json"
PACKAGE = "experiments/android_spike"
PACKAGE_FQN = "z23cc/nativebit_experiments/android_spike"
NDK_VERSION = "27.2.12479018"
BUILD_TOOLS = "35.0.0"
COMPILE_SDK = 35
MIN_API = 28
APP_ID = "dev.nativebit.androidspike"
ACTIVITY = f"{APP_ID}/.SpikeActivity"
LIB_NAME = "libnb_android_spike.so"
CLI_NAME = "nb_android_spike_cli"
APK_NAME = "NativeBitAndroidSpike.apk"
LOG_TAG = "NativeBitSpike"
MOON_EXPORTS = ("moonbit_init", "nb_android_spike_abi_version", "nb_android_spike_stat",
                "nb_android_spike_run_fixture", "nb_android_spike_run_workbench")
JNI_EXPORTS = ("JNI_OnLoad", "Java_dev_nativebit_androidspike_SpikeActivity_nativeSelfTest",
               "Java_dev_nativebit_androidspike_SpikeActivity_nativeSummary",
               "Java_dev_nativebit_androidspike_SpikeActivity_nativePresent",
               "Java_dev_nativebit_androidspike_SpikeActivity_nativeRelease")
ALLOWED_NEEDED = {"libvulkan.so", "libandroid.so", "liblog.so", "libc.so", "libm.so", "libdl.so"}
PAGE_ALIGN = 0x4000

# moon's own native flags, minus -DMOONBIT_USE_SIMDUTF and the host-only mimalloc allocator.
MOON_C_FLAGS = ("-fwrapv", "-fno-strict-aliasing", "-ffp-contract=off", "-Wno-unused-value", "-O2",
                "-DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_SYSTEM")
CODEGEN_FLAGS = ("-fPIC", "-ffunction-sections", "-fdata-sections")
CXX_FLAGS = ("-std=c++17", "-Wall", "-Wextra", "-Werror", "-Wshadow", "-Wconversion",
             "-Wno-sign-conversion", "-O2", "-fno-exceptions", "-fno-rtti", "-fvisibility=hidden")
LINK_FLAGS = ("-Wl,--no-undefined", f"-Wl,-z,max-page-size={PAGE_ALIGN}", "-Wl,--gc-sections",
              "-Wl,--build-id=sha1", "-static-libstdc++")
RUNTIME_SOURCES = ("runtime.c", "utf.c", "backtrace.c", "env.c")
LIB_SOURCES = ("nb_android_vk.cpp", "nb_android_spike_host.cpp")
JNI_SOURCE = "nb_android_spike_jni.cpp"
CLI_SOURCE = "nb_android_spike_cli.cpp"
SHADER = NATIVE_DIR / "shaders" / "nb_quad.glsl"


@dataclass(frozen=True)
class Abi:
    name: str
    triple: str
    machine: str


ABIS = (
    Abi("arm64-v8a", "aarch64-linux-android", "AArch64"),
    Abi("x86_64", "x86_64-linux-android", "Advanced Micro Devices X86-64"),
)


@dataclass(frozen=True)
class Tools:
    sdk: pathlib.Path
    ndk: pathlib.Path
    bin: pathlib.Path
    glslc: pathlib.Path
    build_tools: pathlib.Path
    android_jar: pathlib.Path
    javac: str
    keytool: str
    java_env: dict

    def clang(self, abi: Abi, cxx: bool) -> list[str]:
        return [str(self.bin / ("clang++" if cxx else "clang")), f"--target={abi.triple}{MIN_API}"]

    def tool(self, name: str) -> str:
        return str(self.bin / name)

    def bt(self, name: str) -> str:
        return str(self.build_tools / name)


def rel(path: pathlib.Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def run(cmd: list[str], *, strict: bool = False, timeout: float | None = None,
        cwd: pathlib.Path = ROOT, env: dict | None = None, check: bool = True
        ) -> subprocess.CompletedProcess:
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout, env=env)
    if check and (proc.returncode != 0 or (strict and proc.stderr.strip())):
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"FAIL: {' '.join(cmd)} (exit {proc.returncode})")
    return proc


def sha256(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def moon_home() -> pathlib.Path:
    return pathlib.Path(os.environ.get("MOON_HOME", pathlib.Path.home() / ".moon"))


def find_sdk() -> pathlib.Path:
    for key in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        if os.environ.get(key):
            return pathlib.Path(os.environ[key])
    for guess in (pathlib.Path.home() / "Library" / "Android" / "sdk",
                  pathlib.Path("/opt/homebrew/share/android-commandlinetools"),
                  pathlib.Path.home() / "Android" / "Sdk"):
        if guess.is_dir():
            return guess
    raise SystemExit("FAIL: set ANDROID_HOME to an Android SDK with ndk/" + NDK_VERSION)


def java_tool(name: str) -> str:
    home = os.environ.get("JAVA_HOME")
    if home and (pathlib.Path(home) / "bin" / name).exists():
        return str(pathlib.Path(home) / "bin" / name)
    found = shutil.which(name)
    if not found:
        raise SystemExit(f"FAIL: {name} not found (set JAVA_HOME to a JDK 17+)")
    return found


def check_toolchain(lock: dict) -> tuple[Tools, dict[str, str]]:
    moon = run(["moon", "version"]).stdout.strip().splitlines()[0]
    if not moon.startswith(lock["moon_version"]):
        raise SystemExit(f"FAIL: moon version drift: got '{moon}', locked '{lock['moon_version']}'. "
                         "Re-validate the runtime and update platform/android_spike/runtime_patch.json.")
    sdk = find_sdk()
    ndk = pathlib.Path(os.environ.get("ANDROID_NDK_HOME", sdk / "ndk" / NDK_VERSION))
    props = ndk / "source.properties"
    if not props.is_file():
        raise SystemExit(f"FAIL: NDK {NDK_VERSION} not found at {ndk} "
                         f"(sdkmanager 'ndk;{NDK_VERSION}')")
    match = re.search(r"Pkg\.Revision\s*=\s*(\S+)", props.read_text())
    if not match:
        raise SystemExit(f"FAIL: missing Pkg.Revision in {props}")
    revision = match.group(1)
    if revision != NDK_VERSION:
        raise SystemExit(f"FAIL: NDK revision {revision} != locked {NDK_VERSION}")
    host = {"Darwin": "darwin-x86_64", "Linux": "linux-x86_64"}.get(platform.system())
    if host is None:
        raise SystemExit(f"FAIL: unsupported build host {platform.system()}")
    build_tools = sdk / "build-tools" / BUILD_TOOLS
    android_jar = sdk / "platforms" / f"android-{COMPILE_SDK}" / "android.jar"
    tools = Tools(
        sdk=sdk, ndk=ndk, bin=ndk / "toolchains" / "llvm" / "prebuilt" / host / "bin",
        glslc=ndk / "shader-tools" / host / "glslc", build_tools=build_tools,
        android_jar=android_jar, javac=java_tool("javac"), keytool=java_tool("keytool"),
        java_env=dict(os.environ),
    )
    for path in (tools.bin / "clang", tools.glslc, android_jar,
                 *(build_tools / n for n in ("aapt2", "d8", "zipalign", "apksigner"))):
        if not path.exists():
            raise SystemExit(f"FAIL: missing {path}")
    info = {
        "moon": moon,
        "ndk": f"{revision} ({ndk})",
        "clang": run([str(tools.bin / "clang"), "--version"]).stdout.splitlines()[0],
        "glslc": " ".join(run([str(tools.glslc), "--version"]).stdout.splitlines()[0:1]),
        "build_tools": f"{BUILD_TOOLS} ({build_tools})",
        "compile_sdk": f"android-{COMPILE_SDK}",
        "javac": run([tools.javac, "-version"]).stdout.strip() or
        run([tools.javac, "-version"]).stderr.strip(),
        "min_api": str(MIN_API),
    }
    return tools, info


def prepare_runtime(lock: dict) -> dict[str, pathlib.Path]:
    """Copies the locked runtime sources to _build and applies replacements (none at API 28)."""
    dst_dir = OUT / "runtime"
    dst_dir.mkdir(parents=True, exist_ok=True)
    sources: dict[str, pathlib.Path] = {}
    for name, want in lock["sources"].items():
        src = moon_home() / name
        have = sha256(src)
        if have != want:
            raise SystemExit(f"FAIL: {src} SHA-256 {have} != locked {want} "
                             "(moon runtime changed; re-validate the Android runtime build).")
        sources[pathlib.Path(name).name] = src
    for name in RUNTIME_SOURCES:
        if name not in sources:
            raise SystemExit(f"FAIL: runtime_patch.json does not lock lib/runtime/{name}")
    texts = {name: src.read_text(encoding="utf-8") for name, src in sources.items()}
    for r in lock["replacements"]:
        name = pathlib.Path(r["file"]).name
        n = texts[name].count(r["old"])
        if n != r["count"]:
            raise SystemExit(f"FAIL: {name} patch anchor {r['old']!r} found {n}x, "
                             f"expected {r['count']}x")
        texts[name] = texts[name].replace(r["old"], r["new"])
    copies = {}
    for name in RUNTIME_SOURCES:
        dst = dst_dir / name
        dst.write_text(texts[name], encoding="utf-8")
        copies[name] = dst
    print(f"runtime lock OK: {len(copies)} sources, {len(lock['replacements'])} replacements "
          f"({', '.join(f'{n}={sha256(copies[n])[:12]}' for n in RUNTIME_SOURCES)})")
    return copies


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
    print(f"MoonBit C: {rel(generated)} ({generated.stat().st_size:,} B, "
          f"{text.count(chr(10)):,} lines)")
    return generated


def compile_shaders(tools: Tools) -> dict[str, int]:
    gen = OUT / "gen"
    gen.mkdir(parents=True, exist_ok=True)
    sizes = {}
    for stage, extra in (("vert", ["-DNB_VERTEX"]), ("frag", [])):
        common = [str(tools.glslc), f"-fshader-stage={stage}", *extra, "--target-env=vulkan1.1",
                  "-O", "-Werror", str(SHADER)]
        spv = gen / f"nb_quad_{stage}.spv"
        run([*common, "-o", str(spv)], strict=True)
        run([*common, "-mfmt=num", "-o", str(gen / f"nb_quad_{stage}.spv.inc")], strict=True)
        data = spv.read_bytes()
        if len(data) % 4 or int.from_bytes(data[:4], "little") != 0x07230203:
            raise SystemExit(f"FAIL: {rel(spv)} is not a SPIR-V module")
        sizes[stage] = len(data)
    print(f"SPIR-V (glslc, vulkan1.1): vert {sizes['vert']:,} B, frag {sizes['frag']:,} B")
    return sizes


@dataclass(frozen=True)
class Job:
    src: pathlib.Path
    obj: pathlib.Path
    cmd: tuple[str, ...]
    strict: bool
    group: str


def compile_jobs(jobs: list[Job]) -> None:
    def one(job: Job) -> None:
        job.obj.parent.mkdir(parents=True, exist_ok=True)
        run([*job.cmd, "-c", str(job.src), "-o", str(job.obj)], strict=job.strict)

    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        list(pool.map(one, jobs))


def readelf(tools: Tools, path: pathlib.Path, *flags: str) -> str:
    return run([tools.tool("llvm-readelf"), *flags, str(path)]).stdout


def verify_elf(tools: Tools, path: pathlib.Path, abi: Abi, exports: tuple[str, ...]) -> dict:
    header = readelf(tools, path, "-h")
    machine_field = re.search(r"Machine:\s+(.+)", header)
    type_field = re.search(r"Type:\s+(\S+)", header)
    if not machine_field or not type_field:
        raise SystemExit(f"FAIL: incomplete ELF header for {rel(path)}")
    machine = machine_field.group(1).strip()
    elf_type = type_field.group(1)
    if machine != abi.machine or elf_type != "DYN":
        raise SystemExit(f"FAIL: {rel(path)} is {elf_type}/{machine}, expected DYN/{abi.machine}")
    dynamic = readelf(tools, path, "-d")
    needed = re.findall(r"\(NEEDED\)\s+Shared library: \[(.+?)\]", dynamic)
    bad = [n for n in needed if n not in ALLOWED_NEEDED]
    if bad:
        raise SystemExit(f"FAIL: {rel(path)} DT_NEEDED outside the Android system allowlist: {bad}")
    if "(TEXTREL)" in dynamic:
        raise SystemExit(f"FAIL: {rel(path)} has text relocations")
    aligns = [int(a, 16) for a in re.findall(r"^\s*LOAD\s+(?:\S+\s+){6}(0x[0-9a-f]+)\s*$",
                                             readelf(tools, path, "-lW"), re.MULTILINE)]
    if not aligns or min(aligns) < PAGE_ALIGN:
        raise SystemExit(f"FAIL: {rel(path)} LOAD alignment {aligns}, need >= {PAGE_ALIGN:#x}")
    dynsyms = readelf(tools, path, "--dyn-syms", "-W")
    defined = set(re.findall(r"^\s*\d+:\s+\S+\s+\S+\s+\S+\s+GLOBAL\s+DEFAULT\s+\d+\s+(\S+)",
                             dynsyms, re.MULTILINE))
    missing = [s for s in exports if s not in defined]
    if missing:
        raise SystemExit(f"FAIL: {rel(path)} does not export {missing}")
    leaked = sorted(s for s in defined if s.startswith("_M0") or s.startswith("_Z"))
    if leaked:
        raise SystemExit(f"FAIL: {rel(path)} leaks {len(leaked)} internal symbols, e.g. {leaked[:3]}")
    return {"machine": machine, "type": elf_type, "needed": needed,
            "load_align": f"{min(aligns):#x}", "dynamic_exports": len(defined)}


def build_abi(tools: Tools, abi: Abi, generated: pathlib.Path,
              runtime: dict[str, pathlib.Path]) -> dict:
    a_out = OUT / abi.name
    shutil.rmtree(a_out / "obj", ignore_errors=True)
    inc_moon = ("-I", str(moon_home() / "include"))
    cc = (*tools.clang(abi, False), *inc_moon, *MOON_C_FLAGS, *CODEGEN_FLAGS)
    cxx = (*tools.clang(abi, True), "-I", str(NATIVE_DIR), "-I", str(OUT / "gen"), *CXX_FLAGS,
           *CODEGEN_FLAGS)
    obj = a_out / "obj"
    jobs = [Job(generated, obj / "moon-android_spike.o", cc, False, "moonbit")]
    jobs += [Job(runtime[n], obj / f"rt-{pathlib.Path(n).stem}.o", cc, False, "runtime")
             for n in RUNTIME_SOURCES]
    jobs += [Job(NATIVE_DIR / n, obj / f"{pathlib.Path(n).stem}.o", cxx, True, "vulkan_host")
             for n in LIB_SOURCES]
    jni = Job(NATIVE_DIR / JNI_SOURCE, obj / "jni.o", cxx, True, "jni")
    cli = Job(NATIVE_DIR / CLI_SOURCE, obj / "cli.o", cxx, True, "cli")
    t0 = time.monotonic()
    compile_jobs([*jobs, jni, cli])
    compile_s = time.monotonic() - t0
    core = [str(j.obj) for j in jobs]

    lib = a_out / LIB_NAME
    run([*tools.clang(abi, True), "-shared", f"-Wl,-soname,{LIB_NAME}", *LINK_FLAGS,
         f"-Wl,--version-script={NATIVE_DIR / 'exports.map'}", "-o", str(lib), *core,
         str(jni.obj), "-landroid", "-llog", "-ldl", "-lm"], strict=True)
    exe = a_out / CLI_NAME
    run([*tools.clang(abi, True), "-pie", *LINK_FLAGS, "-o", str(exe), *core, str(cli.obj),
         "-ldl", "-lm"], strict=True)

    jni_dir = OUT / "jniLibs" / abi.name
    jni_dir.mkdir(parents=True, exist_ok=True)
    lib_stripped = jni_dir / LIB_NAME
    run([tools.tool("llvm-strip"), "--strip-unneeded", "-o", str(lib_stripped), str(lib)])
    exe_stripped = a_out / f"{CLI_NAME}.stripped"
    run([tools.tool("llvm-strip"), "--strip-all", "-o", str(exe_stripped), str(exe)])

    lib_elf = verify_elf(tools, lib_stripped, abi, (*MOON_EXPORTS[1:], *JNI_EXPORTS))
    exe_elf = verify_elf(tools, exe_stripped, abi, ())
    groups: dict[str, int] = {}
    for j in (*jobs, jni):
        groups[j.group] = groups.get(j.group, 0) + j.obj.stat().st_size
    result = {
        "abi": abi.name,
        "triple": f"{abi.triple}{MIN_API}",
        "lib": rel(lib_stripped),
        "lib_bytes": lib.stat().st_size,
        "lib_stripped_bytes": lib_stripped.stat().st_size,
        "lib_stripped_sha256": sha256(lib_stripped),
        "lib_elf": lib_elf,
        "cli": rel(exe_stripped),
        "cli_bytes": exe.stat().st_size,
        "cli_stripped_bytes": exe_stripped.stat().st_size,
        "cli_elf": exe_elf,
        "object_bytes_by_group": groups,
        "compile_seconds": round(compile_s, 1),
    }
    print(f"  {abi.name}: {lib_elf['machine']}, NEEDED {','.join(lib_elf['needed'])}, "
          f"LOAD align {lib_elf['load_align']}, {lib_elf['dynamic_exports']} dynamic exports; "
          f"so {result['lib_bytes']:,} B -> stripped {result['lib_stripped_bytes']:,} B; "
          f"cli stripped {result['cli_stripped_bytes']:,} B (NEEDED {','.join(exe_elf['needed'])}); "
          f"compile {compile_s:.1f}s")
    return result


def debug_keystore(tools: Tools) -> pathlib.Path:
    ks = OUT / "debug.keystore"
    if not ks.exists():
        run([tools.keytool, "-genkeypair", "-noprompt", "-keystore", str(ks), "-storetype", "PKCS12",
             "-storepass", "android", "-keypass", "android", "-alias", "androiddebugkey",
             "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000",
             "-dname", "CN=NativeBit Android Spike Debug,O=NativeBit,C=US"])
    return ks


def build_apk(tools: Tools, abis: list[dict]) -> dict:
    apk_out = OUT / "apk"
    shutil.rmtree(apk_out, ignore_errors=True)
    classes = apk_out / "classes"
    dex_dir = apk_out / "dex"
    classes.mkdir(parents=True)
    dex_dir.mkdir()
    java_sources = sorted(str(p) for p in (APK_DIR / "java").rglob("*.java"))
    run([tools.javac, "-source", "8", "-target", "8", "-bootclasspath", str(tools.android_jar),
         "-Xlint:all,-options", "-Werror", "-encoding", "UTF-8", "-d", str(classes),
         *java_sources])
    class_files = sorted(str(p) for p in classes.rglob("*.class"))
    run([tools.bt("d8"), "--min-api", str(MIN_API), "--lib", str(tools.android_jar),
         "--output", str(dex_dir), *class_files])
    dex = dex_dir / "classes.dex"

    base = apk_out / "base.apk"
    run([tools.bt("aapt2"), "link", "-I", str(tools.android_jar), "--manifest",
         str(APK_DIR / "AndroidManifest.xml"), "--min-sdk-version", str(MIN_API),
         "--target-sdk-version", str(COMPILE_SDK), "--debug-mode", "-o", str(base)])

    unaligned = apk_out / "unaligned.apk"
    fixed_time = (1981, 1, 1, 0, 0, 0)
    with zipfile.ZipFile(base) as src, zipfile.ZipFile(unaligned, "w") as dst:
        for info in src.infolist():
            dst.writestr(info, src.read(info.filename), compress_type=info.compress_type)
        entries = [("classes.dex", dex)] + [
            (f"lib/{a['abi']}/{LIB_NAME}", ROOT / a["lib"]) for a in abis]
        for name, path in entries:
            info = zipfile.ZipInfo(name, date_time=fixed_time)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            dst.writestr(info, path.read_bytes())
    aligned = apk_out / "aligned.apk"
    run([tools.bt("zipalign"), "-f", "-p", "4", str(unaligned), str(aligned)])
    run([tools.bt("zipalign"), "-c", "-p", "4", str(aligned)])

    apk = OUT / APK_NAME
    ks = debug_keystore(tools)
    run([tools.bt("apksigner"), "sign", "--ks", str(ks), "--ks-pass", "pass:android",
         "--key-pass", "pass:android", "--ks-key-alias", "androiddebugkey",
         "--min-sdk-version", str(MIN_API), "--v1-signing-enabled", "false",
         "--v2-signing-enabled", "true", "--v3-signing-enabled", "true",
         "--out", str(apk), str(aligned)], env=tools.java_env)
    verify = run([tools.bt("apksigner"), "verify", "--verbose", "--print-certs", str(apk)],
                 env=tools.java_env).stdout
    schemes = dict(re.findall(r"Verified using (v\d(?:\.\d)?) scheme \(.*?\): (true|false)", verify))
    # With --min-sdk-version 28 apksigner emits v3 only (v3 is understood from API 28 on).
    if not verify.startswith("Verifies") or "true" not in (schemes.get("v2"), schemes.get("v3")):
        raise SystemExit(f"FAIL: apksigner verify:\n{verify}")
    badging = run([tools.bt("aapt2"), "dump", "badging", str(apk)]).stdout
    native = re.search(r"native-code: (.+)", badging)
    want = {f"'{a['abi']}'" for a in abis}
    checks = {
        "package": f"package: name='{APP_ID}'" in badging,
        "min_sdk": f"minSdkVersion:'{MIN_API}'" in badging,
        "target_sdk": f"targetSdkVersion:'{COMPILE_SDK}'" in badging,
        "launcher": f"launchable-activity: name='{APP_ID}.SpikeActivity'" in badging,
        "debuggable": "application-debuggable" in badging,
        "native_code": bool(native) and set(native.group(1).split()) == want,
    }
    if not all(checks.values()):
        raise SystemExit(f"FAIL: aapt2 badging checks {checks}:\n{badging}")
    with zipfile.ZipFile(apk) as z:
        listing = {i.filename: (i.file_size, i.compress_size) for i in z.infolist()}
    for name, _ in entries:
        if name not in listing:
            raise SystemExit(f"FAIL: {APK_NAME} lacks {name}")
    signer = re.search(r"Signer #1 certificate SHA-256 digest: (\S+)", verify)
    result = {
        "path": rel(apk),
        "bytes": apk.stat().st_size,
        "sha256": sha256(apk),
        "dex_bytes": dex.stat().st_size,
        "entries": {k: {"size": v[0], "compressed": v[1]} for k, v in listing.items()},
        "signature_schemes": schemes,
        "signer_sha256": signer.group(1) if signer else None,
        "badging": checks,
    }
    deflated = {a["abi"]: listing["lib/" + a["abi"] + "/" + LIB_NAME][1] for a in abis}
    print(f"  APK {rel(apk)}: {result['bytes']:,} B (dex {result['dex_bytes']:,} B; "
          + ", ".join(f"{abi} so {size:,} B deflated" for abi, size in deflated.items())
          + f"); apksigner verify: {' '.join(f'{k}={v}' for k, v in sorted(schemes.items()))}")
    return result


# --- --run-emu ----------------------------------------------------------------------------------


def adb_path(tools: Tools) -> str:
    candidate = tools.sdk / "platform-tools" / "adb"
    if candidate.exists():
        return str(candidate)
    found = shutil.which("adb")
    if not found:
        raise SystemExit("FAIL: --run-emu: adb not found (install platform-tools)")
    return found


def pick_device(adb: str, serial: str | None) -> str:
    out = run([adb, "devices"]).stdout.splitlines()[1:]
    ready = [line.split()[0] for line in out if line.strip().endswith("\tdevice")]
    if serial:
        if serial not in ready:
            raise SystemExit(f"FAIL: --run-emu: device {serial} is not in 'device' state ({ready})")
        return serial
    if not ready:
        raise SystemExit("FAIL: --run-emu: no adb device or emulator in 'device' state. Boot one "
                         "(e.g. emulator -avd aosp-sandbox-34) and retry; this script never starts "
                         "or stops emulators.")
    if len(ready) > 1:
        raise SystemExit(f"FAIL: --run-emu: several devices {ready}; pass --serial")
    return ready[0]


PHYSICAL_GPU_TYPES = ("integrated", "discrete")
GPU_FAMILIES = {"0x5143": "adreno", "0x13b5": "mali"}
TRANSFORMS = ("identity", "rotate90", "rotate180", "rotate270", "other")
TIMESTAMP_CAPS = re.compile(r"\d+b/\d+(?:\.\d+)?ns")


def positive(value: str) -> bool:
    try:
        number = float(value)
    except ValueError:
        return False
    return math.isfinite(number) and number > 0


def check_window_evidence(fields: dict, generation: int, require_gpu: bool) -> str | None:
    """Returns why a visible window event lacks the Phase 5 GPU evidence, or None."""
    try:
        if not fields["vk_vendor"] or not fields["vk_device"] or not fields["vk_type"]:
            return "device"
        # PixelCopy samples one Surface; a relayout in flight would pair pixels with another size.
        if not fields["surface"] == fields["view"] == fields["frame"]:
            return "geometry"
        if not re.fullmatch(r"\d+/\d+", fields["alpha"]):
            return "alpha"
        low, high = map(int, fields["alpha"].split("/"))
        if not (0 <= low <= high <= 255 and high > 0):
            return "alpha"
        if not positive(fields["density"]) or int(fields["dpi"]) <= 0 or fields["scale"] != "2":
            return "density"
        if int(fields["vk_generation"]) != generation:
            return "vk_generation"
        if fields["transform"] not in TRANSFORMS or fields["transfer_dst"] != "1":
            return "surface"
        # Require TRANSFER_DST (0x2) and request SAMPLED (0x4) when advertised.
        supported = int(fields["usage"], 16)
        if not (supported & 0x2) or int(fields["requested_usage"], 16) != (supported & 0x6):
            return "usage"
        if not re.fullmatch(r"\d+/\d+", fields["suboptimal"]) or not fields["swap_format"]:
            return "suboptimal"
        timestamps = fields["ts"]
        native = TIMESTAMP_CAPS.fullmatch(timestamps) is not None
        if not native and not timestamps.startswith("NA:"):
            return "ts"
        for frame in range(2):
            if not positive(fields[f"f{frame}_cpu_us"]):
                return f"f{frame}_cpu_us"
            gpu = fields[f"f{frame}_gpu_us"]
            if not positive(gpu) if native else gpu != "NA":
                return f"f{frame}_gpu_us"
        if require_gpu and (fields["vk_type"] not in PHYSICAL_GPU_TYPES or not native):
            return "physical_gpu"
    except (KeyError, ValueError):
        return "malformed"
    return None


def summarize_gpu(events: list[dict]) -> dict:
    """Groups the timed frames of visible window events by device for the emu summary."""
    visible = [e for e in events if "vk_vendor" in e]
    if not visible:
        return {}
    first = visible[0]
    timed = sorted(float(e[f"f{i}_gpu_us"]) for e in visible for i in range(2)
                   if e[f"f{i}_gpu_us"] != "NA")
    suboptimal = [tuple(map(int, e["suboptimal"].split("/"))) for e in visible]
    return {
        "vendor": first["vk_vendor"], "device": first["vk_device"], "type": first["vk_type"],
        "family": GPU_FAMILIES.get(first["vk_vendor"].lower(), "other"),
        "timestamps": first["ts"], "density": first["density"], "dpi": first["dpi"],
        "timed_frames": len(timed),
        "gpu_us": ({"min": timed[0], "median": statistics.median(timed), "max": timed[-1]}
                   if timed else "NA"),
        "transforms": sorted({e["transform"] for e in visible}),
        "suboptimal_acquire": sum(a for a, _ in suboptimal),
        "suboptimal_present": sum(p for _, p in suboptimal),
    }


class WindowTrace:
    """Apply the same checkpoint rules during adb collection and offline replay."""

    def __init__(self, session: str, pid: str, require_gpu: bool):
        self.session = session
        self.pid = pid
        self.require_gpu = require_gpu
        self.events: list[dict] = []
        self.samples: dict[str, str] = {}
        self.initial_landscape = False

    def append(self, event: dict) -> None:
        stage = event["stage"]
        generation = event["generation"]
        previous = self.events[-1]["generation"] if self.events else 0
        if type(generation) is not int or generation <= previous:
            raise ValueError(f"{stage} generation {generation!r} must be an integer greater than {previous}")
        if not self.pid or event["pid"] != self.pid:
            raise ValueError(f"process restarted during {stage}")
        if event["session"] != self.session or event["failures"] != "0":
            raise ValueError(f"Activity restarted or failed during {stage}")

        width, height = map(int, event["surface"].split("x"))
        landscape = width > height
        if not self.events:
            self.initial_landscape = landscape
            expected = "initial"
        else:
            turns = ("portrait", "landscape") if self.initial_landscape else ("landscape", "portrait")
            expected = (*turns, "background", "restored")[(len(self.events) - 1) % 4]
        if stage != expected:
            raise ValueError(f"expected {expected}, got {stage} at generation {generation}")
        if stage == "background":
            if width or height or event["presented"] != "0":
                raise ValueError(f"Surface still active at generation {generation}")
        else:
            expected_landscape = self.initial_landscape if stage == "restored" else stage == "landscape"
            if stage != "initial" and landscape != expected_landscape:
                raise ValueError(f"wrong orientation during {stage}")
            if min(width, height) <= 0 or event["presented"] != "2":
                raise ValueError(f"invalid Surface or frame count during {stage}")
            detail = re.fullmatch(r"rgb_range_(\d+)", event["detail"])
            if not detail or int(detail[1]) < 64:
                raise ValueError(f"invalid PixelCopy range during {stage}")
            sample = event["sample"]
            if not sample or self.samples.setdefault(event["surface"], sample) != sample:
                raise ValueError(f"different pixels at the same size during {stage}")
            if stage in ("landscape", "portrait") and self.events[-1]["sample"] == sample:
                raise ValueError("unchanged pixels after rotation")
            problem = check_window_evidence(event, generation, self.require_gpu)
            if problem:
                raise ValueError(f"{stage} GPU evidence ({problem})")
            if self.events and window_gpu(event) != window_gpu(self.events[0]):
                raise ValueError(f"Vulkan device changed during {stage}")
        self.events.append(event)


def window_gpu(event: dict) -> tuple[str, str, str, str]:
    return event["vk_vendor"], event["vk_device"], event["vk_type"], event["ts"]


def apk_session(line: str) -> str:
    session = re.match(r"ANDROID_APK_SELFTEST_OK session=(\d+)\b", line)
    if not session:
        raise SystemExit("FAIL: missing APK session")
    return session[1]


def run_lifecycle(sh, cycles: int, session: str, require_gpu: bool = False) -> list[dict]:
    """Require fresh SurfaceView generations in the original process and Activity."""
    trace = WindowTrace(session, sh("pidof", APP_ID).stdout.strip(), require_gpu)

    def wait_for(stage: str, landscape: bool | None = None) -> bool:
        deadline = time.monotonic() + 25
        previous = trace.events[-1]["generation"] if trace.events else 0
        last = ""
        while time.monotonic() < deadline:
            line = sh("run-as", APP_ID, "cat", "files/window.txt", check=False).stdout
            if not line.endswith("\n"):
                time.sleep(0.15)
                continue
            last = line.strip()
            status, *pairs = last.split()
            fields = dict(item.split("=", 1) for item in pairs)
            generation = int(fields["generation"])
            width, height = map(int, fields["surface"].split("x"))
            if fields["session"] != session:
                raise SystemExit(f"FAIL: Activity restarted at {stage}: {last}")
            if status == "ANDROID_WINDOW_FAIL" or fields["failures"] != "0":
                raise SystemExit(f"FAIL: {stage}: {last}")
            destroyed = stage == "background"
            expected = "ANDROID_WINDOW_DESTROYED" if destroyed else "ANDROID_WINDOW_OK"
            if (generation <= previous or status != expected or
                    (landscape is not None and (width > height) != landscape)):
                time.sleep(0.15)
                continue
            pid = sh("pidof", APP_ID, check=False).stdout.strip()
            try:
                trace.append(dict(fields, stage=stage, generation=generation, pid=pid))
            except (ValueError, KeyError) as exc:
                raise SystemExit(f"FAIL: {exc}: {last}") from exc
            print(f"{stage}: {last}", flush=True)
            return width > height
        raise SystemExit(f"FAIL: timed out during {stage}, last event: {last}")

    def launch(*extras: str) -> None:
        sh("am", "start", "-W", "--activity-single-top", "-n", ACTIVITY, *extras)

    initial = wait_for("initial")
    for _ in range(cycles):
        for landscape in (not initial, initial):
            orientation = "landscape" if landscape else "portrait"
            launch("--es", "probe_orientation", orientation)
            wait_for(orientation, landscape)
        sh("am", "start", "-W", "-a", "android.intent.action.MAIN",
           "-c", "android.intent.category.HOME")
        wait_for("background")
        launch()
        wait_for("restored", initial)
    return trace.events


def require_physical_gpu(line: str, source: str) -> tuple[str, str, str, str]:
    """Rejects software or virtual Vulkan devices and devices without GPU timestamps."""
    unquoted = re.sub(r'"[^"]*"', '""', line)  # the GPU and device names may contain anything
    kind = re.search(r"\btype=(\S+)", unquoted)
    timestamps = re.search(r"\bts=(\S+)", unquoted)
    if (not kind or kind.group(1) not in PHYSICAL_GPU_TYPES or not timestamps
            or not TIMESTAMP_CAPS.fullmatch(timestamps.group(1))):
        raise SystemExit(f"FAIL: --require-physical-gpu: {source} reports "
                         f"type={kind.group(1) if kind else '?'} "
                         f"ts={timestamps.group(1) if timestamps else '?'}")
    fixture = re.search(r"\bfx_gpu_us=(\S+)", unquoted)
    if not fixture or not positive(fixture.group(1)):
        raise SystemExit(f"FAIL: {source} missing fixture GPU time")
    for index in range(2):
        frame = re.search(rf"\bwb_f{index}=\S*/gpu_us([^/\s]+)", unquoted)
        if not frame or not positive(frame.group(1)):
            raise SystemExit(f"FAIL: {source} missing wb_f{index} GPU time")
    vendor = re.search(r"\bvendor=(0x[0-9a-f]+)\b", unquoted)
    device = re.search(r"\bdevice_id=(0x[0-9a-f]+)\b", unquoted)
    if not vendor or not device:
        raise SystemExit(f"FAIL: {source} missing Vulkan device identity")
    return vendor[1], device[1], kind[1], timestamps[1]


def run_emu(tools: Tools, abis: list[dict], apk: dict, serial: str | None,
            cycles: int = 0, require_gpu: bool = False) -> dict:
    adb = adb_path(tools)
    device = pick_device(adb, serial)

    def sh(*args: str, timeout: float = 60, check: bool = True) -> subprocess.CompletedProcess:
        return run([adb, "-s", device, "shell", *args], timeout=timeout, check=check)

    deadline = time.monotonic() + 180
    while sh("getprop", "sys.boot_completed", check=False).stdout.strip() != "1":
        if time.monotonic() > deadline:
            raise SystemExit(f"FAIL: --run-emu: {device} did not finish booting in 180s")
        time.sleep(2)
    props = {k: sh("getprop", k).stdout.strip() for k in
             ("ro.product.model", "ro.build.version.release", "ro.build.version.sdk",
              "ro.product.cpu.abi", "ro.hardware.vulkan", "ro.kernel.qemu")}
    print("Device: " + " ".join(f"{k}={v or '?'}" for k, v in props.items()) + f" serial={device}")
    by_abi = {a["abi"]: a for a in abis}
    abi = by_abi.get(props["ro.product.cpu.abi"])
    if abi is None:
        raise SystemExit(f"FAIL: --run-emu: device ABI {props['ro.product.cpu.abi']} not built")

    if require_gpu and props["ro.kernel.qemu"] == "1":
        raise SystemExit(f"FAIL: --require-physical-gpu: {device} is an emulator")
    if sh("pm", "path", APP_ID, check=False).stdout.strip():
        raise SystemExit(f"FAIL: {APP_ID} already installed on {device}, use a clean test device")

    # 1. Native CLI over adb shell.
    remote = f"/data/local/tmp/{CLI_NAME}-{os.getpid()}"
    run([adb, "-s", device, "push", str(ROOT / abi["cli"]), remote], timeout=120)
    try:
        sh("chmod", "755", remote)
        proc = sh(remote, timeout=180, check=False)
    finally:
        sh("rm", "-f", remote, check=False)
    sys.stdout.write(proc.stdout)
    cli_line = next((ln for ln in proc.stdout.splitlines()
                     if ln.startswith("ANDROID_VULKAN_CLI_OK")), None)
    if proc.returncode != 0 or cli_line is None:
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"FAIL: {CLI_NAME} on {device} (exit {proc.returncode})")
    gpu = require_physical_gpu(cli_line, CLI_NAME) if require_gpu else None

    # 2. APK: install, launch SpikeActivity, wait for the self-test line, check liveness.
    run([adb, "-s", device, "install", str(ROOT / apk["path"])], timeout=300)
    try:
        start = sh("am", "start", "-W", "-n", ACTIVITY, timeout=120)
        print("am start: " + " ".join(start.stdout.split()))
        deadline = time.monotonic() + 45
        apk_line = ""
        while time.monotonic() < deadline:
            line = sh("run-as", APP_ID, "cat", "files/selftest.txt", check=False).stdout
            if line.startswith("ANDROID_APK_SELFTEST_") and line.endswith("\n"):
                apk_line = line.strip()
                break
            time.sleep(0.25)
        print(apk_line or "APK self-test did not finish")
        alive = bool(sh("pidof", APP_ID, check=False).stdout.strip())
        if not alive or not apk_line.startswith("ANDROID_APK_SELFTEST_OK "):
            logs = run([adb, "-s", device, "logcat", "-d", "-s", LOG_TAG], check=False)
            sys.stderr.write(logs.stdout[-4000:])
            window = sh("run-as", APP_ID, "cat", "files/window.txt", check=False).stdout.strip()
            if window.startswith("ANDROID_WINDOW_FAIL "):
                raise SystemExit(f"FAIL: APK self-test: {window}")
            raise SystemExit("FAIL: APK self-test failed or process exited")
        session = apk_session(apk_line)
        if gpu and require_physical_gpu(apk_line, "APK self-test") != gpu:
            raise SystemExit("FAIL: CLI and APK Vulkan devices disagree")
        try:
            events = run_lifecycle(sh, cycles, session, require_gpu)
            if gpu and window_gpu(events[0]) != gpu:
                raise SystemExit("FAIL: CLI and window Vulkan devices disagree")
        except SystemExit:
            logs = run([adb, "-s", device, "logcat", "-d", "-s", LOG_TAG], check=False)
            sys.stderr.write(logs.stdout[-6000:])
            raise
    finally:
        sh("am", "force-stop", APP_ID, check=False)
        run([adb, "-s", device, "uninstall", APP_ID], check=False, timeout=120)
    return {"device": device, "props": props, "cli": cli_line, "apk": apk_line, "alive": alive,
            "apk_sha256": apk["sha256"], "lifecycle_cycles": cycles,
            "require_physical_gpu": require_gpu, "gpu": summarize_gpu(events),
            "window_events": events}



def record_emu(tools: Tools, build: dict, args: argparse.Namespace) -> dict:
    """Keep one self-contained report per run, including failed device checks."""
    apk = build["apk"]

    def save(result: dict) -> None:
        now = datetime.now(timezone.utc)
        result.update(build=build, captured_at=now.isoformat(timespec="seconds"), argv=sys.argv)
        data = json.dumps(result, indent=2) + "\n"
        runs = OUT / "runs"
        runs.mkdir(exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=runs, prefix=now.strftime("%Y%m%dT%H%M%SZ-"),
                                         suffix=".json", encoding="utf-8", delete=False) as archive:
            archive.write(data)
        print(f"Android device report: {rel(pathlib.Path(archive.name))}", flush=True)
        (OUT / "emu_summary.json").write_text(data, encoding="utf-8")

    try:
        result = run_emu(tools, build["abis"], apk, args.serial, args.lifecycle, args.require_physical_gpu)
    except (SystemExit, subprocess.SubprocessError, OSError) as exc:
        save({"status": "failed", "device": args.serial, "apk_sha256": apk["sha256"],
              "requested_cycles": args.lifecycle, "require_physical_gpu": args.require_physical_gpu,
              "reason": str(exc)})
        raise
    result["status"] = "passed"
    save(result)
    return result


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--build-only", action="store_true", help="build and verify only (default)")
    mode.add_argument("--run-emu", action="store_true",
                      help="also run the CLI and the APK on a booted adb device/emulator")
    ap.add_argument("--serial", help="with --run-emu: adb serial when several devices are attached")
    ap.add_argument("--lifecycle", type=int, metavar="N", default=0,
                    help="with --run-emu: require N rotation and background/restore cycles")
    ap.add_argument("--require-physical-gpu", action="store_true",
                    help="with --run-emu: reject emulators, software/virtual Vulkan and missing "
                         "GPU timestamps")
    args = ap.parse_args()
    if args.lifecycle < 0 or (args.lifecycle and not args.run_emu):
        ap.error("--lifecycle needs --run-emu and a nonnegative cycle count")
    if args.serial and not args.run_emu:
        ap.error("--serial needs --run-emu")
    if args.require_physical_gpu and not args.run_emu:
        ap.error("--require-physical-gpu needs --run-emu")

    if args.run_emu:
        # A build failure must not leave a previous pass at the current run's path.
        (OUT / "emu_summary.json").unlink(missing_ok=True)
    lock = json.loads(PATCH_LOCK.read_text(encoding="utf-8"))
    OUT.mkdir(parents=True, exist_ok=True)
    tools, info = check_toolchain(lock)
    for k, v in info.items():
        print(f"{k}: {v}")
    commit = git_commit(ROOT)
    runtime = prepare_runtime(lock)
    generated = build_moonbit()
    spirv = compile_shaders(tools)
    abis = []
    for abi in ABIS:
        print(f"Building {abi.name} ({abi.triple}{MIN_API})")
        abis.append(build_abi(tools, abi, generated, runtime))
    print("Packaging APK")
    apk = build_apk(tools, abis)

    summary = {"commit": commit, "toolchain": info, "runtime_lock": {k: v for k, v in lock["sources"].items()},
               "runtime_replacements": len(lock["replacements"]), "spirv_bytes": spirv,
               "abis": abis, "apk": apk}
    (OUT / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print("ANDROID_SPIKE_BUILD_OK min_api=" + str(MIN_API) + " " + " ".join(
        f"{a['abi']}=so:{a['lib_bytes']}B/stripped:{a['lib_stripped_bytes']}B/"
        f"cli_stripped:{a['cli_stripped_bytes']}B/needed:{','.join(a['lib_elf']['needed'])}"
        for a in abis)
        + f" spirv=vert:{spirv['vert']}B/frag:{spirv['frag']}B apk={apk['bytes']}B"
        + f" apksigner=v2:{apk['signature_schemes'].get('v2')}/v3:{apk['signature_schemes'].get('v3')}"
        + f" summary={rel(OUT / 'summary.json')}")

    if args.run_emu:
        emu = record_emu(tools, summary, args)
        print(f"ANDROID_SPIKE_EMU_OK device={emu['device']} summary={rel(OUT / 'emu_summary.json')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

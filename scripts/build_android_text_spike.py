#!/usr/bin/env python3
"""Build the standalone text spike offline, optionally run it on a ready emulator."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
import zipfile
from pathlib import Path

import android_toolchain as android
from android_toolchain import API, BUILD_TOOLS, NDK_VERSION
from probe_source import git_commit

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "platform/android_text_spike"
OUT = ROOT / "_build/android_text_spike"
PACKAGE = "dev.nativebit.textspike"
LIB_NAME = "libnb_text_spike.so"
APK_NAME = "NativeBitAndroidTextSpike.apk"
SCHEMA = 3
MIXED_KINDS = "TCTCTCT"
ABIS = {
    "arm64-v8a": ("aarch64-linux-android", "AArch64"),
    "x86_64": ("x86_64-linux-android", "Advanced Micro Devices X86-64"),
}
SYSTEM_LIBS = {
    "libandroid.so",
    "libjnigraphics.so",
    "liblog.so",
    "libc.so",
    "libm.so",
    "libdl.so",
}


def command(*args, **kwargs):
    return subprocess.run([str(arg) for arg in args], check=True, text=True, **kwargs)


def output(*args, timeout=None):
    return command(*args, capture_output=True, timeout=timeout).stdout


def toolchain(ndk):
    for bin_dir in sorted((ndk / "toolchains/llvm/prebuilt").glob("*/bin")):
        if (bin_dir / "clang++").is_file():
            return bin_dir
    raise RuntimeError(f"Cannot find NDK LLVM tools under {ndk}")


def font_export_boundary(llvm, triple):
    symbols = set(
        re.findall(r"FONT_API\((\w+),", (SOURCE / "native/font_api.inc").read_text())
    )
    if not symbols:
        raise RuntimeError("No font entry points in font_api.inc")
    counts = {}
    for api in (26, 28, 29):
        library = llvm.parent / "sysroot/usr/lib" / triple / str(api) / "libandroid.so"
        exports = set(
            re.findall(
                r"\bGLOBAL\s+DEFAULT\s+\d+\s+(\w+)(?:@@\w+)?\s*$",
                output(llvm / "llvm-readelf", "--dyn-syms", "--wide", library),
                re.MULTILINE,
            )
        )
        present = symbols & exports
        expected = symbols if api == 29 else set()
        if present != expected:
            raise RuntimeError(
                f"{triple} API {api} unexpected font exports: {present ^ expected}"
            )
        counts[api] = len(present)
    return " ".join(f"API{api}={count}/{len(symbols)}" for api, count in counts.items())


def build_native(llvm, temp):
    libraries = {}
    sources = sorted((SOURCE / "native").glob("*.cpp"))
    for abi, (triple, machine) in ABIS.items():
        lib = temp / abi / LIB_NAME
        lib.parent.mkdir()
        command(
            llvm / "clang++",
            f"--target={triple}29",
            "-std=c++17",
            "-fsyntax-only",
            SOURCE / "native/font_probe.cpp",
        )
        command(
            llvm / "clang++",
            f"--target={triple}{API}",
            "-std=c++17",
            "-shared",
            "-fPIC",
            "-Oz",
            "-DNDEBUG",
            "-fvisibility=hidden",
            "-fno-exceptions",
            "-fno-rtti",
            "-Wall",
            "-Wextra",
            "-Werror",
            "-Werror=unguarded-availability",
            "-static-libstdc++",
            f"-Wl,-z,max-page-size={android.PAGE_ALIGN}",
            "-Wl,--no-undefined,--gc-sections,--exclude-libs,ALL,--strip-all,-soname,"
            + LIB_NAME,
            *sources,
            "-landroid",
            "-ljnigraphics",
            "-llog",
            "-lm",
            "-ldl",
            "-o",
            lib,
        )
        elf = output(llvm / "llvm-readelf", "-h", "-d", "--dyn-syms", "--wide", lib)
        needed = set(re.findall(r"Shared library: \[(.*?)\]", elf))
        imports = {
            name
            for name in re.findall(r"\bUND\s+(\w+)", elf)
            if name.startswith(("AFont", "ASystemFontIterator"))
        }
        if (
            not re.search(rf"Machine:\s+{re.escape(machine)}\s*$", elf, re.MULTILINE)
            or not re.search(r"Class:\s+ELF64\s*$", elf, re.MULTILINE)
            or not re.search(r"Type:\s+DYN\b", elf)
            or not {"libjnigraphics.so", "libc.so", "libdl.so"} <= needed <= SYSTEM_LIBS
            or imports
        ):
            raise RuntimeError(
                f"Unexpected ELF for {abi}: needed={sorted(needed)}, API 29 imports={sorted(imports)}"
            )
        for method in (
            "lineMetrics",
            "stagePixels",
            "inspectPixels",
            "stageRects",
            "systemFonts",
            "fontTables",
        ):
            if not re.search(
                rf"\bGLOBAL\s+DEFAULT\s+\d+\s+Java_dev_nativebit_textspike_NativeBench_{method}$",
                elf,
                re.MULTILINE,
            ):
                raise RuntimeError(f"{abi} missing JNI export: {method}")
        print(
            f"ELF_OK {abi} machine={machine!r} needed={','.join(sorted(needed))} "
            f"font_exports[{font_export_boundary(llvm, triple)}] hard_font_imports=0",
            flush=True,
        )
        libraries[abi] = lib
    return libraries


def build(sdk, ndk, java):
    commit = git_commit(ROOT)
    android.check_versions(sdk, ndk, java / "bin/javac")
    llvm = toolchain(ndk)
    android.check_linker(llvm)
    java_bin = java / "bin"
    build_tools = sdk / "build-tools" / BUILD_TOOLS
    android_jar = sdk / f"platforms/android-{API}/android.jar"
    env = dict(
        os.environ,
        JAVA_HOME=str(java),
        PATH=f"{java_bin}{os.pathsep}{os.environ['PATH']}",
    )
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="build-", dir=OUT) as directory:
        temp = Path(directory)
        libraries = build_native(llvm, temp)
        classes = temp / "classes"
        dex = temp / "dex"
        classes.mkdir()
        dex.mkdir()
        command(
            java_bin / "javac",
            "-encoding",
            "UTF-8",
            "--release",
            "17",
            "-classpath",
            android_jar,
            "-d",
            classes,
            *sorted((SOURCE / "java").rglob("*.java")),
        )
        command(
            build_tools / "d8",
            "--release",
            "--min-api",
            API,
            "--lib",
            android_jar,
            "--output",
            dex,
            *sorted(classes.rglob("*.class")),
            env=env,
        )
        unsigned = temp / "unsigned.apk"
        command(
            build_tools / "aapt2",
            "link",
            "-I",
            android_jar,
            "--manifest",
            SOURCE / "AndroidManifest.xml",
            "--min-sdk-version", API,
            "--target-sdk-version", API,
            "-o",
            unsigned,
        )
        with zipfile.ZipFile(
            unsigned, "a", compression=zipfile.ZIP_DEFLATED, compresslevel=9
        ) as apk:
            for path in sorted(dex.glob("classes*.dex")):
                apk.write(path, path.name)
            for abi, library in libraries.items():
                apk.write(library, f"lib/{abi}/{LIB_NAME}")
        aligned = temp / "aligned.apk"
        command(build_tools / "zipalign", "-f", "-P", 16, 4, unsigned, aligned)
        key = OUT / "text-spike-debug.p12"
        if not key.exists():
            new_key = temp / key.name
            command(
                java_bin / "keytool",
                "-genkeypair",
                "-keystore",
                new_key,
                "-storetype",
                "PKCS12",
                "-storepass",
                "android",
                "-alias",
                "androiddebugkey",
                "-keypass",
                "android",
                "-dname",
                "CN=NativeBit Text Spike Debug,O=NativeBit,C=US",
                "-keyalg",
                "RSA",
                "-keysize",
                "2048",
                "-validity",
                "10000",
            )
            os.replace(new_key, key)
        apk = temp / APK_NAME
        signer = build_tools / "apksigner"
        command(
            signer,
            "sign",
            "--ks",
            key,
            "--ks-pass",
            "pass:android",
            "--ks-key-alias",
            "androiddebugkey",
            "--v4-signing-enabled",
            "false",
            "--out",
            apk,
            aligned,
            env=env,
        )
        command(signer, "verify", "--verbose", "--min-sdk-version", API, apk, env=env)
        command(build_tools / "zipalign", "-c", "-P", 16, 4, apk)
        badging = output(build_tools / "aapt2", "dump", "badging", apk)
        android.verify_sdk(badging)
        hashes = {
            abi: hashlib.sha256(lib.read_bytes()).hexdigest() for abi, lib in libraries.items()
        }
        loads = android.verify_payload(apk, LIB_NAME, hashes)
        for badge in (
            f"name='{PACKAGE}'",
            "native-code: 'arm64-v8a' 'x86_64'",
        ):
            if badge not in badging:
                raise RuntimeError(f"APK manifest or ABI check failed: missing {badge}")
        with zipfile.ZipFile(apk) as archive:
            dex_bytes = sum(
                item.compress_size
                for item in archive.infolist()
                if re.fullmatch(r"classes\d*\.dex", item.filename)
            )
            if not dex_bytes or archive.testzip() is not None:
                raise RuntimeError("Missing dex or corrupt APK payload")
            sizes = [f"apk_bytes={apk.stat().st_size}", f"dex_zip_bytes={dex_bytes}"]
            for abi, library in libraries.items():
                sizes += [
                    f"{abi}_so_bytes={library.stat().st_size}",
                    f"{abi}_so_zip_bytes={archive.getinfo(f'lib/{abi}/{LIB_NAME}').compress_size}",
                ]
        for abi, source in libraries.items():
            destination = OUT / "lib" / abi / LIB_NAME
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, destination)
        destination = OUT / apk.name
        summary = {
            "commit": commit,
            "sha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
            "libraries": hashes,
            "load_alignments": loads,
        }
        os.replace(apk, destination)
        (OUT / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
        print(
            f"ANDROID_TEXT_SPIKE_BUILD_OK {' '.join(sizes)} apk={destination}",
            flush=True,
        )
        return destination


def select_device(adb, serial):
    ready = [
        fields[0]
        for line in output(adb, "devices", timeout=10).splitlines()[1:]
        if len(fields := line.split()) >= 2 and fields[1] == "device"
    ]
    if serial:
        if serial not in ready:
            raise RuntimeError(f"adb device {serial} is not ready")
        return serial
    emulators = [device for device in ready if device.startswith("emulator-")]
    if len(emulators) != 1:
        raise RuntimeError(
            f"Expected one ready emulator, found {emulators}. Use --serial to select a ready device."
        )
    return emulators[0]


def read_result(device, token):
    paths = [
        ("cat", f"/sdcard/Android/data/{PACKAGE}/files/text_spike_result.json"),
        ("run-as", PACKAGE, "cat", "files/text_spike_result.json"),
    ]
    for path in paths:
        raw = subprocess.run(
            [*device, "exec-out", *path], check=False, capture_output=True, timeout=5
        )
        if raw.returncode == 0:
            try:
                result = json.loads(raw.stdout)
            except (ValueError, UnicodeError):
                continue
            if isinstance(result, dict) and result.get("run_token") == token:
                return result
    return None


def valid_color_records(fonts):
    records = fonts.get("color_records")
    files = fonts.get("files")
    if not isinstance(records, list) or len(records) != fonts["color_glyphs"] or not isinstance(files, list):
        return False
    matches = 0
    for row in records:
        if not isinstance(row, dict):
            return False
        index, glyph, paint = (row.get(k) for k in ("file_index", "glyph_id", "paint_format"))
        start = row.get("utf16_start")
        if not (type(index) is int and 0 <= index < len(files)
                and type(start) is int and start >= 0
                and type(glyph) is int and 0 <= glyph <= 65535
                and type(paint) is int and 0 <= paint <= 32):
            return False
        face = files[index]
        sfnt = face.get("sfnt") if isinstance(face, dict) else None
        if not isinstance(sfnt, dict) or "error" in sfnt:
            return False
        tags = sfnt.get("tags")
        if not isinstance(tags, list) or not any(t in tags for t in ("COLR", "CBDT", "sbix", "SVG ")):
            return False
        if paint:
            if sfnt.get("colr_version") != 1 or "COLR" not in tags:
                return False
            matches += 1
    return matches == fonts.get("colr_v1_glyphs")


def validate_result(result, sdk, path):
    """Check a device result; return the segment summary for the OK line."""
    if (
        result.get("status") != "ok"
        or result.get("sdk") != sdk
        or result.get("schema") != SCHEMA
    ):
        raise RuntimeError(
            f"Invalid or failed benchmark result: {path} segment_failures="
            f"{(result.get('mixed_segments') or {}).get('failures')} "
            f"segment_error={result.get('segment_error')}"
        )
    fonts = result["system_fonts"]
    if sdk >= 29 and (
        fonts["status"] != "ok"
        or fonts["enumeration"]["status"] != "ok"
        or fonts["enumeration"]["total_faces"] == 0
        or any(case["failed_iterations_including_first"] for case in fonts["matches"])
    ):
        raise RuntimeError(f"API 29+ font probe did not complete: {path}")
    if sdk < 29 and fonts["status"] != "below_api_29":
        raise RuntimeError(f"Unexpected font API result on API {sdk}: {path}")

    mixed = result["mixed_segments"]
    batch = mixed["batch"]
    planes = mixed["planes"]
    zero = {
        "coverage_gaps": mixed["geometry"]["coverage_gaps"],
        "advance_mismatches": mixed["geometry"]["advance_mismatches"],
        "classifier_mismatches": mixed["tint_classification"]["classifier_mismatches"],
        "missing_ink": mixed["tint_classification"]["missing_ink"],
        "segment_mismatches": mixed["hit"]["segment_mismatches"],
        "offset_mismatches": mixed["hit"]["offset_mismatches"],
        "boundary_roundtrip_failures": mixed["hit"]["boundary_roundtrip_failures"],
        "r8_ink_in_color_columns": planes["r8_ink_in_color_columns"],
        "bgra_ink_outside_color_columns": planes["bgra_ink_outside_color_columns"],
        "edge_ink_pixels": planes["edge_ink_pixels"],
        "nonzero_rgb_at_zero_alpha": batch["nonzero_rgb_at_zero_alpha"],
        "non_premultiplied_pixels": batch["non_premultiplied_pixels"],
    }
    problems = [f"{name}={value}" for name, value in zero.items() if value != 0]
    if (
        mixed["status"] != "ok"
        or mixed["failures"]
        or mixed["line_count"] != 1
        or mixed["kinds"] != MIXED_KINDS
    ):
        problems.append(f"status={mixed['status']} kinds={mixed.get('kinds')}")
    if (
        batch["r8_staged_ink"] != batch["r8_plane_ink"]
        or batch["bgra_staged_ink"] != batch["bgra_plane_ink"]
        or not batch["r8_plane_ink"]
        or not batch["bgra_chromatic_pixels"]
        or 0 in planes["chromatic_pixels_by_color_segment"]
    ):
        problems.append("staged ink does not match the R8/BGRA planes")
    segment_fonts = mixed["fonts"]
    if sdk >= 31 and (
        segment_fonts is None
        or segment_fonts.get("color_glyphs", 0) <= 0
        or segment_fonts.get("tintable_glyphs", 0) <= 0
        or segment_fonts.get("unknown_font_glyphs") != 0
        or segment_fonts["tintable_in_color_font"]
        or segment_fonts["color_in_text_font"]
        or not valid_color_records(segment_fonts)
    ):
        problems.append(f"segment font tables: {segment_fonts}")
    if problems:
        raise RuntimeError(
            f"Mixed segment probe failed ({'; '.join(problems)}): {path}"
        )
    colr = "n/a" if segment_fonts is None else segment_fonts["colr_v1_glyphs"]
    return (
        f"segments={mixed['kinds']} r8_ink={batch['r8_plane_ink']} "
        f"bgra_ink={batch['bgra_plane_ink']} colr_v1_glyphs={colr}"
    )


def run_device(adb, apk, serial, timeout):
    OUT.mkdir(parents=True, exist_ok=True)
    serial = select_device(adb, serial)
    device = [str(adb), "-s", serial]
    if (
        output(*device, "shell", "getprop", "sys.boot_completed", timeout=5).strip()
        != "1"
    ):
        raise RuntimeError(f"{serial} has not finished booting")
    sdk = int(
        output(*device, "shell", "getprop", "ro.build.version.sdk", timeout=5).strip()
    )
    if sdk < API:
        raise RuntimeError(f"{serial} API {sdk} is below the APK minimum {API}")
    if PACKAGE in output(*device, "shell", "pm", "list", "packages", PACKAGE, timeout=10):
        raise RuntimeError(f"{PACKAGE} already installed, use a clean test device")
    digest = hashlib.sha256(apk.read_bytes()).hexdigest()
    command(*device, "install", apk, timeout=60)
    try:
        android.check_installed(adb, serial, PACKAGE, digest)
        return run_installed(device, serial, sdk, timeout)
    finally:
        command(*device, "uninstall", PACKAGE, timeout=60)


def run_installed(device, serial, sdk, timeout):
    token = uuid.uuid4().hex
    launch = output(
        *device,
        "shell",
        "am",
        "start",
        "-W",
        "-n",
        f"{PACKAGE}/.TextSpikeActivity",
        "--es",
        "run_token",
        token,
        timeout=30,
    )
    if "Status: ok" not in launch:
        raise RuntimeError(f"Activity launch failed: {launch.strip()}")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = read_result(device, token)
        if result is None:
            time.sleep(0.5)
            continue
        path = OUT / f"result-{token}.json"
        document = json.dumps(result, indent=2, ensure_ascii=False)
        path.write_text(document + "\n", encoding="utf-8")
        print(document, flush=True)
        summary = validate_result(result, sdk, path)
        print(
            f"ANDROID_TEXT_SPIKE_RUN_OK serial={serial} sdk={sdk} abi={result['abi']} "
            f"{summary} result={path}",
            flush=True,
        )
        return result
    logs = output(
        *device,
        "logcat",
        "-d",
        "-t",
        "500",
        "-s",
        "NativeBitTextSpike:V",
        "AndroidRuntime:E",
        timeout=10,
    )
    raise RuntimeError(
        f"No result for {token} within {timeout}s on {serial}\n{logs.strip()}"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument(
        "--build-only", action="store_true", help="build and verify the APK (default)"
    )
    modes.add_argument(
        "--run-emu",
        action="store_true",
        help="build, install and run on a ready adb device",
    )
    parser.add_argument("--serial", help="ready adb serial to use with --run-emu")
    parser.add_argument(
        "--timeout", type=int, default=180, help="seconds to wait for results"
    )
    options = parser.parse_args()
    if options.serial and not options.run_emu:
        parser.error("--serial requires --run-emu")
    if options.timeout < 1:
        parser.error("--timeout must be positive")
    sdk = (
        Path(
            os.environ.get(
                "ANDROID_HOME",
                os.environ.get(
                    "ANDROID_SDK_ROOT", "/opt/homebrew/share/android-commandlinetools"
                ),
            )
        )
        .expanduser()
        .resolve()
    )
    ndk = (
        Path(os.environ.get("ANDROID_NDK_HOME", sdk / "ndk" / NDK_VERSION))
        .expanduser()
        .resolve()
    )
    java = (
        Path(
            os.environ.get(
                "JAVA_HOME",
                "/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home",
            )
        )
        .expanduser()
        .resolve()
    )
    try:
        apk = build(sdk, ndk, java)
        if options.run_emu:
            run_device(sdk / "platform-tools/adb", apk, options.serial, options.timeout)
    except subprocess.CalledProcessError as failure:
        print(f"ANDROID_TEXT_SPIKE_ERROR {failure}", file=sys.stderr)
        if failure.stderr:
            print(failure.stderr, file=sys.stderr)
        return 1
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired) as failure:
        print(f"ANDROID_TEXT_SPIKE_ERROR {failure}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

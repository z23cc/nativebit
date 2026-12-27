#!/usr/bin/env python3
"""Compile the Android window host, run its JVM tests and package the device harness."""

import hashlib
import json
import os
import subprocess
import tempfile
import zipfile
from pathlib import Path

import build_android_spike as spike
from android_toolchain import API, verify_payload, verify_sdk

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "platform/android"
OUT = ROOT / "_build/android_host"


def run(*args):
    subprocess.run([str(arg) for arg in args], check=True)


def build_ax_check(work, compiler, tools, jar, key):
    source = SOURCE / "tests/ax"
    classes, dex = work / "ax-classes", work / "ax-dex"
    dex.mkdir()
    run(*compiler, "-classpath", jar, "-d", classes, source / "AxCheck.java")
    run(tools / "d8", "--release", "--min-api", API, "--lib", jar, "--output", dex,
        *sorted(classes.rglob("*.class")))
    unsigned, signed = work / "ax-unsigned.apk", work / "NativeBitAxCheck.apk"
    run(tools / "aapt2", "link", "-I", jar, "--manifest", source / "AndroidManifest.xml",
        "--min-sdk-version", API, "--target-sdk-version", API, "-o", unsigned)
    with zipfile.ZipFile(unsigned, "a", compression=zipfile.ZIP_DEFLATED) as apk:
        apk.write(dex / "classes.dex", "classes.dex")
    run(tools / "apksigner", "sign", "--ks", key, "--ks-pass", "pass:android",
        "--v4-signing-enabled", "false", "--out", signed, unsigned)
    run(tools / "apksigner", "verify", signed)
    signed.replace(OUT / signed.name)


def build():
    lock = json.loads(spike.PATCH_LOCK.read_text(encoding="utf-8"))
    toolchain, _ = spike.check_toolchain(lock)
    java = Path(os.environ["JAVA_HOME"]) / "bin"
    tools, jar = toolchain.build_tools, toolchain.android_jar
    run("moon", "test", "--target", "native", "experiments/android_host/daily",
        "packages/nativebit/signal/ime_snapshot_test.mbt",
        "packages/nativebit/engine/flex_scroll_test.mbt",
        "packages/nativebit/engine/layout_diff_wbtest.mbt")
    generated = spike.build_moonbit("experiments/android_host", "z23cc/nativebit_experiments/android_host",
                                    ("moonbit_init", "nb_ui_create", "nb_ui_view", "nb_ui_event",
                                     "nb_ui_step", "nb_ui_wait", "nb_ui_close", "nb_ui_scroll", "nb_ui_touch",
                                     "nb_ui_edit", "nb_ui_ax_action"))
    runtime = spike.prepare_runtime(lock)
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as folder:
        work = Path(folder)
        classes = work / "classes"
        dex = work / "dex"
        dex.mkdir()
        compiler = [java / "javac", "--release", 17, "-encoding", "UTF-8", "-Xlint:all", "-Werror"]
        run(*compiler, "-classpath", jar, "-d", classes, *sorted((SOURCE / "java").rglob("*.java")),
            *sorted((SOURCE / "demo").glob("*.java")), SOURCE / "tests/AndroidTextCheck.java",
            SOURCE / "tests/ImeConnectionCheck.java")
        for suite in ("WindowHostTest", "TouchSessionTest", "ImeStateTest", "AxSnapshotTest"):
            run(*compiler, "-classpath", classes, "-d", work / "tests", SOURCE / f"tests/{suite}.java")
            run(java / "java", "-ea", "-classpath", os.pathsep.join(map(str, [classes, work / "tests"])),
                f"dev.nativebit.android.{suite}")
        run(tools / "d8", "--release", "--min-api", API, "--lib", jar, "--output", dex,
            *sorted(classes.rglob("*.class")))
        flags = ["-std=c++17", "-Wall", "-Wextra", "-Werror"]
        run("c++", *flags, "-I", SOURCE / "native", SOURCE / "tests/rotation_test.cpp",
            "-o", work / "rotation_test")
        run(work / "rotation_test")
        library = "libnativebit_vk.so"
        hashes = {}
        for stage, defines in (("vert", ["-DNB_VERTEX"]), ("frag", [])):
            run(toolchain.glslc, f"-fshader-stage={stage}", *defines, "--target-env=vulkan1.1",
                "-O", "-Werror", SOURCE / "native/ui.glsl", "-mfmt=num", "-o", work / f"ui_{stage}.inc")
        for arch in spike.ABIS:
            abi = arch.name
            binary = work / abi / library
            binary.parent.mkdir()
            # Use the same two SPIR-V modules as the APK, without adding readback to WSI.
            run(*toolchain.clang(arch, True), *flags, "-Wno-missing-field-initializers",
                "-O2", "-fPIE", "-pie", *spike.LINK_FLAGS, "-I", work,
                "-I", ROOT / "platform/common", "-I", SOURCE / "native",
                SOURCE / "tests/rotation_gpu.cpp", "-lvulkan", "-o", work / abi / "rotation_gpu")
            cc = (*toolchain.clang(arch, False), "-I", str(spike.moon_home() / "include"),
                  *spike.MOON_C_FLAGS, *spike.CODEGEN_FLAGS, "-fvisibility=hidden")
            jobs = [spike.Job(src, binary.parent / (src.stem + ".o"), cc, False, "moonbit")
                    for src in (generated, *runtime.values())]
            spike.compile_jobs(jobs)
            run(*toolchain.clang(arch, True), *flags, "-Wno-missing-field-initializers",
                "-O2", "-fPIC", "-shared", *spike.LINK_FLAGS, "-fvisibility=hidden",
                "-DNB_VULKAN_PROBE", "-I", work, "-I", ROOT / "platform/common",
                SOURCE / "native/vulkan.cpp", SOURCE / "native/bridge.cpp", *(j.obj for j in jobs),
                "-landroid", "-llog", "-lvulkan", "-ldl", "-lm", "-o", binary)
            hashes[abi] = hashlib.sha256(binary.read_bytes()).hexdigest()
        unsigned = work / "unsigned.apk"
        run(tools / "aapt2", "link", "-I", jar, "--manifest", SOURCE / "demo/AndroidManifest.xml",
            "--min-sdk-version", API, "--target-sdk-version", API, "-o", unsigned)
        with zipfile.ZipFile(unsigned, "a", compression=zipfile.ZIP_DEFLATED) as apk:
            apk.write(dex / "classes.dex", "classes.dex")
            for abi in hashes:
                apk.write(work / abi / library, f"lib/{abi}/{library}", zipfile.ZIP_STORED)
        aligned = work / "aligned.apk"
        run(tools / "zipalign", "-P", "16", "4", unsigned, aligned)
        key = OUT / "debug.p12"
        if not key.exists():
            run(java / "keytool", "-genkeypair", "-keystore", key, "-storepass", "android",
                "-keypass", "android", "-alias", "androiddebugkey", "-keyalg", "RSA",
                "-keysize", "2048", "-validity", "10000", "-dname", "CN=NativeBit Lifecycle Debug")
        signed = work / "NativeBitLifecycle.apk"
        run(tools / "apksigner", "sign", "--ks", key, "--ks-pass", "pass:android",
            "--v4-signing-enabled", "false", "--out", signed, aligned)
        run(tools / "apksigner", "verify", signed)
        run(tools / "zipalign", "-c", "-P", "16", "4", signed)
        verify_sdk(subprocess.check_output([tools / "aapt2", "dump", "badging", signed], text=True))
        verify_payload(signed, library, hashes)
        build_ax_check(work, compiler, tools, jar, key)
        for arch in spike.ABIS:
            (work / arch.name / "rotation_gpu").replace(OUT / f"rotation_gpu-{arch.name}")
        signed.replace(OUT / signed.name)
        print("ANDROID_HOST_BUILD_OK", OUT / signed.name)


if __name__ == "__main__":
    build()

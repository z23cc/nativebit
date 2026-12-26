#!/usr/bin/env python3
"""Compile the Android window host, run its JVM tests and package the device harness."""

import hashlib
import os
import platform
import subprocess
import tempfile
import zipfile
from pathlib import Path

from android_toolchain import (API, BUILD_TOOLS, NDK_VERSION, check_versions,
                               verify_payload, verify_sdk)
from build_android_spike import find_sdk

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "platform/android"
OUT = ROOT / "_build/android_host"


def run(*args):
    subprocess.run([str(arg) for arg in args], check=True)


def build():
    sdk = find_sdk()
    java = Path(os.environ["JAVA_HOME"]) / "bin"
    tools = sdk / "build-tools" / BUILD_TOOLS
    jar = sdk / f"platforms/android-{API}/android.jar"
    ndk = Path(os.getenv("ANDROID_NDK_HOME", sdk / "ndk" / NDK_VERSION))
    check_versions(sdk, ndk, java / "javac")
    host = "darwin" if platform.system() == "Darwin" else "linux"
    llvm = ndk / "toolchains/llvm/prebuilt" / f"{host}-x86_64" / "bin"
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as folder:
        work = Path(folder)
        classes = work / "classes"
        dex = work / "dex"
        dex.mkdir()
        compiler = [java / "javac", "--release", 17, "-encoding", "UTF-8", "-Xlint:all", "-Werror"]
        run(*compiler, "-classpath", jar, "-d", classes, *sorted((SOURCE / "java").rglob("*.java")),
            *sorted((SOURCE / "demo").glob("*.java")))
        run(*compiler, "-classpath", classes, "-d", work / "tests", SOURCE / "tests/WindowHostTest.java")
        run(java / "java", "-ea", "-classpath", os.pathsep.join(map(str, [classes, work / "tests"])),
            "dev.nativebit.android.WindowHostTest")
        run(tools / "d8", "--release", "--min-api", API, "--lib", jar, "--output", dex,
            *sorted(classes.rglob("*.class")))
        flags = ["-std=c++17", "-Wall", "-Wextra", "-Werror"]
        run("c++", *flags, "-I", SOURCE / "native", SOURCE / "tests/rotation_test.cpp",
            "-o", work / "rotation_test")
        run(work / "rotation_test")
        library = "libnativebit_vk.so"
        hashes = {}
        for abi, triple in (("arm64-v8a", "aarch64"), ("x86_64", "x86_64")):
            binary = work / abi / library
            binary.parent.mkdir()
            run(llvm / f"{triple}-linux-android{API}-clang++", *flags,
                "-Wno-missing-field-initializers", "-O2", "-fPIC", "-shared", "-static-libstdc++",
                "-fvisibility=hidden", "-DNB_VULKAN_PROBE", "-Wl,--no-undefined",
                "-Wl,-z,max-page-size=16384", SOURCE / "native/vulkan.cpp",
                "-landroid", "-llog", "-lvulkan", "-o", binary)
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
        signed.replace(OUT / signed.name)
        print("ANDROID_HOST_BUILD_OK", OUT / signed.name)


if __name__ == "__main__":
    build()

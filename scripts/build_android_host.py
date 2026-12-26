#!/usr/bin/env python3
"""Compile the Android window host, run its JVM tests and package the device harness."""

import os
import subprocess
import tempfile
import zipfile
from pathlib import Path

from android_toolchain import API, BUILD_TOOLS, NDK_VERSION, check_versions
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
    check_versions(sdk, Path(os.getenv("ANDROID_NDK_HOME", sdk / "ndk" / NDK_VERSION)),
                   java / "javac")
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as folder:
        work = Path(folder)
        classes = work / "classes"
        dex = work / "dex"
        dex.mkdir()
        compiler = [java / "javac", "--release", 17, "-encoding", "UTF-8", "-Xlint:all", "-Werror"]
        run(*compiler, "-classpath", jar, "-d", classes, *sorted((SOURCE / "java").rglob("*.java")),
            SOURCE / "demo/LifecycleActivity.java")
        run(*compiler, "-classpath", classes, "-d", work / "tests", SOURCE / "tests/WindowHostTest.java")
        run(java / "java", "-ea", "-classpath", os.pathsep.join(map(str, [classes, work / "tests"])),
            "dev.nativebit.android.WindowHostTest")
        run(tools / "d8", "--release", "--min-api", API, "--lib", jar, "--output", dex,
            *sorted(classes.rglob("*.class")))
        unsigned = work / "unsigned.apk"
        run(tools / "aapt2", "link", "-I", jar, "--manifest", SOURCE / "demo/AndroidManifest.xml",
            "--min-sdk-version", API, "--target-sdk-version", API, "-o", unsigned)
        with zipfile.ZipFile(unsigned, "a", compression=zipfile.ZIP_DEFLATED) as apk:
            apk.write(dex / "classes.dex", "classes.dex")
        aligned = work / "aligned.apk"
        run(tools / "zipalign", "4", unsigned, aligned)
        key = OUT / "debug.p12"
        if not key.exists():
            run(java / "keytool", "-genkeypair", "-keystore", key, "-storepass", "android",
                "-keypass", "android", "-alias", "androiddebugkey", "-keyalg", "RSA",
                "-keysize", "2048", "-validity", "10000", "-dname", "CN=NativeBit Lifecycle Debug")
        signed = work / "NativeBitLifecycle.apk"
        run(tools / "apksigner", "sign", "--ks", key, "--ks-pass", "pass:android",
            "--v4-signing-enabled", "false", "--out", signed, aligned)
        run(tools / "apksigner", "verify", signed)
        signed.replace(OUT / signed.name)
        print("ANDROID_HOST_BUILD_OK", OUT / signed.name)


if __name__ == "__main__":
    build()

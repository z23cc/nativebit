"""Shared Android 16 build inputs and signed payload checks for both probes."""

import hashlib
import json
import re
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

LOCK_FILE = Path(__file__).resolve().parents[1] / "platform/android_spike/android36.json"
LOCK = json.loads(LOCK_FILE.read_text())
API = LOCK["api"]
BUILD_TOOLS = LOCK["build_tools"]
NDK_VERSION = LOCK["ndk_version"]
PAGE_ALIGN = 16384
MACHINES = {"arm64-v8a": 183, "x86_64": 62}


def check_versions(sdk, ndk, javac):
    platform = sdk / "platforms" / f"android-{API}"
    for directory, expected in (
        (platform, {"Pkg.Revision": LOCK["platform_revision"], "AndroidVersion.ApiLevel": str(API)}),
        (sdk / "build-tools" / BUILD_TOOLS, {"Pkg.Revision": BUILD_TOOLS}),
        (ndk, {"Pkg.Revision": NDK_VERSION}),
    ):
        props = (directory / "source.properties").read_text()
        for key, value in expected.items():
            found = re.findall(rf"^{re.escape(key)}\s*=\s*(.*?)\s*$", props, re.M)
            if found != [value]:
                raise ValueError(f"{directory}: expected {key}={value}, found {found}")
    version = subprocess.check_output([javac, "-version"], text=True).strip()
    if version.split()[1].split(".")[0] != str(LOCK["jdk_major"]):
        raise ValueError(f"Expected JDK {LOCK['jdk_major']}, found {version}")
    if json.loads((ndk / "meta/platforms.json").read_text())["max"] < API:
        raise ValueError(f"NDK does not support API {API}")


def check_linker(llvm):
    with tempfile.TemporaryDirectory() as directory:
        for abi, triple in (("arm64-v8a", "aarch64-linux-android"), ("x86_64", "x86_64-linux-android")):
            lib = Path(directory) / "probe.so"
            subprocess.run(
                [llvm / "clang", f"--target={triple}{API}", "-x", "c", "-", "-shared",
                 "-Wl,--no-undefined", "-o", lib],
                input=f'_Static_assert(__ANDROID_API__ == {API}, "wrong API"); int probe(void) {{return 0;}}',
                text=True, check=True)
            load_alignments(lib.read_bytes(), abi)


def load_alignments(data, abi):
    # Decode ELF64 directly. readelf renders executable flags as two columns ("R E").
    if len(data) < 64 or data[:6] != b"\x7fELF\x02\x01":
        raise ValueError(f"{abi}: expected little-endian ELF64")
    if struct.unpack_from("<HH", data, 16) != (3, MACHINES[abi]):
        raise ValueError(f"{abi}: wrong ELF type or machine")
    start, = struct.unpack_from("<Q", data, 32)
    size, count = struct.unpack_from("<HH", data, 54)
    if size != 56 or start < 64 or start + size * count > len(data):
        raise ValueError(f"{abi}: invalid program header table")
    loads = []
    for index in range(count):
        kind, _, offset, addr, _, length, mem, align = struct.unpack_from(
            "<II6Q", data, start + size * index)
        if kind != 1:
            continue
        if (align < PAGE_ALIGN or align & (align - 1) or (addr - offset) % align
                or length > mem or offset + length > len(data)):
            raise ValueError(f"{abi}: invalid PT_LOAD[{index}] alignment={align:#x}")
        loads.append(align)
    if not loads:
        raise ValueError(f"{abi}: no PT_LOAD")
    return loads


def verify_sdk(badging):
    for label, pattern in (
        ("minSdk", r"^minSdkVersion:'(\d+)'$"),
        ("targetSdk", r"^targetSdkVersion:'(\d+)'$"),
        ("compileSdk", r"^package: .*? compileSdkVersion='(\d+)'"),
    ):
        values = re.findall(pattern, badging, re.M)
        if values != [str(API)]:
            raise ValueError(f"Expected {label} {API}, got {values}")


def verify_payload(apk, library, hashes):
    expected = {f"lib/{abi}/{library}": abi for abi in MACHINES}
    with zipfile.ZipFile(apk) as archive:
        names = [n for n in archive.namelist() if n.endswith(".so")]
        if sorted(names) != sorted(expected):
            raise ValueError(f"Unexpected native library set: {names}")
        loads = {}
        for name, abi in expected.items():
            data = archive.read(name)
            loads[abi] = load_alignments(data, abi)
            # Tie the signed bytes to the exact binary checked for exports and dependencies.
            if hashlib.sha256(data).hexdigest() != hashes[abi]:
                raise ValueError(f"{name}: differs from checked library")
        return loads


def check_installed(adb, serial, package, expected):
    device = [adb, "-s", serial, "shell"]
    paths = subprocess.check_output([*device, "pm", "path", package], text=True, timeout=15).splitlines()
    if len(paths) != 1 or not paths[0].startswith("package:/"):
        raise ValueError(f"Expected a single installed APK for {package}")
    output = subprocess.check_output(
        [*device, "sha256sum", paths[0].removeprefix("package:")], text=True, timeout=30)
    if output.split()[:1] != [expected]:
        raise ValueError(f"Installed {package} differs from signed APK")

#!/usr/bin/env python3
"""Build once, collect on two phones, replay Android 16 evidence without adb or iOS."""

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

import android_toolchain as android
import build_android_spike as window
import build_android_text_spike as text
from check_device_evidence import ANDROID_MIN_CYCLES, android_evidence, check_file
from probe_source import git_commit

ROOT = window.ROOT
PROBES = {"window": window, "text": text}
FAMILIES = ("adreno", "mali")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def build(directory):
    commit = git_commit(ROOT)
    require(re.fullmatch("[0-9a-f]{40}", commit), "Build needs a clean Git commit")
    require(not directory.exists(), "Use a fresh bundle directory")
    for module in PROBES.values():
        subprocess.run([sys.executable, module.__file__, "--build-only"], cwd=ROOT, check=True)
    summary = json.loads((window.OUT / "summary.json").read_text())
    text_build = json.loads((text.OUT / "summary.json").read_text())
    require(commit == summary["commit"] == text_build["commit"] == git_commit(ROOT),
            "Source changed during build")
    directory.mkdir(parents=True)
    probes = {
        "window": {"sha256": summary["apk"]["sha256"],
                   "libraries": {a["abi"]: a["lib_stripped_sha256"] for a in summary["abis"]}},
        "text": {key: text_build[key] for key in ("sha256", "libraries")},
    }
    manifest = {"commit": commit, "lock": android.LOCK, "probes": probes, "cli": {}}
    for module in PROBES.values():
        shutil.copyfile(module.OUT / module.APK_NAME, directory / module.APK_NAME)
    for item in summary["abis"]:
        abi = item["abi"]
        shutil.copyfile(ROOT / item["cli"], directory / f"cli-{abi}")
        manifest["cli"][abi] = item["cli_sha256"]
    verify_bundle(directory, manifest, commit)
    (directory / "build.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"ANDROID_BUNDLE_OK {commit} {directory}")


def verify_bundle(directory, manifest, commit):
    require(re.fullmatch("[0-9a-f]{40}", commit) and manifest["commit"] == commit,
            "Missing, dirty or unexpected build commit")
    require(manifest["lock"] == android.LOCK, "Wrong Android toolchain lock")
    for role, module in PROBES.items():
        record = manifest["probes"][role]
        apk = directory / module.APK_NAME
        require(record["sha256"] == window.sha256(apk), f"{role} APK SHA-256 mismatch")
        android.verify_payload(apk, module.LIB_NAME, record["libraries"])
    for abi in android.MACHINES:
        require(manifest["cli"][abi] == window.sha256(directory / f"cli-{abi}"),
                f"{abi} CLI SHA-256 mismatch")


def collect(directory, manifest, args):
    require(not args.output.exists(), "Choose a new device report path")
    tools, _ = window.check_toolchain(android.LOCK)
    adb = window.adb_path(tools)
    abis = [{"abi": abi, "cli": str(directory / f"cli-{abi}")} for abi in android.MACHINES]
    apk = dict(manifest["probes"]["window"], path=str(directory / window.APK_NAME))
    window.OUT.mkdir(parents=True, exist_ok=True)
    options = argparse.Namespace(serial=args.serial, lifecycle=ANDROID_MIN_CYCLES,
                                 require_physical_gpu=True)
    result = window.record_emu(tools, {"commit": manifest["commit"], "abis": abis, "apk": apk}, options)
    result["text"] = {
        "commit": manifest["commit"], "apk_sha256": manifest["probes"]["text"]["sha256"],
        "device": args.serial, "result": text.run_device(adb, directory / text.APK_NAME, args.serial, 180),
    }
    args.output.parent.mkdir(exist_ok=True, parents=True)
    with args.output.open("x") as report:
        json.dump(result, report, indent=2, allow_nan=False)
    family = result["gpu"]["family"]
    evaluate(args.output, family, manifest, {})
    print(f"ANDROID_DEVICE_OK {family} {args.output}")


def evaluate(path, family, manifest, check):
    data = android_evidence(path, family, check)
    props = data["props"]
    sdk = int(props["ro.build.version.sdk"])
    abi = props["ro.product.cpu.abi"]
    require(sdk >= android.API and abi == "arm64-v8a", "Expected Android 16+ arm64 device")
    require(data["page_size"] in (4096, 16384), "Missing or invalid page size")
    require(check["captured_at"], "Missing capture timestamp")
    require(data["build"]["commit"] == data["text"]["commit"] == manifest["commit"],
            "Mixed or unexpected source commit")
    for role, report in (("window", data), ("text", data["text"])):
        require(report["apk_sha256"] == manifest["probes"][role]["sha256"],
                f"{role} APK differs from bundle")
    names = []
    for source in ("cli", "apk"):
        line = data[source]
        require(f" abi={abi} min_api={android.API} sdk={sdk} " in line,
                f"{source} API or ABI mismatch")
        name = re.search(r' gpu="([^"]+)"', line)
        if not name or family not in FAMILIES or not name[1].lower().startswith(family):
            raise ValueError(f"Expected {family} hardware GPU")
        names.append(name[1])
    require(names[0] == names[1], "GPU models disagree")
    result = data["text"]["result"]
    require(data["text"]["device"] == data["device"] and result["abi"] == abi
            and result["fingerprint"] and result["fingerprint"] == props["ro.build.fingerprint"],
            "Window and text devices disagree")
    require(re.fullmatch("[a-f0-9]{32}", result["run_token"]), "Missing text run token")
    require(result["mixed_segments"]["hit"]["grapheme_centers"] == 28,
            "Incomplete grapheme hit checks")
    try:
        check["text"] = text.validate_result(result, sdk, path)
    except RuntimeError as error:
        raise ValueError(str(error)) from error
    check.update(page_size=data["page_size"], gpu_model=names[0])


def verdict(args, manifest):
    checks = {family: check_file(getattr(args, family), evaluate, family, manifest)
              for family in FAMILIES}
    if all(c["status"] == "passed" for c in checks.values()):
        if checks["adreno"]["device"]["serial"] == checks["mali"]["device"]["serial"]:
            raise ValueError("Two distinct physical devices required")
        status = "passed"
    else:
        status = "blocked"
    return {"status": status, "commit": manifest["commit"], "checks": checks}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("build")
    run = commands.add_parser("collect")
    run.add_argument("--serial", required=True)
    run.add_argument("--output", required=True, type=Path)
    check = commands.add_parser("check")
    check.add_argument("--expected-commit", required=True)
    for family in FAMILIES:
        check.add_argument("--" + family, type=Path)
    args = parser.parse_args()
    directory = args.bundle.resolve()
    if args.action == "build":
        build(directory)
        return 0
    manifest = json.loads((directory / "build.json").read_text())
    commit = args.expected_commit if args.action == "check" else git_commit(ROOT)
    verify_bundle(directory, manifest, commit)
    if args.action == "collect":
        collect(directory, manifest, args)
        return 0
    report = verdict(args, manifest)
    print(json.dumps(report, indent=2, allow_nan=False))
    return 0 if report["status"] == "passed" else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, TypeError, KeyError, RuntimeError, subprocess.SubprocessError) as exc:
        sys.exit(f"Android admission failed: {exc}")

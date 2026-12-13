#!/usr/bin/env python3
"""Summarize saved Phase 5 device probe results offline."""

import argparse
import json
from datetime import datetime, timezone
from pathlib import Path

import build_android_spike as android
import check_ios_admission as ios

ANDROID_MIN_CYCLES = 10


def android_evidence(path: Path, family: str, check: dict) -> None:
    summary = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(summary, dict):
        raise TypeError("Android summary must be an object")
    props = summary.get("props", {})
    cycles = summary.get("lifecycle_cycles")
    check.update(
        device={"serial": summary.get("device"), "properties": props},
        build={"apk_sha256": summary.get("apk_sha256")},
        cycles=cycles,
        requested_cycles=summary.get("requested_cycles"),
        gpu=summary.get("gpu"),
    )
    if summary.get("status") != "passed":
        reason = summary.get("reason") or summary.get("status")
        raise ValueError(f"Android probe did not report success: {reason}")
    if summary.get("require_physical_gpu") is not True:
        raise ValueError("Android probe must run with --require-physical-gpu")
    serial = summary.get("device")
    if not serial or not summary.get("apk_sha256"):
        raise ValueError("Android device serial or APK hash missing")
    if serial.startswith("emulator-") or props.get("ro.kernel.qemu") not in ("", "0"):
        raise ValueError("Android emulator or missing physical device evidence")
    version_props = ("ro.product.model", "ro.build.version.release", "ro.build.version.sdk")
    if not all(props.get(key) for key in version_props):
        raise ValueError("Android model or system version missing")
    if type(cycles) is not int or cycles < ANDROID_MIN_CYCLES:
        raise ValueError(f"Android requires at least {ANDROID_MIN_CYCLES} lifecycle cycles")
    if summary.get("alive") is not True:
        raise ValueError("Android APK liveness evidence missing")
    for name, prefix in (("cli", "ANDROID_VULKAN_CLI_OK "), ("apk", "ANDROID_APK_SELFTEST_OK ")):
        line = summary.get(name, "")
        if not line.startswith(prefix):
            raise ValueError(f"Android {name} success record missing")
        android.require_physical_gpu(line, name)

    # The producer already checks lifecycle behavior on-device. Check that the
    # saved result carries every checkpoint and the corresponding GPU evidence.
    events = summary.get("window_events", [])
    if len(events) != 1 + 4 * cycles or events[0].get("stage") != "initial":
        raise ValueError("Android lifecycle checkpoints missing or incomplete")
    for offset in range(1, len(events), 4):
        turn, return_turn, background, restored = (e.get("stage") for e in events[offset:offset + 4])
        if ({turn, return_turn} != {"landscape", "portrait"}
                or (background, restored) != ("background", "restored")):
            raise ValueError("Android lifecycle checkpoint order is invalid")
    gpu_identity = None
    previous_generation = 0
    for event in events:
        generation = event["generation"]
        if type(generation) is not int or generation <= previous_generation:
            raise ValueError(f"Android {event['stage']} generation {generation!r} must be an integer "
                             f"greater than {previous_generation}")
        previous_generation = generation
        if event["stage"] == "background":
            continue
        problem = android.check_window_evidence(event, generation, require_gpu=True)
        if problem:
            raise ValueError(f"Android {event['stage']} generation {generation}: {problem}")
        identity = tuple(event[key] for key in ("vk_vendor", "vk_device", "vk_type", "ts"))
        if gpu_identity is not None and gpu_identity != identity:
            raise ValueError("Vulkan device or timestamp capability changed during the Android run")
        gpu_identity = identity
    gpu = android.summarize_gpu(events)
    if gpu.get("family") != family:
        raise ValueError(f"expected {family} GPU, found {gpu.get('family')}")
    if gpu != summary.get("gpu"):
        raise ValueError("Android GPU summary disagrees with window events")


def ios_evidence(path: Path, check: dict) -> None:
    verdict = ios.evaluate(ios.load_jsonl(path))
    check["verdict"] = verdict
    check["reasons"] = verdict["reasons"]


def check_file(path: Path | None, evaluate, *args) -> dict:
    check = {"status": "blocked", "source": str(path) if path is not None else None,
             "captured_at": None, "reasons": []}
    if path is None:
        check["reasons"].append("input file not provided")
        return check
    try:
        evaluate(path, *args, check)
    except OSError as exc:
        check["reasons"].append(f"cannot read input: {exc}")
        return check
    except (SystemExit, ValueError, TypeError, AttributeError, KeyError, OverflowError) as exc:
        check["reasons"].append(f"invalid or rejected evidence: {exc}")
    try:
        json.dumps(check, allow_nan=False)
    except ValueError:
        return {"status": "failed", "source": check["source"], "captured_at": None,
                "reasons": ["evidence contains a non-finite JSON number"]}
    check["status"] = "failed" if check["reasons"] else "passed"
    return check


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--android-adreno", type=Path, help="Adreno device emu_summary.json")
    parser.add_argument("--android-mali", type=Path, help="Mali device emu_summary.json")
    parser.add_argument("--ios", type=Path, help="iOS device admission session JSONL")
    args = parser.parse_args(argv)

    checks = {
        "android_adreno": check_file(args.android_adreno, android_evidence, "adreno"),
        "android_mali": check_file(args.android_mali, android_evidence, "mali"),
        "ios": check_file(args.ios, ios_evidence),
    }
    passed = all(check["status"] == "passed" for check in checks.values())
    report = {
        "status": "passed" if passed else "blocked",
        "generated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "checks": checks,
        "manual_checks": {
            "windows": {"status": "manual_required", "guide": "docs/windows-acceptance.md"},
            "safari": {"status": "manual_required", "guide": "docs/device-evidence.md#safari"},
        },
    }
    print(json.dumps(report, indent=2, ensure_ascii=True, allow_nan=False))
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())

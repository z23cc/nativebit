#!/usr/bin/env python3
"""Summarize saved Phase 5 device probe results offline."""

import argparse
import json
import re
from datetime import datetime, timezone
from pathlib import Path

import build_android_spike as android

ANDROID_MIN_CYCLES = 10


def captured_at(value: str | None) -> str | None:
    if value is None:
        return None  # Older probes did not record wall time.
    timestamp = datetime.fromisoformat(value[:-1] + "+00:00" if value.endswith("Z") else value)
    if timestamp.tzinfo is None:
        raise ValueError("captured_at needs a time zone")
    return timestamp.astimezone(timezone.utc).isoformat(timespec="seconds")


def android_evidence(path: Path, family: str, check: dict) -> dict:
    summary = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(summary, dict):
        raise TypeError("Android summary must be an object")
    props = summary.get("props", {})
    cycles = summary.get("lifecycle_cycles")
    build = summary.get("build", {})
    check.update(
        captured_at=captured_at(summary.get("captured_at")),
        device={"serial": summary.get("device"), "properties": props},
        build={"apk_sha256": summary.get("apk_sha256"), "commit": build.get("commit")},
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
    if "build" in summary and build["apk"]["sha256"] != summary["apk_sha256"]:
        raise ValueError("Android build and device APK hashes disagree")
    if serial.startswith("emulator-") or props.get("ro.kernel.qemu") not in ("", "0"):
        raise ValueError("Android emulator or missing physical device evidence")
    version_props = ("ro.product.model", "ro.build.version.release", "ro.build.version.sdk")
    if not all(props.get(key) for key in version_props):
        raise ValueError("Android model or system version missing")
    if type(cycles) is not int or cycles < ANDROID_MIN_CYCLES:
        raise ValueError(f"Android requires at least {ANDROID_MIN_CYCLES} lifecycle cycles")
    if summary.get("alive") is not True:
        raise ValueError("Android APK liveness evidence missing")
    events = summary.get("window_events", [])
    if not isinstance(events, list) or len(events) != 1 + 4 * cycles:
        raise ValueError("Android lifecycle checkpoints missing or incomplete")
    session = android.apk_session(summary["apk"])
    trace = android.WindowTrace(session, events[0]["pid"], require_gpu=True)
    for event in events:
        trace.append(event)
    for name, prefix in (("cli", "ANDROID_VULKAN_CLI_OK "), ("apk", "ANDROID_APK_SELFTEST_OK ")):
        line = summary.get(name, "")
        if not line.startswith(prefix):
            raise ValueError(f"Android {name} success record missing")
        if android.require_physical_gpu(line, name) != android.window_gpu(events[0]):
            raise ValueError(f"Android {name} and window Vulkan devices disagree")
    gpu = android.summarize_gpu(events)
    if gpu.get("family") != family:
        raise ValueError(f"expected {family} GPU, found {gpu.get('family')}")
    if gpu != summary.get("gpu"):
        raise ValueError("Android GPU summary disagrees with window events")
    return summary


def ios_evidence(path: Path, check: dict) -> None:
    import check_ios_admission as ios

    runs = ios.load_jsonl(path)
    verdict = ios.evaluate(runs)
    check["captured_at"] = captured_at(runs[-1].get("captured_at")) if runs else None
    check["build"] = verdict.get("build")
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
    parser.add_argument("--expected-commit", help="require a full Git commit ID for every mobile build")
    args = parser.parse_args(argv)
    if args.expected_commit is not None and not re.fullmatch(r"[a-f0-9]{40}", args.expected_commit):
        parser.error("--expected-commit requires a full lowercase Git commit ID")

    checks = {
        "android_adreno": check_file(args.android_adreno, android_evidence, "adreno"),
        "android_mali": check_file(args.android_mali, android_evidence, "mali"),
        "ios": check_file(args.ios, ios_evidence),
    }
    if args.expected_commit:
        for check in checks.values():
            if check["status"] == "passed" and check["build"].get("commit") != args.expected_commit:
                check["status"] = "failed"
                check["reasons"].append(f"build does not match expected commit {args.expected_commit}")
    passed = all(check["status"] == "passed" for check in checks.values())
    report = {
        "status": "passed" if passed else "blocked",
        "expected_commit": args.expected_commit,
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

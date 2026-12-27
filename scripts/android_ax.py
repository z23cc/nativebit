"""Run A6 UiAutomation checks on an isolated Android device, without enabling TalkBack."""

import argparse
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time
from uuid import uuid4
import xml.etree.ElementTree as ET

from android_toolchain import API, BUILD_TOOLS

OUT = Path(__file__).resolve().parents[1] / "_build/android_host"
APP = "dev.nativebit.lifecycle"
CHECK = "dev.nativebit.axcheck"
APKS = {APP: "NativeBitLifecycle.apk", CHECK: "NativeBitAxCheck.apk"}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def healthy(log):
    require(not re.search(r"FATAL|refused|DEVICE_LOST", log, re.I), "Runtime rejected a frame or action")


def publication(log):
    healthy(log)
    events = [line for line in log.splitlines() if line.startswith("ax ")]
    require(len(events) == 3 and events[0] == "ax active=true" and events[2] == "ax active=false",
            "Expected one publish between subscribe and unsubscribe")
    match = re.fullmatch(r"ax revision=([1-9]\d*) nodes=([1-9]\d*)", events[1])
    if not match:
        raise ValueError("Missing or invalid AX snapshot")
    return int(match[1]), int(match[2])


def service_result(output, log):
    healthy(log)
    lines = [s.strip() for s in output.splitlines() if s.strip()]
    require(lines == ["INSTRUMENTATION_RESULT: result=AX_SERVICE_OK", "INSTRUMENTATION_CODE: -1"],
            "AX instrumentation did not confirm successful actions")
    inset = 0
    accepted = False
    editing = False
    for line in log.splitlines():
        if line.startswith("editor session="):
            editing = bool(re.fullmatch(r"editor session=[1-9]\d*", line))
            inset, accepted = 0, False
        elif editing and line.startswith("viewport="):
            match = re.search(r"\bimeBottom=(\d+)\]$", line)
            inset, accepted = int(match[1]) if match else 0, False
        elif inset and re.fullmatch(r"window=\d+ generation=\d+ status=ACCEPTED wait=-?\d+", line):
            accepted = True
    require(accepted, "No accepted frame with a visible keyboard after editor click")
    return inset


def tree(xml):
    try:
        root = ET.fromstring(xml)
    except ET.ParseError:
        raise ValueError("Invalid accessibility dump") from None

    require(root.get("rotation") in ("0", "2"), "Keep the test phone upright in portrait")

    def visible(node):
        if node.get("package") != APP or node.get("visible-to-user") == "false":
            return False
        bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
        if not bounds:
            return False
        left, top, right, bottom = map(int, bounds.groups())
        return right > left and bottom > top

    nodes = [n for n in root.iter("node") if visible(n)]
    roles = [n.get("class") for n in nodes if n.get("clickable") == "true"]
    require(any(n.get("class") == "android.widget.TextView" and n.get("text") == "今日清单"
                for n in nodes), "Missing visible heading")
    require(roles.count("android.widget.EditText") == 4 and roles.count("android.widget.Button") == 1,
            "Expected four visible fields and one counter in portrait")


def run(serial, directory):
    def adb(*args):
        try:
            result = subprocess.run(["adb", "-s", serial, *args], capture_output=True, text=True, timeout=120)
        except subprocess.TimeoutExpired:
            raise ValueError(f"adb {args[0]} timed out") from None
        if args[0] == "install" and result.returncode:
            code = re.search(r"Failure \[(-?\d+|INSTALL_[A-Z_]+)", result.stderr + result.stdout)
            if code:
                raise ValueError("Install failed with code " + code[1])
        require(result.returncode == 0, f"adb {args[0]} failed")
        return result.stdout.strip()

    def shell(*args):
        return adb("shell", *args)

    def accessibility():
        return shell("settings", "get", "secure", "accessibility_enabled")

    def foreground():
        require(any("mCurrentFocus=" in line and APP + "/" in line
                    for line in shell("dumpsys", "window").splitlines()), "Sample lost window focus")

    def uninstall(package):
        require("Success" in adb("uninstall", package), "Could not remove " + package)

    api = int(shell("getprop", "ro.build.version.sdk"))
    require(api >= API and accessibility() == "0", "Need Android 16+ without an active accessibility service")
    packages = shell("pm", "list", "packages", "-u", "dev.nativebit").splitlines()
    require(not any("package:" + p in packages for p in APKS), "Test package already present")
    sdk = Path(os.environ["ANDROID_HOME"]) / "build-tools" / BUILD_TOOLS
    hashes = {}
    for package, name in APKS.items():
        apk = directory / name
        badging = subprocess.check_output([sdk / "aapt2", "dump", "badging", apk], text=True)
        require(badging.startswith(f"package: name='{package}' "), "Wrong test APK")
        subprocess.run([sdk / "apksigner", "verify", apk], check=True)
        hashes[name] = hashlib.sha256(apk.read_bytes()).hexdigest()

    with ExitStack() as cleanup:
        for package, name in APKS.items():
            print("Installing", name, flush=True)
            require("Success" in adb("install", "-R", directory / name), "Install not confirmed for " + name)
            cleanup.callback(uninstall, package)
            path = shell("pm", "path", package).removeprefix("package:")
            require(shell("sha256sum", path).split()[0] == hashes[name], "Installed APK hash mismatch")
        require("Status: ok" in shell("am", "start", "-W", "-n", APP + "/.UiActivity"), "Launch failed")
        pid = shell("pidof", APP)
        require(pid.isdigit(), "No unique sample process")

        def logs():
            return adb("logcat", "-d", "-v", "raw", "--pid=" + pid, "-s", "NativeBitUi")

        def log_delta(previous):
            current = logs()
            require(current.startswith(previous), "Log history changed during measurement")
            return current[len(previous):].strip()

        deadline = time.monotonic() + 10
        while "status=ACCEPTED" not in logs():
            require(time.monotonic() < deadline, "No accepted initial frame")
            time.sleep(.1)
        observations = []
        for _ in range(2):
            foreground()
            previous = logs()
            path = "/data/local/tmp/nativebit-" + uuid4().hex + ".xml"
            try:
                shell("uiautomator", "dump", path)
                tree(adb("exec-out", "cat", path))
            finally:
                shell("rm", "-f", path)
            time.sleep(.5)
            rev, count = publication(log_delta(previous))
            require(accessibility() == "0", "Accessibility remained active")
            observations.append((rev, count))
        require(observations[0][0] != observations[1][0], "Resubscription reused a stale revision")
        previous = logs()
        time.sleep(.7)
        require("status=" not in log_delta(previous), "Idle sample kept rendering")
        foreground()
        previous = logs()
        output = shell("am", "instrument", "-w", CHECK + "/.AxCheck")
        deadline = time.monotonic() + 8
        while True:
            try:
                inset = service_result(output, log_delta(previous))
                break
            except ValueError:
                if time.monotonic() >= deadline:
                    raise
                time.sleep(.1)
        foreground()
        require(shell("pidof", APP) == pid, "Sample restarted")
        healthy(logs())
    require(accessibility() == "0", "Accessibility state changed")
    return dict(apks=hashes, api=api, pageSize=int(shell("getconf", "PAGE_SIZE")),
                publications=observations, keyboardInsetPx=inset, result="AX_SERVICE_OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--directory", type=Path, default=OUT)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    require(not args.output.exists(), "Choose a new report path")
    evidence = run(args.serial, args.directory)
    with args.output.open("x") as stream:
        json.dump(evidence, stream, indent=2)
        stream.write("\n")
    print("AX_SERVICE_OK", args.output)

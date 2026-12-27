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


VIEWPORT = re.compile(
    r"viewport=Geometry\[width=(\d+), height=(\d+), density=[\d.]+, rotation=([0-3]), "
    r"left=\d+, top=(\d+), right=\d+, bottom=(\d+), imeVisible=(true|false), imeBottom=(\d+)\]"
)
ACCEPTED = re.compile(r"window=\d+ generation=\d+ status=ACCEPTED wait=-?\d+")


def viewport_frame(log, rotation, *, editing, floating=False):
    # A new viewport invalidates any earlier accepted frame, including one before rotation.
    ready = not editing
    inset = None
    accepted = False
    for line in log.splitlines():
        if line.startswith("editor session="):
            ready = editing and bool(re.fullmatch(r"editor session=[1-9]\d*", line))
            inset, accepted = None, False
        elif line.startswith("viewport="):
            inset, accepted = None, False
            match = VIEWPORT.fullmatch(line)
            if not ready or not match:
                continue
            w, h, turn, top, bottom, visible, ime = match.groups()
            if int(turn) != rotation or (int(w) > int(h)) != bool(rotation % 2):
                continue
            if editing and floating:
                if visible == "true" and int(ime) == 0 and int(bottom) < int(h) - int(top):
                    inset = 0
            elif editing:
                if visible == "true" and int(bottom) < int(ime) < int(h) - int(top):
                    inset = int(ime)
            elif visible == "false" and int(ime) == 0:
                inset = 0
        elif inset is not None and ACCEPTED.fullmatch(line):
            accepted = True
    return inset if accepted else None


def service_result(output, log, rotation=0, *, floating=False):
    healthy(log)
    lines = [s.strip() for s in output.splitlines() if s.strip()]
    expected = "AX_FLOATING_ACTIONS_OK" if floating else "AX_SERVICE_OK"
    require(lines == [f"INSTRUMENTATION_RESULT: result={expected}", "INSTRUMENTATION_CODE: -1"],
            "AX instrumentation did not confirm successful actions")
    inset = viewport_frame(log, rotation, editing=True, floating=floating)
    mode = "floating" if floating else "docked"
    require(inset is not None, f"No accepted frame with a {mode} IME at rotation {rotation}")
    return inset


def tree(xml):
    try:
        root = ET.fromstring(xml)
    except ET.ParseError:
        raise ValueError("Invalid accessibility dump") from None

    rotation = root.get("rotation", "")
    require(rotation in ("0", "2"), "Keep the test phone upright in portrait")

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
    return int(rotation)


def run(serial, directory, *, with_floating=False):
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
        portrait = 0
        for _ in range(2):
            foreground()
            previous = logs()
            path = "/data/local/tmp/nativebit-" + uuid4().hex + ".xml"
            try:
                shell("uiautomator", "dump", path)
                turn = tree(adb("exec-out", "cat", path))
                if observations:
                    require(turn == portrait, "Device rotated between subscriptions")
                portrait = turn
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

        def exercise(rotation, *, floating=False):
            foreground()
            previous = logs()
            mode = "floating" if floating else "docked"
            print(f"Checking {mode} IME at rotation {rotation}", flush=True)
            output = shell("am", "instrument", "-w", "-e", "ime", mode, CHECK + "/.AxCheck")
            # Instrumentation has finished. Only delivery of the frame log can lag.
            deadline = time.monotonic() + 8
            while True:
                delta = log_delta(previous)
                if ("INSTRUMENTATION_CODE: -1" not in output or time.monotonic() >= deadline
                        or viewport_frame(delta, rotation, editing=True, floating=floating) is not None):
                    break
                time.sleep(.1)
            inset = service_result(output, delta, rotation, floating=floating)
            foreground()
            require(shell("pidof", APP) == pid, "Sample restarted")
            healthy(logs())
            require(accessibility() == "0", "Accessibility remained active")
            return inset

        def landscape_pass(*, floating):
            nonlocal pid
            landscape = {}
            for rotation, key in ((1, "L"), (3, "V")):
                # The counter and editor must start fresh. Rotate only the sample Activity.
                require("Status: ok" in shell("am", "start", "-S", "-W", "-n", APP + "/.UiActivity"),
                        "Relaunch failed")
                pid = shell("pidof", APP)
                require(pid.isdigit(), "No unique sample process")
                foreground()
                shell("input", "keyevent", "KEYCODE_" + key)
                deadline = time.monotonic() + 10
                while viewport_frame(logs(), rotation, editing=False) is None:
                    require(time.monotonic() < deadline, f"No accepted landscape frame at rotation {rotation}")
                    time.sleep(.1)
                landscape[str(rotation)] = exercise(rotation, floating=floating)
            return landscape

        inset = exercise(portrait)
        extra = {}
        if with_floating:
            extra["floatingInsetsPx"] = landscape_pass(floating=True)
            print("Switch the floating keyboard to docked now. Keep the sample open.", flush=True)
            deadline = time.monotonic() + 240
            while True:
                require(shell("pidof", APP) == pid, "Sample restarted during docking")
                current = logs()
                healthy(current)
                docked = viewport_frame(current, 3, editing=True)
                if docked is not None:
                    extra["transitionInsetPx"] = docked
                    break
                require(time.monotonic() < deadline, "No docked frame after floating IME")
                time.sleep(.5)
        landscape = landscape_pass(floating=False)
    require(accessibility() == "0", "Accessibility state changed")
    return dict(apks=hashes, api=api, pageSize=int(shell("getconf", "PAGE_SIZE")),
                publications=observations, keyboardInsetPx=inset, landscapeInsetsPx=landscape,
                result="AX_SERVICE_OK", **extra)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--directory", type=Path, default=OUT)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--with-floating", action="store_true",
                        help="Also check floating landscape IME, then wait for manual docking")
    args = parser.parse_args()
    require(not args.output.exists(), "Choose a new report path")
    evidence = run(args.serial, args.directory, with_floating=args.with_floating)
    with args.output.open("x") as stream:
        json.dump(evidence, stream, indent=2)
        stream.write("\n")
    print("AX_SERVICE_OK", args.output)

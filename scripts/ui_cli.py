"""UI commands share NativeBit's normal preflight, isolated workspace and host build."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys

from nativebit import within_directory

COMMANDS = {
    "snapshot": "render the app to a new PNG",
    "tree": "dump semantic nodes, focus and selection as JSON",
    "inspect": "inspect semantic state, paint data and viewport warnings",
    "actions": "list the app's current Web actions as JSON",
    "replay": "run a JSON interaction script",
    "test-ui": "check UI snapshots against a visual baseline",
}


def add_commands(commands) -> None:
    for command, help_text in COMMANDS.items():
        parser = commands.add_parser(command, help=help_text, description=help_text)
        parser.add_argument("project", type=Path)
        parser.add_argument("--locked", action="store_true")
        parser.add_argument("--size", default="1024x768", help="logical WIDTHxHEIGHT")
        parser.add_argument("--target", choices=["web", "macos"] if command == "snapshot" else ["web"],
                            default="web")
        parser.add_argument("--scale", type=float, default=1, help="Web device scale (1–3)")
        parser.add_argument("--at", type=int, help="Web virtual time after startup in ms (default 64)")
        parser.add_argument("--theme", choices=["light", "dark"], help="Web prefers-color-scheme")
        parser.add_argument("--browser", choices=["chromium", "webkit"], help="default chromium")
        if command in ("replay", "test-ui"):
            parser.add_argument("--script", type=Path, required=command == "replay")
            parser.add_argument("--out-dir", type=Path, help="fresh directory, default under PROJECT/_build")
        else:
            parser.add_argument("--out", type=Path, required=command == "snapshot")
        if command in ("actions", "inspect"):
            parser.add_argument("--script", type=Path, help="run a JSON interaction script before reading state")
        if command == "inspect":
            parser.add_argument("--actions", action="store_true", help="include the current Web actions")
            parser.add_argument("--damage", action="store_true", help="include Web Canvas repaint counts and pixel area")
            parser.add_argument("--layout", action="store_true", help="include Web layout passes and computed/reused node counts")
            parser.add_argument("--updates", action="store_true", help="include Web view build and reuse counters")
        if command == "test-ui":
            parser.add_argument("--baseline-dir", type=Path, help="default PROJECT/tests/baselines/ENV")
            parser.add_argument("--record", action="store_true", help="create a new baseline after all steps pass")


def _destination(path: Path, sdk: Path) -> Path:
    if path.is_symlink() or path.exists():
        raise ValueError(f"UI output already exists: {path}")
    result = path.resolve()
    if within_directory(result, sdk):
        raise ValueError(f"write UI outputs outside the SDK: {path}")
    return result


def validate(args: argparse.Namespace, project: Path, sdk: Path) -> None:
    if not re.fullmatch(r"[1-9][0-9]{0,3}x[1-9][0-9]{0,3}", args.size):
        raise ValueError("expected --size WIDTHxHEIGHT")
    args.width, args.height = map(int, args.size.split("x"))
    if not 1 <= args.scale <= 3 or max(args.width, args.height) * args.scale > 4096:
        raise ValueError("expected scale 1–3 and at most 4096 physical pixels per side")
    if args.at is not None and not 0 <= args.at <= 10000:
        raise ValueError("expected --at 0–10000 ms")
    if args.target == "macos" and (args.browser or args.theme or args.at is not None or args.scale != 1):
        raise ValueError("macOS captures the first frame at scale 1 without Web options")
    if args.command not in ("replay", "test-ui"):
        if args.out:
            args.out = _destination(args.out, sdk)
        if args.command in ("actions", "inspect") and args.script:
            args.scene = json.loads(args.script.read_text(encoding="utf-8"))
        return
    script = args.script or project / "tests/ui.json"
    args.scene = json.loads(script.read_text(encoding="utf-8"))
    if args.out_dir:
        args.out_dir = _destination(args.out_dir, sdk)
    if args.command == "test-ui":
        env = f"{sys.platform}-{args.browser or 'chromium'}-{args.size}@{args.scale:g}-{args.theme or 'light'}"
        baseline = args.baseline_dir or project / "tests/baselines" / env
        args.baseline_dir = _destination(baseline, sdk) if args.record else baseline.resolve()
        if not args.record and not args.baseline_dir.is_dir():
            raise ValueError(f"missing baseline directory: {baseline}")
        if args.out_dir and (within_directory(args.out_dir, args.baseline_dir)
                             or within_directory(args.baseline_dir, args.out_dir)):
            raise ValueError("use separate output and baseline directories")


def snapshot_mac(args, project: Path, binary: Path) -> int:
    args.out.parent.mkdir(parents=True, exist_ok=True)
    result = subprocess.run([binary, "--nb-snapshot", args.out, "--nb-size", args.size],
                            cwd=project, stdout=sys.stderr, timeout=60, check=True)
    if not args.out.is_file():
        raise ValueError("macOS entry did not produce a snapshot")
    print(json.dumps({"ok": True, "out": str(args.out), "target": "macos"}))
    return result.returncode


def run_web(args, site: Path) -> int:
    runner = Path(__file__).with_name("ui_runner.mjs")
    config = json.dumps({**vars(args), "site": site}, default=str)
    return subprocess.run(["node", runner], input=config.encode(), timeout=120).returncode

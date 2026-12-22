#!/usr/bin/env python3
"""Build and verify the source checkout's stripped Web preview release."""

import subprocess
import sys
from pathlib import Path

from repo_layout import package_id

REPO_ROOT = Path(__file__).resolve().parent.parent
PREVIEW_PACKAGE = "examples/web_preview"


def main() -> int:
    commands = [
        ["moon", "check", "--deny-warn", "--target", "wasm-gc", PREVIEW_PACKAGE],
        ["moon", "test", "--target", "wasm-gc", "-p", package_id(PREVIEW_PACKAGE)],
        ["moon", "build", "--target", "wasm-gc", "--release", "--strip", PREVIEW_PACKAGE],
        [sys.executable, "-B", "bench/run_bench.py", "--mode", "ci", "--skip-native"],
        ["node", "scripts/check_web_preview.cjs"],
    ]
    try:
        for command in commands:
            subprocess.run(command, cwd=REPO_ROOT, check=True)
    except subprocess.CalledProcessError as error:
        print(f"Web preview check failed: {error}", file=sys.stderr)
        return error.returncode if error.returncode > 0 else 1
    except OSError as error:
        print(f"Web preview check failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

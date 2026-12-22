"""Record the source revision used by both mobile probes."""

import pathlib
import subprocess


def git_commit(root: pathlib.Path) -> str:
    try:
        status = subprocess.run(
            ["git", "status", "--porcelain=v2", "--branch"], cwd=root,
            capture_output=True, check=True, text=True,
        ).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"
    commit = next((line.removeprefix("# branch.oid ") for line in status
                   if line.startswith("# branch.oid ")), "unknown")
    return commit + ("-dirty" if any(not line.startswith("# ") for line in status) else "")

"""Choose the jobs of stable_check.yml for this run. Writes `jobs` and `systems` as JSON lines for GITHUB_OUTPUT.

A commit is checked before it lands: on a candidate branch, whose commit is a child of it and differs only in the
workflow file that starts the run, and on a Mac by scripts/local_ci.py, which leaves a commit status. Main does not
repeat a job that passed in one of the two places. The macOS part of the portable packages counts only from the Mac.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STARTER = ".github/workflows/phase4_probes.yml"
CORE = ("core-check", "core-release")
SYSTEMS = ("ubuntu-24.04", "windows-latest", "macos-latest")


def job_ids() -> list[str]:
    text = (ROOT / ".github/workflows/stable_check.yml").read_text(encoding="utf-8")
    return [name for name in re.findall(r"(?m)^  ([a-z][a-z-]*):\n    name:", text) if name != "plan"]


def github(path: str) -> dict:
    ask = ["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}"]
    # Without an answer everything runs again, so one lost request gets a second try.
    try:
        return json.loads(subprocess.check_output(ask))
    except subprocess.CalledProcessError:
        time.sleep(3)
        return json.loads(subprocess.check_output(ask))


def passed(sha: str, api=github) -> set[str]:
    """The jobs that succeeded, in every part, on one candidate run of exactly this commit."""
    done: set[str] = set()
    for run in api("actions/runs?event=workflow_dispatch&per_page=100")["workflow_runs"]:
        if run["name"] != "NativeBit-candidate" or f"-{sha[:7]}" not in run["head_branch"]:
            continue
        change = api(f"compare/{sha}...{run['head_sha']}")
        if change["ahead_by"] != 1 or change["behind_by"] or [f["filename"] for f in change["files"]] != [STARTER]:
            continue
        parts: dict[str, list[bool]] = {}
        for job in api(f"actions/runs/{run['id']}/jobs?per_page=100")["jobs"]:
            parts.setdefault(job["name"].split(" (")[0], []).append(job["conclusion"] == "success")
        done |= {name for name, results in parts.items() if all(results)}
    return done


def local(sha: str, api=github) -> set[str]:
    """The jobs that scripts/local_ci.py reported for exactly this commit."""
    found = api(f"commits/{sha}/status")["statuses"]
    return {s["context"][6:] for s in found if s["context"].startswith("local/") and s["state"] == "success"}


def plan(event: str, sha: str, wanted: str, api=github) -> tuple[list[str], list[str]]:
    jobs = job_ids()
    if event == "workflow_dispatch":
        names = wanted.split()
        systems = SYSTEMS if "macos-core" in names else SYSTEMS[:2]
        return [name for name in jobs if not names or name in names], list(systems)
    done: set[str] = set()
    here: set[str] = set()
    if event == "push":
        try:
            done, here = passed(sha, api), local(sha, api)
        except (subprocess.CalledProcessError, KeyError, ValueError) as error:
            print(f"cannot read what passed before, running everything: {error!r}")
            done = set()
    systems = (() if done.issuperset(CORE) else SYSTEMS[:2]) + (() if here.issuperset(CORE) else SYSTEMS[2:])
    left = [name for name in jobs if (systems if name in CORE else name not in done | here)]
    # A matrix may not be empty, even in a job that is left out.
    return left, list(systems or SYSTEMS)


if __name__ == "__main__":
    jobs, systems = plan(os.environ["GITHUB_EVENT_NAME"], os.environ["GITHUB_SHA"], os.environ.get("NB_JOBS", ""))
    lines = f"jobs={json.dumps(jobs)}\nsystems={json.dumps(systems)}\n"
    print(lines, end="")
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        out.write(lines)

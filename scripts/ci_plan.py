"""Choose the jobs of stable_check.yml for this run. Writes `jobs` and `systems` as JSON lines for GITHUB_OUTPUT.

A commit is checked on a candidate branch before it lands. The candidate commit is a child of it and differs only in
the workflow file that starts the run. Main does not repeat a job that passed there. Candidates leave out the macOS
part of the portable packages, so main always runs that part.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STARTER = ".github/workflows/phase4_probes.yml"
CORE = ("core-check", "core-release")
SYSTEMS = ("ubuntu-24.04", "windows-latest", "macos-latest")


def job_ids() -> list[str]:
    text = (ROOT / ".github/workflows/stable_check.yml").read_text(encoding="utf-8")
    return [name for name in re.findall(r"(?m)^  ([a-z][a-z-]*):\n    name:", text) if name != "plan"]


def github(path: str) -> dict:
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}"]))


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


def plan(event: str, sha: str, wanted: str, api=github) -> tuple[list[str], list[str]]:
    jobs = job_ids()
    if event == "workflow_dispatch":
        names = wanted.split()
        systems = SYSTEMS if "macos-core" in names else SYSTEMS[:2]
        return [name for name in jobs if not names or name in names], list(systems)
    done = set()
    if event == "push":
        try:
            done = passed(sha, api)
        except (subprocess.CalledProcessError, KeyError, ValueError) as error:
            print(f"cannot read the candidate runs, running everything: {error!r}")
    core = done.issuperset(CORE)
    return [name for name in jobs if name in CORE or name not in done], list(SYSTEMS[2:] if core else SYSTEMS)


if __name__ == "__main__":
    jobs, systems = plan(os.environ["GITHUB_EVENT_NAME"], os.environ["GITHUB_SHA"], os.environ.get("NB_JOBS", ""))
    lines = f"jobs={json.dumps(jobs)}\nsystems={json.dumps(systems)}\n"
    print(lines, end="")
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as out:
        out.write(lines)

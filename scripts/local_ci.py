"""Run the macOS jobs of stable_check.yml on this Mac, with the steps exactly as the workflow has them.

    python3 -B scripts/local_ci.py                        all of them
    python3 -B scripts/local_ci.py macos-tools            one of them
    python3 -B scripts/local_ci.py --report               and tell GitHub which ones passed

GitHub shows a passed job as the commit status `local/<job>`, and main leaves such a job out (scripts/ci_plan.py).
The commit has to be on GitHub already, on any branch. macos-host has no place here: it opens windows, takes the
focus and writes to the clipboard.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/stable_check.yml"
JOBS = ("core-check", "core-release", "macos-tools", "macos-webkit")
# The registry belongs to every build on this Mac.
SKIP = ("moon update",)
RUNS_ON_MACOS = {
    "matrix.os == 'ubuntu-24.04'": False,
    "matrix.os == 'windows-latest'": False,
    "matrix.os != 'macos-latest'": False,
    "matrix.os != 'windows-latest'": True,
    "&retry_windows_setup runner.os == 'Windows' && steps.moonbit_setup.outcome == 'failure'": False,
}
MACOS = {
    "env.CORE_PYTHON": "python3",
    "runner.os": "macOS",
    "runner.os == 'Windows' && 'python' || 'python3'": "python3",
}


def fields(text: str, indent: int) -> dict[str, str]:
    """The keys of one YAML mapping as the workflow writes them: a value on the line, or a block below it."""
    found = {}
    for pair in re.finditer(rf"(?m)^ {{{indent}}}([A-Za-z_-]+):(.*)\n((?: {{{indent + 2}}}.*\n|\n)*)", text):
        value, block = pair[2].strip(), textwrap.dedent(pair[3]).strip()
        if value == ">-":
            block = " ".join(block.split("\n"))
        found[pair[1]] = block if value in ("", "|", ">-") else value
    return found


def variables(text: str) -> dict[str, str]:
    return {name: value.strip("\"'") for name, value in re.findall(r"(?m)^([A-Z][A-Z0-9_]*): (.*)$", text)}


def steps(job: str, workflow: str) -> tuple[dict[str, str], list[dict[str, str]]]:
    """The environment of a job and its steps with a script."""
    block = re.search(rf"(?ms)^  {job}:\n(.*?)(?=^  [#a-z]|\Z)", workflow)[1]
    head, body = block.split("    steps:\n")
    found = [fields("        " + step, 8) for step in re.split(r"(?m)^      - ", body)[1:]]
    return variables(fields(head, 4).get("env", "")), [step for step in found if "run" in step]


def releases(workflow: str) -> list[dict[str, str]]:
    rows = re.findall(r"\{ part: ([^,]+), targets: ([^,]+), tests: (\w+) \}", workflow)
    return [{"part": part, "targets": targets, "tests": tests} for part, targets, tests in rows]


def fill(script: str, values: dict[str, str]) -> str:
    return re.sub(r"\$\{\{\s*(.*?)\s*\}\}", lambda found: values[found[1]], script)


def run_job(job: str, matrix: dict[str, str], logs: Path) -> bool:
    env, todo = steps(job, WORKFLOW.read_text(encoding="utf-8"))
    label = f"{job} ({matrix['part']})" if matrix else job
    good = True
    with tempfile.TemporaryDirectory() as folder:
        outputs = Path(folder) / "outputs"
        outputs.touch()
        for number, step in enumerate(todo):
            if step["name"] in SKIP or ("if" in step and not RUNS_ON_MACOS[step["if"]]):
                continue
            made = dict(line.split("=", 1) for line in outputs.read_text(encoding="utf-8").splitlines() if "=" in line)
            values = {**MACOS, **{f"steps.pure.outputs.{name}": value for name, value in made.items()}}
            if matrix:
                values["matrix.targets"] = matrix["targets"]
                values["steps.pure.outputs[matrix.tests]"] = made.get(matrix["tests"], "")
            script = fill(step["run"], values)
            started = time.monotonic()
            log = logs / f"{label.replace(' ', '-')}-{number}.log"
            # The variables of the job that are expressions, like CORE_PYTHON, are filled into the script above.
            extra = {k: v for k, v in {**env, **variables(step.get("env", ""))}.items() if "${{" not in v}
            with log.open("wb") as output:
                code = subprocess.run(
                    ["bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", script], cwd=ROOT,
                    env={**os.environ, **extra, "GITHUB_OUTPUT": str(outputs)}, stdout=output,
                    stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, check=False).returncode
            print(f"{'ok  ' if code == 0 else 'FAIL'} {time.monotonic() - started:4.0f}s {label}: {step['name']}", flush=True)
            if code:
                good = False
                print("\n".join(log.read_text(encoding="utf-8", errors="replace").splitlines()[-40:]), flush=True)
    return good


def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("jobs", nargs="*", metavar="job", help=", ".join(JOBS))
    parser.add_argument("--report", action="store_true")
    args = parser.parse_args()
    if sys.platform != "darwin" or not set(args.jobs) <= set(JOBS):
        parser.error(f"on a Mac, any of {', '.join(JOBS)}")
    commit = git("rev-parse", "HEAD")
    if git("status", "--porcelain"):
        parser.error("commit the changes first, a result belongs to one commit")
    logs = ROOT / "_build/local_ci"
    logs.mkdir(parents=True, exist_ok=True)
    # A hosted Mac starts without the host library, and an old one here would hide a job that does not build it.
    shutil.rmtree(ROOT / "_build/macos", ignore_errors=True)
    failed = []
    for job in args.jobs or JOBS:
        parts = releases(WORKFLOW.read_text(encoding="utf-8")) if job == "core-release" else [{}]
        started = time.monotonic()
        good = all([run_job(job, part, logs) for part in parts])
        if git("rev-parse", "HEAD") != commit or git("status", "--porcelain"):
            print(f"FAIL {job} changed the checkout\n{git('status', '--short')}")
            good = False
        if not good:
            failed.append(job)
        elif args.report:
            repo = subprocess.check_output(["gh", "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner"],
                                           cwd=ROOT, text=True).strip()
            subprocess.run(["gh", "api", "--silent", f"repos/{repo}/statuses/{commit}", "-f", "state=success",
                            "-f", f"context=local/{job}", "-f",
                            f"description=Passed on a Mac in {(time.monotonic() - started) / 60:.0f} min"], check=True)
    print(f"LOCAL_CI_FAIL {' '.join(failed)}" if failed else f"LOCAL_CI_PASS {commit[:8]}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

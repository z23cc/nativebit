"""Compare accepted frames against the last revision with a plain application root."""

import pathlib
import re
import shutil
import statistics
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
BASE = "9263c3bd76b8dc3aa61c75ac04dc40cbfeacd7e1"
CASE = pathlib.Path("tests/microbench/root_frame_bench_test.mbt")


def measure(root):
    result = subprocess.run(
        ["moon", "bench", "--target", "wasm-gc", "--release", str(CASE)],
        cwd=root, check=True, stdout=subprocess.PIPE, text=True,
    )
    units = {"ns": 0.001, "µs": 1, "ms": 1000}
    values = [
        float(mean) * units[unit]
        for mean, unit in re.findall(r"^\s*([\d.]+) (ns|µs|ms) ±", result.stdout, re.M)
    ]
    if len(values) != 2:
        raise ValueError(result.stdout)
    return values


def main():
    with tempfile.TemporaryDirectory() as folder:
        old = pathlib.Path(folder)
        archive = old / "baseline.tar"
        subprocess.run(
            ["git", "archive", "-o", str(archive), BASE, "moon.mod", "moon.work",
             "packages/nativebit", "packages/runtime/moon.mod", "apps/moon.mod",
             "experiments/moon.mod", "bench/moon.mod", "examples/moon.mod",
             "tests/moon.mod", "tests/microbench"],
            cwd=ROOT, check=True,
        )
        subprocess.run(["tar", "-xf", str(archive)], cwd=old, check=True)
        shutil.copyfile(ROOT / CASE, old / CASE)
        samples = {old: [], ROOT: []}
        for i in range(5):
            for root in ((old, ROOT) if i % 2 == 0 else (ROOT, old)):
                values = measure(root)
                samples[root].append(values)
                print(i + 1, BASE[:9] if root == old else "current", *values, flush=True)
        baseline, current = [
            [statistics.median(series) for series in zip(*runs)]
            for runs in samples.values()
        ]
        print(f"Median µs, ordinary {baseline[0]} -> {current[0]}, "
              f"WorkbenchExt {baseline[1]} -> {current[1]}")
        if current[0] > 2 * baseline[0]:
            raise SystemExit("Ordinary frame exceeded twice the baseline time")


if __name__ == "__main__":
    main()

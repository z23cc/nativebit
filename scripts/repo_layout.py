"""MoonBit source roots relative to the checkout and their import prefixes."""

from pathlib import Path

SDK = "packages/nativebit"
MODULES = {
    SDK: "z23cc/nativebit",
    "packages/runtime": "z23cc/nativebit_runtime",
    "apps": "z23cc/nativebit_apps",
    "bench": "z23cc/nativebit_benchmarks",
    "examples": "z23cc/nativebit_examples",
    "experiments": "z23cc/nativebit_experiments",
    "tests": "z23cc/nativebit_tests",
}


# Direct dependencies between local modules. SDK consumers bring their own workspace.
LOCAL_DEPS = {
    SDK: (),
    "packages/runtime": (SDK,),
    "apps": (SDK,),
    "examples": (SDK,),
    "bench": (SDK, "packages/runtime"),
    "experiments": (SDK, "apps"),
    "tests": (SDK, "examples"),
}


def source_root(source: str | Path) -> str:
    path = Path(source)
    for root in MODULES:
        if path.is_relative_to(root):
            return root
    raise ValueError(f"Unknown MoonBit source directory {source}")


def package_id(source: str | Path) -> str:
    root = source_root(source)
    return (Path(MODULES[root]) / Path(source).relative_to(root)).as_posix()


def package_source(name: str) -> Path | None:
    path = Path(name)
    for root, module in MODULES.items():
        if path.is_relative_to(module):
            return Path(root) / path.relative_to(module)
    return None

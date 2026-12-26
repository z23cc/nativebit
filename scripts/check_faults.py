#!/usr/bin/env python3
"""Every fault code has a number of its own, a section in docs/faults.md and a test that makes it."""

import collections, pathlib, re, sys

from repo_layout import SDK

ROOT = pathlib.Path(__file__).resolve().parent.parent
source = (ROOT / SDK / "signal/fault.mbt").read_text(encoding="utf-8")

body = re.search(r"enum FaultCode \{(.*?)\n\}", source, re.S)
codes = re.findall(r"^  ([A-Z]\w+)$", body[1], re.M) if body else []
numbers = {code: int(number) for code, number in re.findall(r"^    ([A-Z]\w+) => (\d+)$", source, re.M)}
if not codes or set(codes) != set(numbers):
    sys.exit(f"fault.mbt: codes {sorted(codes)} and numbers {sorted(numbers)} differ")
twice = [n for n, times in collections.Counter(numbers.values()).items() if times > 1]
if twice:
    sys.exit(f"fault.mbt: {twice} given to more than one mistake")

page = (ROOT / "docs/faults.md").read_text(encoding="utf-8")
sections = dict(re.findall(r"^## NB(\d{4})\n\n\*\*`(\w+)`", page, re.M))
wanted = {f"{number:04}": code for code, number in numbers.items()}
if sections != wanted:
    sys.exit(f"docs/faults.md has {sections}, fault.mbt has {wanted}")

tests = "".join(
    path.read_text(encoding="utf-8")
    for package in ("signal", "testkit")
    for path in sorted((ROOT / SDK / package).glob("*test.mbt"))
)
# A test names the code it expects: in `expect_fault`, or in the list it compares with.
untested = [
    code for code in codes
    if not re.search(rf"expect_fault\(\s*{code}\b|assert_eq\([^;]*?\[[^\]]*\b{code}\b", tests)
]
if untested:
    sys.exit(f"no test makes the mistakes {untested}")

print("Fault codes PASS:", ", ".join(f"NB{number} {code}" for number, code in sorted(wanted.items())))

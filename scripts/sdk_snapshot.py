"""Verify an extracted NativeBit SDK and record its content identity."""

from __future__ import annotations

import hashlib
import json
import re
import sys
import tempfile
from pathlib import Path

MANIFEST = "nativebit-sdk.json"
LEGACY_TARGETS = ["macos", "windows-x64", "web"]
TARGETS = [*LEGACY_TARGETS, "linux-x64"]
LOCK = "nativebit.lock"


def read_json(path: Path) -> dict:
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"expected a regular file: {path}")
    try:
        data = json.loads(path.read_bytes())
    except ValueError as exc:
        raise ValueError(f"invalid JSON in {path}: {exc}") from exc
    if not isinstance(data, dict) or type(data.get("format")) is not int or data["format"] != 1:
        raise ValueError(f"expected format 1 in {path}")
    return data


def verify_files(sdk: Path, hashes: dict) -> None:
    # Walk the extraction, not paths supplied by the manifest. Moon also compiles
    # additional sources that were never part of the archive.
    remaining = set(hashes)
    directories = [sdk]
    while directories:
        for path in directories.pop().iterdir():
            name = path.relative_to(sdk).as_posix()
            if path.is_symlink():
                raise ValueError(f"unexpected SDK symlink: {name}")
            if path.is_dir():
                if name not in ("_build", ".mooncakes") and path.name != "__pycache__":
                    directories.append(path)
            elif name != MANIFEST and path.name != ".DS_Store":
                if name not in remaining:
                    raise ValueError(f"unexpected SDK file: {name}")
                if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != hashes[name]:
                    raise ValueError(f"modified SDK file: {name}")
                remaining.remove(name)
    if remaining:
        raise ValueError(f"missing SDK file: {min(remaining)}")


def identify(sdk: Path, module: str, version: str) -> dict | None:
    path = sdk / MANIFEST
    if not path.exists() and not path.is_symlink():
        return None
    manifest = read_json(path)
    hashes = manifest.get("sha256")
    if (manifest.get("module") != module or manifest.get("version") != version
            or manifest.get("targets") not in (LEGACY_TARGETS, TARGETS) or not isinstance(hashes, dict)
            or "moon.mod" not in hashes):
        raise ValueError(f"invalid SDK metadata in {path}, check moon.mod and targets")
    try:
        verify_files(sdk, hashes)
    except ValueError as exc:
        raise ValueError(f"{exc} in {sdk}. Extract a fresh copy of the SDK ZIP.") from exc
    canonical = json.dumps(manifest, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    return {
        "format": 1,
        "module": module,
        "version": version,
        "sha256": hashlib.sha256(canonical.encode("utf-8")).hexdigest(),
    }


def read_lock(path: Path) -> dict | None:
    if not path.exists() and not path.is_symlink():
        return None
    data = read_json(path)
    if (set(data) != {"format", "module", "version", "sha256"}
            or not all(isinstance(data[key], str) and data[key] for key in ("module", "version", "sha256"))
            or not re.fullmatch("[0-9a-f]{64}", data["sha256"])):
        raise ValueError(f"invalid {path}. Restore the project's {LOCK}.")
    return data


def write_lock(path: Path, record: dict) -> None:
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        pending = Path(temp.name)
    try:
        pending.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
        pending.replace(path)
    finally:
        pending.unlink(missing_ok=True)


def check(project: Path, sdk: Path, record: dict | None, *, command: str, locked: bool) -> None:
    path = project / LOCK
    expected = read_lock(path)
    actual = record["sha256"] if record else "source checkout (no nativebit-sdk.json)"
    if record is None and (locked or command == "pin"):
        raise ValueError(f"{sdk} is a {actual}. Use a verified extracted SDK ZIP for {LOCK}.")
    if command == "pin" and record is not None:
        if expected != record:
            write_lock(path, record)
        print(f"{path} pinned to {actual}")
    elif expected is None:
        if locked:
            raise ValueError(f"no {LOCK} in {project}. Run check and verify the target before using pin PROJECT.")
        if record and command != "doctor":
            print(f"SDK {actual} unpinned", file=sys.stderr)
    elif expected != record:
        message = (
            f"{path} requires {expected['module']}@{expected['version']} SHA-256 {expected['sha256']}, "
            f"found {actual} at {sdk}. Restore the project's SDK and retry, "
            "or verify the new SDK before running pin PROJECT."
        )
        if locked:
            raise ValueError(message)
        print(f"warning: {message}", file=sys.stderr)
    else:
        print(f"{LOCK} matches SDK {actual}", file=sys.stderr)

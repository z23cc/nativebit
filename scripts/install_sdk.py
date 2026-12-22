#!/usr/bin/env python3
"""Install a NativeBit source SDK ZIP offline into a new directory."""

from __future__ import annotations

import argparse
import hashlib
import io
import tempfile
from pathlib import Path
from zipfile import BadZipFile, ZipFile

from nativebit import inspect_sdk
from package_sdk import verify_archive
from sdk_snapshot import read_lock


def install(archive: Path, destination: Path, *, sha256: str | None, lock: Path | None) -> None:
    if destination.exists() or destination.is_symlink():
        raise ValueError(f"destination already exists: {destination}")
    expected = read_lock(lock) if lock is not None else None
    if lock is not None and expected is None:
        raise ValueError(f"missing lock file: {lock}")

    data = archive.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if sha256 is not None and digest != sha256.lower():
        raise ValueError(f"SDK ZIP SHA-256 mismatch: {archive}")

    with ZipFile(io.BytesIO(data)) as bundle:
        verify_archive(bundle)
        # Stage on the destination filesystem. No incomplete tree is visible at the requested path.
        with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".nativebit-") as tmp:
            staged = Path(tmp) / "sdk"
            bundle.extractall(staged)
            _, record = inspect_sdk(staged)
            if record is None:
                raise ValueError("missing SDK manifest after extraction")
            if expected is not None and record != expected:
                raise ValueError(f"SDK snapshot does not match {lock}")
            staged.rename(destination)

    print(f"Installed {record['module']}@{record['version']} in {destination}")
    print(f"ZIP SHA-256: {digest}")
    print(f"Snapshot SHA-256: {record['sha256']}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="source SDK ZIP")
    parser.add_argument("destination", type=Path, help="new directory under an existing parent")
    parser.add_argument("--sha256", help="expected SHA-256 of the ZIP")
    parser.add_argument("--lock", type=Path, help="require this project's nativebit.lock snapshot")
    args = parser.parse_args()
    try:
        install(args.archive, args.destination, sha256=args.sha256, lock=args.lock)
    except (OSError, ValueError, BadZipFile, RuntimeError) as exc:
        parser.exit(1, f"install-sdk: {exc}\n")


if __name__ == "__main__":
    main()

# Source SDK

[Documentation](README.md) · [Quick start](../README.mbt.md#quick-start) · [Release candidate notes](preview.md) · [Package an app](package-app.md)

Use the candidate kit supplied with your build, or download the **NativeBit-source-sdk** artifact from a [successful check run](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml) for the same commit. Unpack the outer artifact. Keep the SDK ZIP intact alongside `install-sdk.pyz` and `SHA256SUMS`. Use a trusted source for both files. The checksum list detects transfer errors and does not authenticate the publisher.

From that folder, install into a **new** directory with Python 3.9+. The installer needs no network, MoonBit installation or administrator access. It verifies the manifest and files before moving the SDK into place. It leaves your PATH unchanged.

```sh
# macOS and Linux with shasum
shasum -a 256 -c SHA256SUMS
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip NativeBitSDK
cd NativeBitSDK
```

On Windows, compare `Get-FileHash install-sdk.pyz,nativebit-sdk-0.2.0-rc.1.zip` with `SHA256SUMS` in PowerShell, then run the Python command with `python`. Continue with [Quick Start](../README.mbt.md#quick-start). When given a trusted ZIP digest, append `--sha256 HEX` to the install command. To restore a pinned project from the download folder, use a fresh destination and pass the project's lock file.

```sh
python3 -I install-sdk.pyz nativebit-sdk-0.2.0-rc.1.zip RestoredSDK --lock "Counter Example/nativebit.lock"
python3 -B RestoredSDK/scripts/nativebit.py check "Counter Example" --locked
```

**Build from source** · The [packager](../scripts/package_sdk.py) writes the ZIP and installer under `_build/dist/`. Run these commands from a checkout.

```sh
python3 -B scripts/package_sdk.py
python3 -B scripts/package_sdk.py --verify _build/dist/nativebit-sdk-0.2.0-rc.1.zip
python3 -B scripts/test_package_sdk.py -v
python3 -B scripts/test_sdk_cli.py -v
```

**Upgrade from 0.1.0** · Keep a copy of the project, its lock file and its old SDK. In a separate project copy, change the dependency in `moon.mod` to `"z23cc/nativebit@0.2.0-rc.1"`. Leave the application's own version alone. Compare custom platform entries with a fresh project of the same template. Run `doctor`, `check` and the target builds with the new SDK before using `pin`. A snapshot mismatch warning is expected until you pin. If `doctor` lists missing imports such as `z23cc/nativebit/element`, migrate those entries to Signal first. The project lock covers all platform entries, so `pin` checks their direct SDK imports even when you tested only one target. To roll back, restore the old project and SDK together. See the [candidate checklist](preview.md).

**Pin a tested SDK** · From the installed SDK root, run [Quick Start](../README.mbt.md#quick-start) or use an existing format 1 project. `new` verifies the snapshot before copying templates. Test the intended targets before recording the SDK. The example assumes the verified Counter project is a sibling of the SDK.

```sh
python3 -B scripts/nativebit.py pin "../Counter Example"
python3 -B scripts/nativebit.py doctor "../Counter Example" --target web --locked
python3 -B scripts/nativebit.py check "../Counter Example" --locked
python3 -B scripts/nativebit.py package "../Counter Example" --target web --out-dir "../Counter-site" --locked
```

- Commit `nativebit.lock` with the application and retain the matching ZIP and toolchain versions. Only `pin` writes the lock. It records a SHA-256 digest of the canonical manifest. Even documentation changes inside the ZIP can change it.
- `doctor` checks project files, the SDK and tool paths without compiling. Use `doctor PROJECT --sdk DIR --locked` to compare a different extraction without running its scripts. Only `doctor` and `pin` accept `--sdk`.
- `doctor`, `check`, `run`, `probe`, `dev` and `package` accept `--locked`. A missing or mismatched lock stops a strict build before compilation. Ordinary development allows an unpinned project or a different intact snapshot with a warning on mismatch. Restore damaged SDK files from a fresh extraction.
- A checkout without a manifest supports ordinary development. Use a packaged SDK for `pin` and `--locked`. Earlier CLIs ignore the lock file. See [upgrade and recovery](phase7.md#比较旧版与升级).

On macOS with `sandbox-exec`, the read-only SDK rebuild test blocks network access for the consumer commands. The SDK is a local development build. Registry installation and signing remain unverified.

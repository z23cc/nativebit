# Develop NativeBit

[Documentation](README.md) · [Benchmarks and size budgets](benchmarks.md) · [Source SDK](sdk.md) · [Module map](architecture/workspace.md)

## Commands

Use package filters for local tests. Both desktop hosts target `native`, so an unfiltered test run on macOS also tries to link Windows SDK libraries.

### Pre-Merge Check

Before merging, run `scripts/pre_merge_check.sh`. It runs `moon fmt` on the selected packages (`--pkg <dir>`, default: the portable packages) and fails if any file under them changed, `.mbt` or `moon.pkg`, or if a formatter input differs from the git index (stage the formatted files). It prints any `moon info` change, compiles with `moon check --deny-warn` for `--target` (default `all`), and runs each `--test` command with `bash -eo pipefail -c`. Sibling checkouts named in `moon.work` are compared before and after, so the check fails rather than writing them. It runs under `/bin/bash` 3.2:

```sh
bash scripts/pre_merge_check.sh --test "python3 -B scripts/test_dev_nativebit.py -v"
```

### Pure MoonBit Packages

[GitHub Actions](https://github.com/z23cc/nativebit/actions/workflows/stable_check.yml) runs the portable suite on Linux, macOS and Windows, plus desktop host and Web checks. The optional Woodpecker configuration in `.woodpecker.yaml` covers Linux, the wire ABI and Web preview budgets on other branches, not on `main`. On Linux, build release binaries with clang or gcc 13 or 14: gcc 15.1 to 16.2 miscompile them at `-O2` ([PR 128092](https://gcc.gnu.org/bugzilla/show_bug.cgi?id=128092), fixed in gcc 17).

```sh
packages=$(mktemp)
python3 -B scripts/check_core_semantic_purity.py --github-output "$packages"
moon check --deny-warn --target all $(sed -n 's/^paths=//p' "$packages")
moon test --target all --deny-warn $(sed -n 's/^tests=//p' "$packages")
moon test --target all --release --deny-warn $(sed -n 's/^tests=//p' "$packages")
rm "$packages"
python3 scripts/check_wire_abi_parity.py
python3 scripts/test_nativebit.py -v
python3 scripts/test_explorer.py -v
python3 -B scripts/test_dev_nativebit.py -v
python3 -B scripts/test_package_app.py -v
```

### CI Jobs on a Mac

`scripts/local_ci.py` runs the macOS jobs of the workflow on your Mac: the portable packages in debug and release, the SDK and packaging tools, and the WebKit checks. It reads the steps from the workflow file and opens no window. `--report` records each passed job as a commit status, and `main` leaves out what passed there or on a candidate branch. Push the commit to any branch before you report.

```sh
python3 -B scripts/local_ci.py macos-tools macos-webkit
python3 -B scripts/local_ci.py --report
```

### Browser Preview

From the source checkout, run the same [Web preview checks](../scripts/check_web_preview.py) as Ubuntu CI. This builds a stripped Wasm-GC module, enforces the [size and import limits](benchmarks.md#web-size-budgets) and exercises interactions in Node.js. The full [Web workbench](#web-workbench) has separate browser tests.

```sh
python3 -B scripts/nativebit.py release-check
```

### macOS

```sh
./scripts/build_macos_host.sh --run-tests
moon test --target native --deny-warn packages/nativebit/platform/macos
moon test --target native --deny-warn packages/nativebit/platform/macos/files packages/nativebit/widgets apps/studio
python3 -B scripts/test_studio.py -v
python3 scripts/check_apple_shared_purity.py --build-iossim
python3 -m unittest -v bench.test_mac_logviewer bench.test_run_bench
MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/platform/macos/metal_tests -p z23cc/nativebit_apps/peers -p z23cc/nativebit_apps/workbench
moon build --target native --release --strip apps/workbench apps/workbench_gates
python3 bench/run_bench.py --mode ci --skip-wasm
./scripts/package_macos_app.sh --verify-reproducible
```

### Windows x64

Run in the developer shell. The package step tests the host, builds the ZIP under `_build/dist/` and runs a smoke test after extraction. Follow the [desktop acceptance guide](windows-acceptance.md) for interactive checks.

```powershell
python scripts/build_win_warp_probe.py --compiler cl
python scripts/test_windows_acceptance.py
python -B scripts/test_windows_templates_unit.py -v
python -B scripts/test_windows_templates.py
python scripts/build_windows_host.py --package
```

### Web Workbench

Put the MoonBit toolchain (including `moon-wasm-opt`) and Node.js 24 on PATH. The build optimizes a copy of the linked Wasm and bundles the JavaScript before measuring and serving them. Put Chrome or Chromium on PATH or set `CHROME_PATH`. The Playwright browsers are only needed for the cross-browser tests. Those run in both browsers, or in the one that `NATIVEBIT_BROWSER` names.

```sh
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
python3 scripts/build_web_workbench.py
PLAYWRIGHT_SKIP_BROWSER_GC=1 bench/web/node_modules/.bin/playwright install chromium webkit
python3 scripts/build_web_workbench.py --cross-browser
NATIVEBIT_TEST_WEB=1 python3 scripts/test_nativebit.py NativeBitTests.test_web_counter NativeBitTests.test_web_gallery NativeBitTests.test_web_logviewer -v
node platform/web/js/test_explorer_files.mjs
node scripts/test_web_line_breaks.mjs "$CHROME_PATH"
NATIVEBIT_TEST_WEB=1 python3 -B scripts/test_explorer.py -v
```

Run `python3 -B scripts/build_web_workbench.py --package` to test both engines and save the tested site to `_build/dist/NativeBit-web-acceptance.zip`. The [Safari checklist](web-acceptance.md) covers the system IME and VoiceOver on Mac and mobile devices.

For the [fixed scroll benchmark](phase4-spec.md#canvas2d-固定滚动基准), run `python3 scripts/build_web_workbench.py --bench` with hardware-accelerated Chromium in the foreground. For the separate [batch and font probe](probes/p40c-web-probe-report.md), run `python3 scripts/run_web_probe.py`.

### iOS and Android Probes

On macOS with Xcode and an iOS Simulator runtime, run the [UIKit probe](probes/p40c-ios-probe-report.md). The command fails if Simulator is unavailable. For a build-only check, replace both flags with `--build-only`.

```sh
python3 scripts/test_check_ios_admission.py
python3 scripts/test_device_evidence.py
python3 scripts/build_ios_probe.py --run-sim --require-sim
```

For Android on macOS or Linux, set `JAVA_HOME` to JDK 21 and `ANDROID_HOME` to the SDK. Match MoonBit and the Android packages to the [Android 16 lock](../platform/android_spike/android36.json). Both debug APKs use API 36 for minimum, target, compile and native linking. The earlier [runtime lock](../platform/android_spike/runtime_patch.json) documents the historical Phase 4 baseline.

```sh
sdkmanager 'platforms;android-36' 'build-tools;36.0.0' 'ndk;30.0.16248370'
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/30.0.16248370"
python3 scripts/build_android_spike.py --build-only
python3 scripts/build_android_text_spike.py --build-only
python3 scripts/test_android_lifecycle.py
python3 scripts/test_build_android_text_spike.py
python3 scripts/test_android_admission.py
python3 scripts/build_android_host.py
```

On a dedicated, unlocked emulator or test device without the debug probes installed, run the two APKs separately. Add `--serial` with the adb serial if multiple devices are connected.

```sh
python3 scripts/build_android_spike.py --run-emu --lifecycle 100
python3 scripts/build_android_text_spike.py --run-emu
```

For the separate Activity and Surface lifecycle harness, see [Android window ownership](android-lifecycle.md). For hardware validation, follow the [Android 16 two-device procedure](device-evidence.md#android-16) and the [signed iOS device procedure](probes/p40c-ios-probe-report.md#74-真机复测入口) on a 120 Hz device. The Android verdict is independent of iOS.

## Package Layout

The [MoonBit workspace](../moon.work) has seven modules. The root [moon.mod](../moon.mod) points to [packages/nativebit](../packages/nativebit/), so existing SDK imports such as `z23cc/nativebit/signal` stay the same. Run the commands above from the checkout root.

[Apps](../apps/) contains the workbench and Studio. [Examples](../examples/) contains small programs. [Benchmarks](../bench/), [experiments](../experiments/) and [cross-package tests](../tests/) have their own manifests. Native QuickJS users add [packages/runtime](../packages/runtime/) to their workspace and import `z23cc/nativebit_runtime/quickjs`. See the [module map and migration guide](architecture/workspace.md).

[The shared package list](../scripts/check_core_semantic_purity.py) drives checks for `wasm`, `wasm-gc`, `js` and `native`. Each platform host has its own build and test commands.

| Directory | Responsibility |
|---|---|
| [Root](../packages/nativebit/nativebit.mbt) | Color, rectangles and math primitives |
| [engine](../packages/nativebit/engine/) | Retained scene, layout, virtual lists, text editing, focus, animation, NBFP drawing packets and NBEX extensions |
| [signal_host](../packages/nativebit/signal_host/) and [runtime_abi](../packages/nativebit/runtime_abi/) | Mounting, frame scheduling, input and host callbacks |
| [tools/nb-tsx](../tools/nb-tsx/) and [packages/runtime/quickjs](../packages/runtime/quickjs/) | Optional TSX compiler and native JavaScript runtime |
| [signal_work](../packages/nativebit/signal_work/), [signal_inspector](../packages/nativebit/signal_inspector/) and [signal_replay](../packages/nativebit/signal_replay/) | Tasks, accepted frame history, input tracing and script replay |
| [signal](../packages/nativebit/signal/) | Fine-grained signals, memos, scopes, order-preserving control flow, virtual list binding and the frame driver that writes straight into the retained scene |
| [widgets](../packages/nativebit/widgets/) | Scoped themes, responsive layouts, transitions, text inputs, virtual trees, grids and command palettes |
| [extensions](../packages/nativebit/extensions/) | Window-scoped registration and removal of commands, shortcuts and dock panels |
| [http](../packages/nativebit/http/) | Portable request validation, JSON diagnostics, formatting and response types |
| [dock/layout](../packages/nativebit/dock/layout/), [dock/signal](../packages/nativebit/dock/signal/) and [workspace](../packages/nativebit/workspace/) | Split panes, tab groups, layout validation and workspace snapshots |
| [filetree](../packages/nativebit/filetree/) | Directory expansion, selection and visible rows |
| [CodeEditor](../packages/nativebit/widgets/editor_model.mbt) | Source editing, syntax colors, literal search and match selection |
| [streams](../packages/nativebit/streams/) | Ordered delivery, cancellation, backpressure and incremental UTF-8 decoding |
| [terminal](../packages/nativebit/terminal/) | Terminal screen, scrollback, escape sequences and key encoding |
| [macOS files](../packages/nativebit/platform/macos/files/), [workspace store](../packages/nativebit/platform/macos/workspace_store/) and [PTY](../packages/nativebit/platform/macos/pty/) | Directory watches, project scans, file saves, recovery, layout persistence and local shell sessions |
| [apps/studio](../apps/studio/) | macOS integration of project search, open buffers, close confirmation and recovery |
| [Desktop HTTP](../packages/nativebit/platform/desktop_http/) and [Web HTTP](../platform/web/http_client.mjs) | Per-port NSURLSession or WinHTTP and opt-in Fetch. After building the host, run `python -B scripts/test_http_desktop.py` on macOS or in the x64 MSVC shell with `MOON_CC=cl` |
| [apps/catalog](../apps/catalog/) | Every widget on one page per group, used to look at them in each host. The [parity table](parity.md) lists what is still missing |
| [apps/gallery_app](../apps/gallery_app/) | Editable gallery application shared by the desktop and Web templates |
| [apps/logviewer_app](../apps/logviewer_app/) | Virtual log list with search, batch append and acknowledged copy commands |
| [apps/explorer_app](../apps/explorer_app/) | Local file navigation, virtualized rows, cross-file search, sorting and settings |
| [apps/workbench_app](../apps/workbench_app/) | Signal scene, commands and shared application state |
| [apps/workbench_gates](../apps/workbench_gates/) | Runs the workbench's deterministic scripts, `--script <name>`. They stay out of the workbench executable |
| [templates](../templates/) | Shared macOS, Windows and Web entry templates with application-specific overrides |
| [platform/common](../platform/common/) | Wire format and shared host ABI headers |
| [platform/apple/native](../platform/apple/native/) | Shared Metal renderer, CoreText, glyph atlases and GPU submission control |
| [platform/macos](../packages/nativebit/platform/macos/), [platform/windows/signal](../packages/nativebit/platform/windows/signal/) | Desktop windows, input, text, graphics and accessibility |
| [platform/web_core](../packages/nativebit/platform/web_core/), [platform/web_signal](../packages/nativebit/platform/web_signal/) and [platform/web/js](../platform/web/js/) | Shared browser ports, Signal entry point and JavaScript host for [NBAX v7](../platform/web/WEB_ABI.md) |
| [scripts](../scripts/) | Project CLI, SDK verification, build and acceptance tools |
| [bench](../bench/) | Deterministic CI checks, hardware comparisons and browser tests |

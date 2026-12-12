# NativeBit (`z23cc/nativebit`)

High-performance, lightweight self-drawn native UI framework for MoonBit — built as a single-process, low-overhead alternative to Electron.

NativeBit keeps its layout engine, retained scene graph, input/IME state machine, accessibility tree, UI primitives, and shared workbench logic in **pure MoonBit** across four targets (`wasm`, `wasm-gc`, `js`, `native`). The workbench runs on macOS (AppKit/Metal/CoreText), Windows x64 (Win32/D3D11/DirectWrite/TSF/UIA), and Chromium (Wasm-GC/Canvas2D). The Windows and Chromium hosts have passed CI. The WebKit and Chromium input fallback tests passed on macOS CI. Physical Windows hardware, Safari, and screen readers still need verification. iOS and Android have verified probes.

## Benchmark Highlights (NativeBit vs Electron 35.0.0)

Measured side-by-side on fixed hardware (`Apple M5 Max`, `128 GiB`, `macOS 27.0.1`, `AC Power`, `MTL_DEBUG_LAYER=0`) using identical whole-process-tree `proc_pid_rusage` accounting (`ProcessTreeTracker`):

| Metric / Workload | NativeBit (single process) | Electron 35.0.0 / Chromium 134 (multi-process) | Comparison |
|---|---|---|---|
| **Binary / Runtime Footprint** | **`2.66 MiB`** (macOS `workbench.exe`, zero external runtime) | **`243.59 MiB`** (`Electron.app`) | **`91.4×` smaller** |
| **W0 · Cold Startup (`N=10`)** | **`228.7 ms`** p50 (10/10 hardware `presentedTime > 0`) | **`396.7 ms`** p50 (double-`rAF` first paint) | **`1.73×` faster** (`-168 ms`) |
| **W1 · 10s Real-Window Idle** | **`0.0606%` CPU** (`0` ticks / `0` submits), `1` proc, `RSS 110.6 MiB` (`phys 358.0 MiB`*) | **`5.1501%` CPU**, `5` procs, `RSS 450.5 MiB` (`phys 480.4 MiB`) | **`85×` lower idle CPU**, `4.07×` lower RSS |
| **W2 · 100k List Scroll (240f)** | CPU `p95 = 2.67 ms`, GPU `p95 = 0.94 ms`, total CPU **`688 ms`**, `RSS 52.9 MiB` | `rAF p95 = 9.20 ms`, total CPU **`1,170 ms`**, `5` procs, `RSS 494.2 MiB` | **`41.2%` less CPU**, `9.35×` lower RSS |
| **W3 · Stream Flood + Typing (120f)** | `p95 = 2.96 ms`, GPU `p95 = 0.80 ms`, total CPU **`353 ms`**, `RSS 53.1 MiB` | `rAF p95 = 8.90 ms`, total CPU **`916 ms`**, `5` procs, `RSS 478.2 MiB` | **`2.59×` less CPU**, `9.01×` lower RSS |
| **W5 · 5K Single-Field Typing (60f)** | GPU `p95 = 1.77 ms`, shaping **`3.98%`**, total CPU **`213 ms`**, `phys 418.1 MiB` | `rAF p95 = 8.80 ms`, total CPU **`717 ms`**, `5` procs, `phys 738.6 MiB` | **`3.36×` less CPU**, **`-320.5 MiB` footprint** |
| **W7 · 3-Window Concurrency** | **`1` proc**, `discard_ime = 0`, `RSS 117.4 MiB`, **`phys 382.7 MiB`** | **`7` procs**, `RSS 751.2 MiB`, **`phys 764.0 MiB`** | **`1` vs `7` procs**, **`-49.9%` footprint** |

*\*`W1` samples after a 1s settle while macOS Metal still holds its `~312 MiB` purgeable shader-compiler graphics pool; full methodology, display-rate disclosure (`60Hz` vs `120Hz`), and `W0`–`W7` raw tables are in [docs/phase3-benchmark-report.md](docs/phase3-benchmark-report.md). CI limits `web_preview.wasm` to `98,200 B` uncompressed, `484` defined functions and `0` imports.*

For isolated MoonBit CPU timings, run `moon bench --target native --release engine/frame_bench_test.mbt`. The [128-row benchmarks](engine/frame_bench_test.mbt) measure reconciliation with stable and shifting keys, then packet encoding separately. They exclude layout, host submission and GPU work.

## Documentation

- Architecture & roadmap: [docs/architecture.md](docs/architecture.md)
- Phase 1 interface & NBFP v1 binary protocol: [docs/phase1-spec.md](docs/phase1-spec.md)
- Phase 2 Batch 1 spec (IME, `TextInput`, 100k `VirtualList`, `StreamGate`, `--script`, workbench): [docs/phase2-spec.md](docs/phase2-spec.md)
- Phase 2 Batch 2 overview spec (Verification pyramid, `<100KB wasm-gc`, Focus/Keymap, Overlays, `base/`, Springs, `submit_ext`): [docs/phase2-batch2-spec.md](docs/phase2-batch2-spec.md)
- Phase 2 · P2.10 spec (Closed-form analytic springs & `Affine2D` presentation transforms): [docs/phase2-p210-spring-spec.md](docs/phase2-p210-spring-spec.md)
- Phase 2 · P2.11 spec (`submit_ext` / `NBEX` v1, rounded SDF clip, R8 icon atlas, & read-only Inspector): [docs/phase2-p211-inspector-spec.md](docs/phase2-p211-inspector-spec.md)
- Phase 3 spec (Multi-window shell, `NSMenu`/Dialogs/`.app`, multiline editor & variable-height `VirtualList`, `SurfaceQuad`, `NSAccessibility`/`NBAX` v1, benchmarks): [docs/phase3-spec.md](docs/phase3-spec.md)
- Phase 3 Hardware Benchmark Report (`W0`–`W7` NativeBit vs Electron 35 & CI gates): [docs/phase3-benchmark-report.md](docs/phase3-benchmark-report.md)
- Phase 3 Gate-Driven Optimization Decisions (Opt-1..4 telemetry & NO-GO verdicts): [docs/phase3-gate-decisions.md](docs/phase3-gate-decisions.md)
- Phase 4 spec (W0 de-macOS-ification & probes, Windows D3D11/DirectWrite/TSF/UIA, Apple shared layer, gated Web/iOS, Android Spike): [docs/phase4-spec.md](docs/phase4-spec.md)
- Wasm-GC ↔ JS bulk packet contract for the Web workbench ([WEB_ABI.md](platform/web/WEB_ABI.md))
- Phase 4 Probe & Spike Reports:
  - Web batch bridge & font-epoch probe (W-P2): [docs/probes/p40c-web-probe-report.md](docs/probes/p40c-web-probe-report.md)
  - iOS MoonBit dual-slice & Simulator probe (I-P1): [docs/probes/p40c-ios-probe-report.md](docs/probes/p40c-ios-probe-report.md)
  - Android NDK dual-ABI + thin Vulkan 1.1 Spike (P4.5A): [docs/probes/p45-android-vulkan-spike-report.md](docs/probes/p45-android-vulkan-spike-report.md)
  - Android text route Spike (`StaticLayout` vs HarfBuzz/FreeType, P4.5B): [docs/probes/p45-android-text-route-report.md](docs/probes/p45-android-text-route-report.md)

## Package Layout

| Package / Directory | Targets | Responsibility |
|---|---|---|
| `z23cc/nativebit` (root) | `wasm`, `wasm-gc`, `js`, `native` | Pure `Color`, `Rect`, and math primitives |
| `engine` | `wasm`, `wasm-gc`, `js`, `native` | Zero-`Msg` retained `Scene`, Flex/Box layout, `Double`-precision fixed & variable-height virtualized scrolling (dual Fenwick index + `VarListEditLog`), NBFP v1 + `NBEX` v1 sidecar encoder/strict validator (rounded SDF clip, `IconPort`, `SurfacePort` / `SurfaceQuad`), closed-form analytic springs & `Affine2D` transforms, deterministic SVG export (`nbfp_to_svg` / `nbfp_to_svg_ext`), 6-invariant `audit_scene` / `audit_scene_ext`, pure-value `InspectorSnapshot`, NB Virtual Key Table v1 (`vk_*`), event ring codec, multiline `TextEditState` (`Undo`/`Redo`, IME/grapheme), focus scopes & keymap tables, overlay placement, `StreamGate`, and `--script` parser |
| `element` | `wasm`, `wasm-gc`, `js`, `native` | Declarative `Element[Msg]` DSL (`.spring`, `.clip_rounded`, `icon`, `surface_quad`, `.ax_*`), Elm-style `Runtime[State, Msg]` (`frame_with_host`, `frame_with_host_ext`, non-blocking `step_window`, `poll_surfaces`, `dispose`), `primary_mod` & Group-2 shell-cap arbitration, mobile/Web `HostCommand` extensions (`metrics_gen`), fixed & variable-height `virtual_list`, ordered `layer_stack` overlays, `PersistSlice`, on-demand `NBAX` v1 accessibility snapshots & action dispatch, frozen `InspectorSnapshot` capture, headless `--script` replay, and `AgentCursor` line protocol |
| `base` | `wasm`, `wasm-gc`, `js`, `native` | Pure controlled primitives (`Focus`, `Keymap`, `TextInput`, `EditField`, `UndoableEditField`, `VirtualList`, `Menu / Popover`, `Command Palette`, `InspectorPanel`) plus `Theme` (`#derive(Eq, Debug, ToJson, FromJson)`, zero closures in models, zero `Runtime`/`request_scroll`) |
| `examples/workbench_app` | `wasm`, `wasm-gc`, `js`, `native` | Shared workbench state, view, and update logic for macOS, Windows, Web, and platform probes |
| `platform/common/` | C99 / C++17 headers | Cross-platform 3-tier C ABI headers: pure wire protocol (`nb_wire.h`) and minimal shared host contract (`nb_host_core.h`), guarded across 3 OSes by `scripts/check_wire_abi_parity.py` |
| `platform/apple/native/` | macOS + iOS (`-fobjc-arc`) | Zero-AppKit Apple shared native layer: Metal NBFP v1/`NBEX` v1 renderer, CoreText dual-atlas (`R8` + `BGRA8`), `ImageIO` PNG encoder, lock-free `NbGpuSubmitGate` background GPU submission barrier, and resource domains; CI-locked by zero-AppKit scan + `iphonesimulator -Werror` |
| `platform/macos` | `native` (macOS) | Thin `-fobjc-arc` macOS shell layered over `platform/apple/native/`: multi-window `AppKit` shell (`Peer` & non-activating `NSPanel`, fused titlebar, 64-bit sequenced dispatch ledger + `ack_barrier`, per-screen `CADisplayLink`), native `NSMenu` (`NBMN` v1) + context menus + async `NSOpenPanel`/`NSSavePanel`, `NSTextInputClient` IME, on-demand `NSAccessibility` (`NBAX` v1), and macOS SF Symbol hooks |
| `platform/windows` | `native` (Windows x64) | Single-window Win32 host with Per-Monitor V2 DPI, D3D11 and WARP rendering, DirectWrite dual atlases, TSF IME, and UI Automation |
| `platform/web` | `wasm-gc` (Chromium verified) | UTF-16 bulk bridge to a dependency-free ES module host with Canvas2D dual atlases, `EditContext` and `textarea` IME paths, and an ARIA mirror |

### Examples, Probes & Benchmarks

- `examples/demo` — macOS Metal/CoreText interactive demo with IME text input, live resize, and Metal/SF Symbol/NSPanel validation tests.
- `examples/workbench` — Thin macOS executable shell hosting `examples/workbench_app` with a second live `Peer` window (variable-height stream + shared Metal `SurfaceQuad`), native `NSMenu` + context menus + async Open/Save panels, `Cmd+Option+I` non-activating read-only UI Inspector, on-demand `NSAccessibility` (`NBAX` v1), 13 deterministic `--script` replay gates, `--bench-live W0..W7`, and reproducible `NativeBit.app` packaging.
- `examples/workbench_win` — Windows x64 single-window workbench with `Ctrl+K`, WARP smoke tests, 14 deterministic `--script` replays and a [Windows acceptance kit](docs/windows-acceptance.md) for W0, W2 and W5.
- `examples/web_workbench` — Canvas2D workbench with 100k-row scrolling, browser IME, ARIA, and external Canvas `SurfaceQuad` composition.
- `examples/web_preview` — Zero-import `<100KB` `wasm-gc` browser previewer & DCE watchdog (`96,602` bytes uncompressed, `484` defined functions, `0` imports; Canvas 2D NBFP v1 consumer).
- `examples/win_warp_probe` + `platform/windows/native/` — Phase 4 W-P1 Windows x64 MSVC + headless D3D11 WARP NBFP v1 offscreen probe (`scripts/build_win_warp_probe.py`, enforced on `windows-latest` CI).
- `examples/web_probe` — Phase 4 W-P2 Web batch packet bridge benchmark (`wasm-gc` UTF-16 vs linear `wasm` vs scalar) and headless Chrome `font_epoch`/`EditContext`/`textarea` fixture (`scripts/run_web_probe.py`).
- `examples/ios_probe` + `platform/ios_probe/` — Phase 4 I-P1 dual-slice (`IOS` + `IOSSIMULATOR`) MoonBit runtime + `platform/apple/native/` UIKit `.app` & `.xcframework` probe (`scripts/build_ios_probe.py`).
- `examples/android_spike` + `platform/android_spike/` + `platform/android_text_spike/` — Phase 4 P4.5 Android NDK dual-ABI (`arm64-v8a` + `x86_64`) thin Vulkan 1.1 APK & `StaticLayout` vs `ASystemFontIterator`/HarfBuzz text route benchmark (`scripts/build_android_spike.py`, `scripts/build_android_text_spike.py`).
- `bench/` — Deterministic PR CI gate + live hardware `W0`–`W7` process-tree runner (`bench/run_bench.py`, `bench/test_run_bench.py`) and peer Electron 35 baseline app (`bench/electron-baseline/`).

## Implementation Status

- **Phase 1 (M1.1–M1.6)** — Done: NBFP v1 binary protocol, Flex/Box layout, Metal renderer, CoreText glyph atlas, AppKit window/event ring.
- **Phase 2 Batch 1 (P2.1–P2.4)** — Done: macOS IME/clipboard/fused-titlebar host, `TextEditState` & `TextInput`, 100k-row `Double`-precision `VirtualList` + `StreamGate` + `--script` DSL, `examples/workbench`.
- **Phase 2 Batch 2 (P2.5–P2.11)** — Done:
  - **P2.5** — Done: NBFP v1 round-trip decoder, 6-invariant `audit_scene`, deterministic physical-pixel SVG export, `AgentCursor` (`eval_agent_line`).
  - **P2.6** — Done: `<100KB wasm-gc` `examples/web_preview` (`0` wasm imports, locked at `97,412 B` / `484` defined functions) and CI package boundary guardrails.
  - **P2.7** — Done: Focus scopes/roving groups, unified L0–L4 keymap arbitration, macOS F3 key normalization & CI test (`test_f3_key_norm.m`).
  - **P2.8** — Done: Ordered `layer_stack` overlays (`modal`, `topmost`, `Exiting`, `OutsideClick`, cascading `AnchorLost`), zero-layout `Theme` hot-swap, `PersistSlice` row-anchor persistence.
  - **P2.9 (P2.9a + P2.9b)** — Done: Pure MoonBit `base/` controlled primitives + 4-target CI guardrails + `examples/workbench` integration (`Cmd+K` Command Palette with continuous Chinese IME filtering, nested menus, `Theme` hot-swap, `PersistSlice`, and 4 `--script` gates).
  - **P2.10** (`41d83a2`) — Done: Closed-form analytic springs (exact underdamped/critical/overdamped `Double` solver, C¹ velocity-preserving retargeting, `Affine2D` presentation transforms, dual-ε `pending_terminal_accept`, exiting overlay `on_exit_done`, and `--script spring-motion`).
  - **P2.11** (`d198b23`) — Done: Capability-negotiated `submit_ext` (`NBEX` v1 sidecar + bijective C/MoonBit strict validator), 4-way single-source opt-in rounded SDF clip, R8 icon atlas & SF Symbols (`NbResourceDomain` isolation + atomic `(icon_id, epoch)` lifecycle), non-activating `NSPanel` read-only UI Inspector (`base/inspector_panel.mbt`, `Cmd+Option+I`, `--script inspector-ext`), and CI wasm function-count lock (`<= 484`).
- **Phase 3 (P3.1–P3.6)** — Done (see [docs/phase3-spec.md](docs/phase3-spec.md), [docs/phase3-benchmark-report.md](docs/phase3-benchmark-report.md), [docs/phase3-gate-decisions.md](docs/phase3-gate-decisions.md)):
  - **P3.1** (`ef3443b`) — Done: Multi-window shell (`NativeWindow::open`, Peer & AuxiliaryNonactivating roles, shared/isolated resource domains), 64-bit sequenced dispatch ledger + `ack_barrier`, non-modal quit handshake, `Runtime::dispose`, and per-screen ProMotion `CADisplayLink` pacing.
  - **P3.2** (`10676ab`) — Done: Native `NSMenu` bar (`NBMN` v1, IME-safe `performKeyEquivalent:`, H2 `Cmd+M` ownership) + context menus with capture cancellation, non-blocking `NSOpenPanel`/`NSSavePanel` + `DeterministicDialogPort`, and byte-reproducible `scripts/package_macos_app.sh` (`strip -S`, `codesign --verify --strict`, `vtool` minos 14.0, system-only `otool -L`).
  - **P3.3 (P3.3a `59f8769` + P3.3b `f3c7e5d` / `3e7c09d`)** — Done: Multiline editor (`EditOp`/`EditHistory`/`UndoableEditField`, `ClickTracker` double/triple-click, `Tab`/`Shift+Tab`, `PageUp`/`PageDown`, `Ctrl+Tab` focus escape) and variable-height `VirtualList` (dual Fenwick adaptive index, `VarListEditLog`, 0 px prepend anchor stability, `encode/decode_vl_anchor_var`).
  - **P3.4** (`935ac49` / `2a604a6`) — Done: Static-generic `SurfacePort` + `MockSurfacePort`, `NBEX` kind-3 `SurfaceQuad` + `surfacePSO` + strong-lease Metal 3-slot texture ring + per-consumer `Runtime::poll_surfaces` dirtying + interactive workbench demo.
  - **P3.5** (`1696478`) — Done: Pure `element/` on-demand `NSAccessibility` (`NBAX` v1 72B wire codec, immutable host value store, chunked external staging, monotonic 30-bit revisions, 30s inactivity hysteresis, zero-reentrancy ledger actions with frozen accepted bindings + live inherited `.ax_hidden()` revalidation, 4-backend `ax-tree`, and `test_ax_bridge.m` 13/13; 0 B wasm delta).
  - **P3.6** (`4c19927`) — Done: Second live `Peer` workbench window (variable-height stream + shared Metal `SurfaceQuad`), Opt-2 (`CLOCK_THREAD_CPUTIME_ID` + wall `nb_host_domain_shape_stats`) & Opt-3 (`nb_host_domain_gpu_stats` / `OffscreenTarget::wait_timing` / `MTLDrawable.presentedTime > 0` ring) telemetry, all 13 deterministic `--script` gates, `--bench-live W0..W7` + `bench/run_bench.py` (`ProcessTreeTracker`) + `bench/test_run_bench.py` + `bench/electron-baseline/`, fixed-hardware NativeBit vs Electron 35.0.0 benchmark report, and Opt-1..4 NO-GO decision record (`web_preview.wasm` locked at `97,412 B` / `484` funcs / `0` imports).
- **Phase 4 (In Progress — spec & verified evidence in [docs/phase4-spec.md](docs/phase4-spec.md))**:
  - **Wave 0 · P4.0a + P4.0b** (`842f469`) — Done: De-macOS-ified pure packages (NB Virtual Key Table v1 `vk_*`, host-declared `primary_mod` & Group-2 shell caps, `0 B` mobile/Web `HostCommand` extensions with `metrics_gen`, non-blocking `step_window`, 4-target `examples/workbench_app`), 3-tier C headers (`nb_wire.h` / `nb_host_core.h` / `nb_host_macos.h`) + protocol version handshake, `core-semantic-purity` and 3-OS `wire-abi-parity` (incl. Windows MSVC `cl.exe`).
  - **Wave 0 · P4.0c Parallel Probes** — Done (all 3 lanes verified in real CI / hardware):
    - **Windows MSVC + D3D11 WARP (`W-P1`, `526a1a5` / `4945867`)** — Done: GitHub `windows-latest` (`MSVC 14.52.37025`, `SDK 10.0.26100.0`) builds & links `nb_warp_probe.lib` with MoonBit native COFF, renders `160×120` NBFP v1 via headless D3D11 WARP (`9/9` reference pixels at 0 LSB error, byte-identical double run `fnv1a64=5d0653d7dec553f4`).
    - **Web Batch Bridge & Font-Epoch (`W-P2`, `c96d39e` / `801c14d`)** — The Chromium probe selected the Wasm-GC UTF-16 bulk bridge after a 1,000-frame, 100k-row `VirtualList` benchmark. The Wasm-GC probe was `160.7 KB` gzip versus `243.7 KB` for linear Wasm. Packet retrieval took one crossing per frame, with p95 of `16.7 µs` on M5 Max and `44.95 µs` on `ubuntu-latest`. The font-epoch fixture passed both IME paths with `discard_ime = 0`.
    - **iOS Dual-Slice & Simulator (`I-P1`, `04f2cf8` / `9f23a64` / `801c14d`)** — Done (admission gates 1 & 2 verified; signed physical device pending for P4.4): real `workbench_app` + `platform/apple/native/` packaged into `IOS` (`890 KB` stripped) & `IOSSIMULATOR` (`881 KB` stripped) UIKit `.app` & `.xcframework` (`11/11` objects tagged, `0 MACOS`, `0 AppKit`, SHA-256-locked isolated `env.c` patch); verified on GitHub `macos-latest` (`iPhone 17 Pro / iOS 26.5`, `MTLCreateSystemDefaultDevice()` = `Apple_iOS_simulator_GPU`, 2 `Accepted` frames + 8s UIKit launch).
  - **Wave 1 · P4.1 Windows x64** (`85270f6`) — Merged and CI verified. MSVC built the host, both C++ suites passed, and `workbench_win` passed two-frame WARP smoke and 14 replay scripts. The optional `--focus-probe` opens a separate native edit window for mixed-DPI and Microsoft Pinyin checks. Run `--present-probe` separately on a single display to record DXGI counters. The new `--package` option bundles the test tools and an alternating Electron 35 runner. Its Windows build still needs verification. Physical dual-monitor testing, Narrator, DXGI presentation, and a same-machine Electron comparison are pending. [Windows CI (6/6 jobs)](https://github.com/z23cc/nativebit/actions/runs/48846489660)
  - **Wave 1 · P4.2 Apple Zero-AppKit Shared Layer** (`6160492` / `219202e` / `4945867`) — Done: Extracted `platform/apple/native/` with `ImageIO` PNG encoding, lock-free `NbGpuSubmitGate`, `scripts/build_macos_host.sh`, and CI `apple-shared-purity` (`0 AppKit` + `iphonesimulator -Werror`).
  - **P4.3 Web workbench** — Chrome covers `EditContext` and the accessibility tree. [WebKit and Chromium CI](https://github.com/z23cc/nativebit/actions/runs/48951411567/job/150559295395) passed at `d166935`. Coverage includes desktop `textarea` fallback, touch scrolling and viewport rotation during simulated composition, named textboxes, and Canvas2D pixels at DPR 1 and 2. Below 640 pt the workbench puts the editor above the list. The release assets total **528,944 B raw / 188,264 B gzip** against **600,000 B / 225,000 B** limits. The preview measures **96,602 B / 484 functions / 0 imports**. [Foreground scroll measurements](docs/phase4-spec.md#canvas2d-固定滚动基准) support keeping Canvas2D. Safari, live CJK input, and screen reader checks remain open. [Initial integration CI at `c5ec2fd`](https://github.com/z23cc/nativebit/actions/runs/48855816068)
  - **P4.4 iOS/iPadOS** — The probe now renders directly to Metal drawables. Device and Simulator builds passed, and Mac Catalyst accepted both direct submissions. [UIKit Simulator CI](https://github.com/z23cc/nativebit/actions/runs/48951411555/job/150559295223) also passed direct submissions at `d166935`. The `IME / Hz` screen uses a visible UIKit editor. It measures marked text and display-link intervals during scrolling. Signed-device testing is still required before starting the custom input host.
  - **P4.5 Android Bounded Spike** (`b334ec3` / `06926dc` / `840ea71`) — Done (Android 14 `arm64-v8a` emulator verified; physical Adreno/Mali GPU & IME/TalkBack deferred to Phase 5): API 28 zero-patch MoonBit NDK `27.2` dual-ABI build (16 KB page-aligned, `893 KB` dual-ABI / `~445 KB` single-ABI Debug APK), thin Vulkan 1.1 + `glslc` SPIR-V (`9/9` reference pixels at 0 LSB error), `Activity`/`SurfaceView`/`Choreographer`/`InputConnection`, and Route A (`StaticLayout` + `DirectByteBuffer` + `AndroidBitmap_lockPixels`: 0 ART GCs across 1,200 live edits, p95 `< 0.66 ms`, 356/356 exact caret hits) selected over Route B (Android 14 main `NotoColorEmoji.ttf` is COLRv1; NDK `ASystemFontIterator` requires API 29+).
  - **Android window probe for Phase 5** — [Android 14 and 16 emulators](docs/probes/p45-android-vulkan-spike-report.md#8-phase-5-准入验证) each passed 10 rotation and background recovery cycles. The 901,485 B debug APK presents two workbench frames per window size and checks the surface via PixelCopy. The probe draws quads and clips only. Text rendering, physical GPU timing, live IME and TalkBack remain open.

## Quick Example

```mbt check
///|
test "basic color and geometry primitives" {
  let accent = @nativebit.Color::rgba(59, 130, 246, 255)
  assert_eq(accent.r(), 59)
  assert_eq(accent.g(), 130)
  assert_eq(accent.b(), 246)
  assert_eq(accent.with_opacity(0.5).a(), 128)

  let clip = @nativebit.Rect::new(0.0, 0.0, 100.0, 80.0).intersect(
    @nativebit.Rect::new(40.0, 20.0, 100.0, 100.0),
  )
  assert_eq(clip, Some(@nativebit.Rect::new(40.0, 20.0, 60.0, 60.0)))
}
```

## Commands

Use the package filters below when running tests locally. Both desktop hosts target `native`, so an unfiltered `moon test` on macOS also tries to link Windows SDK libraries.

### Pure MoonBit Packages (All 4 Backends) & Phase 4 Guardrails

```sh
moon check --deny-warn --target all nativebit.mbt cmd/main engine element base examples/workbench_app
moon test --target all -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element -p z23cc/nativebit/base -p z23cc/nativebit/examples/workbench_app
moon test --target all --release -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element -p z23cc/nativebit/base -p z23cc/nativebit/examples/workbench_app
python3 scripts/check_core_semantic_purity.py
python3 scripts/check_wire_abi_parity.py
```

### `<100KB wasm-gc` Browser Previewer

```sh
moon check --deny-warn --target wasm-gc examples/web_preview
moon test --target wasm-gc -p z23cc/nativebit/examples/web_preview
moon build --target wasm-gc --release --strip examples/web_preview
wc -c _build/wasm-gc/release/build/examples/web_preview/web_preview.wasm
```

### macOS Host Library, Tests & Interactive Apps

```sh
# 1. Build the ARC host static library (Apple-shared platform/apple/native + macOS shell) and run
#    the Objective-C suites: Apple-shared smoke, F3 key norm (27/27), AX bridge (13/13)
./scripts/build_macos_host.sh --run-tests

# 2. Apple-shared purity gate: zero AppKit under platform/apple/native + iOS simulator -Werror build
python3 scripts/check_apple_shared_purity.py --build-iossim

# 3. Benchmark harness tests & Metal-validated native tests
python3 -m unittest -v bench/test_run_bench.py
MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/examples/demo -p z23cc/nativebit/examples/workbench

# 4. Headless deterministic workbench script replay (all 13 gates), live hardware benchmarks, & reproducible .app packaging
moon build --target native --release --strip examples/workbench
python3 bench/run_bench.py --mode ci
# Optional fixed-hardware W0..W7 measurement (with Electron 35 peer comparison when installed in bench/electron-baseline):
python3 bench/run_bench.py --mode live --out-json _build/bench/phase3_live_results.json
# Reproducible signed macOS NativeBit.app bundle:
./scripts/package_macos_app.sh --verify-reproducible
moon run --target native --release examples/workbench
moon run --target native --release examples/demo
```

### Windows and Web Workbench Verification

```sh
# Windows x64 Visual Studio developer shell with MSVC and the Windows SDK
python scripts/build_windows_host.py

# Build and smoke-test the ZIP in _build/dist/ for a separate test PC
python scripts/build_windows_host.py --package

# Optional manual check with two monitors and Microsoft Pinyin
python scripts/build_windows_host.py --focus-probe

# Separate single-display run. Scroll and type, then close the workbench.
# Raw DXGI counters go to _build/windows/dxgi-*.log.
python scripts/build_windows_host.py --present-probe

# Node 24 and Chrome or Chromium on PATH (or set CHROME_PATH)
python3 scripts/build_web_workbench.py

# Test-only dependencies for pinned WebKit and Chromium on macOS
npm ci --prefix bench/web --ignore-scripts --no-audit --no-fund
PLAYWRIGHT_SKIP_BROWSER_GC=1 bench/web/node_modules/.bin/playwright install chromium webkit
python3 scripts/build_web_workbench.py --cross-browser

# Open the printed localhost URL in Safari for manual IME and VoiceOver checks.
python3 scripts/build_web_workbench.py --serve

# Keep hardware-accelerated Chromium in front. Timings are in ms.
# stepAvg and stepP95 cover the host callback. attributes counts mirror mutations.
python3 scripts/build_web_workbench.py --bench
```

### Phase 4 Multi-Platform Probes & Android Spike

```sh
# Windows x64 MSVC + headless D3D11 WARP probe (run in x64 VS developer shell on Windows; type-checks on macOS/Linux)
python3 scripts/build_win_warp_probe.py

# Web W-P2 batch bridge benchmark (Node 24) + headless Chrome font-epoch / EditContext fixture
python3 scripts/run_web_probe.py

# iOS I-P1 dual-slice (IOS + IOSSIMULATOR) UIKit .app & .xcframework probe (add --run-sim when Simulator runtime is installed)
python3 scripts/build_ios_probe.py --build-only

# Android P4.5 NDK dual-ABI thin Vulkan 1.1 APK & text route benchmark APK (add --run-emu with a booted emulator/device)
python3 scripts/build_android_spike.py --build-only
python3 scripts/build_android_text_spike.py --build-only

# Dedicated unlocked test device with the debug probe absent. Use --serial for multiple devices.
python3 scripts/test_android_lifecycle.py
python3 scripts/build_android_spike.py --run-emu --lifecycle 10
```

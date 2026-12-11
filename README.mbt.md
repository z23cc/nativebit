# NativeBit (`z23cc/nativebit`)

High-performance, lightweight self-drawn native UI framework for MoonBit — built as a single-process, low-overhead alternative to Electron.

NativeBit keeps its entire layout engine, retained scene graph, input/IME state machine, overlay stack, accessibility tree, verification pyramid, and controlled UI primitives in **pure MoonBit** compiling across all four backends (`wasm`, `wasm-gc`, `js`, `native`), paired with a thin `-fobjc-arc` macOS host (`AppKit` + `Metal` + `CoreText`).

## Benchmark Highlights (NativeBit vs Electron 35.0.0)

Measured side-by-side on fixed hardware (`Apple M5 Max`, `128 GiB`, `macOS 27.0.1`, `AC Power`, `MTL_DEBUG_LAYER=0`) using identical whole-process-tree `proc_pid_rusage` accounting (`ProcessTreeTracker`):

| Metric / Workload | NativeBit (single process) | Electron 35.0.0 / Chromium 134 (multi-process) | Comparison |
|---|---|---|---|
| **Binary / Runtime Footprint** | **`2.66 MiB`** (`workbench.exe`, zero external runtime) | **`243.59 MiB`** (`Electron.app`) | **`91.4×` smaller** |
| **W0 · Cold Startup (`N=10`)** | **`228.7 ms`** p50 (10/10 hardware `presentedTime > 0`) | **`396.7 ms`** p50 (double-`rAF` first paint) | **`1.73×` faster** (`-168 ms`) |
| **W1 · 10s Real-Window Idle** | **`0.0606%` CPU** (`0` ticks / `0` submits), `1` proc, `RSS 110.6 MiB` (`phys 358.0 MiB`*) | **`5.1501%` CPU**, `5` procs, `RSS 450.5 MiB` (`phys 480.4 MiB`) | **`85×` lower idle CPU**, `4.07×` lower RSS |
| **W2 · 100k List Scroll (240f)** | CPU `p95 = 2.67 ms`, GPU `p95 = 0.94 ms`, total CPU **`688 ms`**, `RSS 52.9 MiB` | `rAF p95 = 9.20 ms`, total CPU **`1,170 ms`**, `5` procs, `RSS 494.2 MiB` | **`41.2%` less CPU**, `9.35×` lower RSS |
| **W3 · Stream Flood + Typing (120f)** | `p95 = 2.96 ms`, GPU `p95 = 0.80 ms`, total CPU **`353 ms`**, `RSS 53.1 MiB` | `rAF p95 = 8.90 ms`, total CPU **`916 ms`**, `5` procs, `RSS 478.2 MiB` | **`2.59×` less CPU**, `9.01×` lower RSS |
| **W5 · 5K Single-Field Typing (60f)** | GPU `p95 = 1.77 ms`, shaping **`3.98%`**, total CPU **`213 ms`**, `phys 418.1 MiB` | `rAF p95 = 8.80 ms`, total CPU **`717 ms`**, `5` procs, `phys 738.6 MiB` | **`3.36×` less CPU**, **`-320.5 MiB` footprint** |
| **W7 · 3-Window Concurrency** | **`1` proc**, `discard_ime = 0`, `RSS 117.4 MiB`, **`phys 382.7 MiB`** | **`7` procs**, `RSS 751.2 MiB`, **`phys 764.0 MiB`** | **`1` vs `7` procs**, **`-49.9%` footprint** |

*\*`W1` samples after a 1s settle while macOS Metal still holds its `~312 MiB` purgeable shader-compiler graphics pool; full methodology, display-rate disclosure (`60Hz` vs `120Hz`), and `W0`–`W7` raw tables are in [docs/phase3-benchmark-report.md](docs/phase3-benchmark-report.md). `examples/web_preview.wasm` is locked at **`97,412 B`** uncompressed (`484` defined functions, `0` imports).*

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

## Package Layout

| Package | Targets | Responsibility |
|---|---|---|
| `z23cc/nativebit` (root) | `wasm`, `wasm-gc`, `js`, `native` | Pure `Color`, `Rect`, and math primitives |
| `engine` | `wasm`, `wasm-gc`, `js`, `native` | Zero-`Msg` retained `Scene`, Flex/Box layout, `Double`-precision fixed & variable-height virtualized scrolling (dual Fenwick index + `VarListEditLog`), NBFP v1 + `NBEX` v1 sidecar encoder/strict validator (rounded SDF clip, `IconPort`, `SurfacePort` / `SurfaceQuad`), closed-form analytic springs & `Affine2D` transforms, deterministic SVG export (`nbfp_to_svg` / `nbfp_to_svg_ext`), 6-invariant `audit_scene` / `audit_scene_ext`, pure-value `InspectorSnapshot`, event ring codec, multiline `TextEditState` (`Undo`/`Redo`, IME/grapheme), focus scopes & keymap tables, overlay placement, `StreamGate`, and `--script` parser |
| `element` | `wasm`, `wasm-gc`, `js`, `native` | Declarative `Element[Msg]` DSL (`.spring`, `.clip_rounded`, `icon`, `surface_quad`, `.ax_*`), Elm-style `Runtime[State, Msg]` (`frame_with_host` & capability-negotiated `frame_with_host_ext`, `poll_surfaces`, `dispose`), unified L0–L4 keyboard arbitration, fixed & variable-height `virtual_list`, ordered `layer_stack` overlays, `PersistSlice`, on-demand `NBAX` v1 accessibility snapshots & action dispatch, frozen `InspectorSnapshot` capture, headless `--script` replay, and `AgentCursor` line protocol |
| `base` | `wasm`, `wasm-gc`, `js`, `native` | Pure controlled primitives (`Focus`, `Keymap`, `TextInput`, `EditField`, `UndoableEditField`, `VirtualList`, `Menu / Popover`, `Command Palette`, `InspectorPanel`) plus `Theme` (`#derive(Eq, Debug, ToJson, FromJson)`, zero closures in models, zero `Runtime`/`request_scroll`) |
| `platform/macos` | `native` (macOS) | Thin `-fobjc-arc` host static library: multi-window `AppKit` shell (`Peer` & non-activating `NSPanel`, fused titlebar, 64-bit sequenced dispatch ledger + `ack_barrier`, per-screen `CADisplayLink`), native `NSMenu` (`NBMN` v1) + context menus + async `NSOpenPanel`/`NSSavePanel`, `NSTextInputClient` IME, on-demand `NSAccessibility` (`NBAX` v1), isolated `NbResourceDomain` per panel, `Metal` NBFP v1/`NBEX` v1 renderer (rounded SDF clip, linear `iconPSO`, 3-slot strong-lease `surfacePSO`), `CoreText` + SF Symbol/R8 icon atlas, and thread-CPU/GPU/hardware-presentation telemetry |

### Examples & Benchmarks

- `examples/demo` — macOS Metal/CoreText interactive demo with IME text input, live resize, and Metal/SF Symbol/NSPanel validation tests.
- `examples/workbench` — Flagship fused-titlebar macOS workbench with a second live `Peer` window (variable-height stream + shared Metal `SurfaceQuad`), 100k-row fixed & variable-height `VirtualList`, multiline Chinese IME editor (`Undo`/`Redo`, double/triple-click selection, Tab indent, PageUp/PageDown), real-time Metal `SurfaceQuad` canvases, stale-epoch-safe background streaming, `Cmd+K` Command Palette, native `NSMenu` + context menus + async Open/Save panels, closed-form spring motion, `Cmd+Option+I` non-activating read-only UI Inspector, on-demand `NSAccessibility` (`NBAX` v1), 13 deterministic `--script` replay gates, `--bench-live W0..W7`, and reproducible `NativeBit.app` packaging.
- `examples/web_preview` — Zero-import `<100KB` `wasm-gc` browser previewer (`97,412` bytes uncompressed, `484` defined functions, `0` imports; Canvas 2D NBFP v1 consumer).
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
- **Next (Phase 4 — spec frozen in [docs/phase4-spec.md](docs/phase4-spec.md))** — Wave 0 protocol de-macOS-ification & 5-day parallel probes → Wave 1 Windows x64 single-window workbench (D3D11 + DirectWrite + TSF + UIA + WARP CI) & Apple zero-AppKit shared layer → gated Wave 2/3 production Web (`platform/web/`) and iOS/iPadOS → Android bounded Spike (production deferred to Phase 5).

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

### Pure MoonBit Packages (All 4 Backends)

```sh
moon check --deny-warn --target all nativebit.mbt cmd/main engine element base
moon test --target all -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element -p z23cc/nativebit/base
moon test --target all --release -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element -p z23cc/nativebit/base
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
# 1. Build macOS ARC host static library
mkdir -p _build/macos
for src in nb_host_macos nb_text_atlas nb_metal_renderer nb_window_macos; do
  /usr/bin/clang -c -fobjc-arc -Wall -Wextra -Werror -O2 "platform/macos/native/${src}.m" -o "_build/macos/${src}.o"
done
rm -f _build/macos/libnb_host_macos.a
/usr/bin/libtool -static -o _build/macos/libnb_host_macos.a \
  _build/macos/nb_host_macos.o \
  _build/macos/nb_text_atlas.o \
  _build/macos/nb_metal_renderer.o \
  _build/macos/nb_window_macos.o

# 2. Run macOS host Objective-C tests (F3 key norm + AX bridge), benchmark harness tests, & Metal-validated native tests
/usr/bin/clang -fobjc-arc -Wall -Wextra -Werror -O2 -I. \
  platform/macos/native/tests/test_f3_key_norm.m \
  _build/macos/nb_host_macos.o _build/macos/nb_text_atlas.o _build/macos/nb_metal_renderer.o \
  -framework Foundation -framework AppKit -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics -framework UniformTypeIdentifiers \
  -o _build/macos/test_f3_key_norm
_build/macos/test_f3_key_norm

/usr/bin/clang -fobjc-arc -Wall -Wextra -Werror -O2 -I. \
  platform/macos/native/tests/test_ax_bridge.m \
  _build/macos/nb_host_macos.o _build/macos/nb_text_atlas.o _build/macos/nb_metal_renderer.o \
  -framework Foundation -framework AppKit -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics -framework UniformTypeIdentifiers \
  -o _build/macos/test_ax_bridge
_build/macos/test_ax_bridge

python3 -m unittest -v bench/test_run_bench.py
MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/examples/demo -p z23cc/nativebit/examples/workbench

# 3. Headless deterministic workbench script replay (all 13 gates), live hardware benchmarks, & reproducible .app packaging
moon build --target native --release --strip examples/workbench
python3 bench/run_bench.py --mode ci
# Optional fixed-hardware W0..W7 measurement (with Electron 35 peer comparison when installed in bench/electron-baseline):
python3 bench/run_bench.py --mode live --out-json _build/bench/phase3_live_results.json
# Reproducible signed macOS NativeBit.app bundle:
./scripts/package_macos_app.sh --verify-reproducible
moon run --target native --release examples/workbench
moon run --target native --release examples/demo
```

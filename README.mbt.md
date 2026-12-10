# NativeBit (`z23cc/nativebit`)

High-performance, lightweight self-drawn native UI framework for MoonBit.

NativeBit keeps its entire layout, retained scene graph, input/IME state machine, overlay stack, verification pyramid, and controlled UI primitives in **pure MoonBit** compiling across all four backends (`wasm`, `wasm-gc`, `js`, `native`), paired with a thin `-fobjc-arc` macOS host (`AppKit` + `Metal` + `CoreText`).

## Documentation

- Architecture & roadmap: [docs/architecture.md](docs/architecture.md)
- Phase 1 interface & NBFP v1 binary protocol: [docs/phase1-spec.md](docs/phase1-spec.md)
- Phase 2 Batch 1 spec (IME, `TextInput`, 100k `VirtualList`, `StreamGate`, `--script`, workbench): [docs/phase2-spec.md](docs/phase2-spec.md)
- Phase 2 Batch 2 overview spec (Verification pyramid, `<100KB wasm-gc`, Focus/Keymap, Overlays, `base/`, Springs, `submit_ext`): [docs/phase2-batch2-spec.md](docs/phase2-batch2-spec.md)
- Phase 2 · P2.10 spec (Closed-form analytic springs & `Affine2D` presentation transforms): [docs/phase2-p210-spring-spec.md](docs/phase2-p210-spring-spec.md)
- Phase 2 · P2.11 spec (`submit_ext` / `NBEX` v1, rounded SDF clip, R8 icon atlas, & read-only Inspector): [docs/phase2-p211-inspector-spec.md](docs/phase2-p211-inspector-spec.md)

## Package Layout

| Package | Targets | Responsibility |
|---|---|---|
| `z23cc/nativebit` (root) | `wasm`, `wasm-gc`, `js`, `native` | Pure `Color`, `Rect`, and math primitives |
| `engine` | `wasm`, `wasm-gc`, `js`, `native` | Zero-`Msg` retained `Scene`, Flex/Box layout, `Double`-precision virtualized scrolling, NBFP v1 + `NBEX` v1 sidecar encoder/strict validator, opt-in rounded SDF clip, `IconPort`, closed-form analytic springs & `Affine2D` transforms, deterministic SVG export (`nbfp_to_svg` / `nbfp_to_svg_ext`), 6-invariant `audit_scene` / `audit_scene_ext`, pure-value `InspectorSnapshot`, event ring codec, `TextEditState` (IME/grapheme), focus scopes & keymap tables, overlay placement, `StreamGate`, and `--script` parser |
| `element` | `wasm`, `wasm-gc`, `js`, `native` | Declarative `Element[Msg]` DSL (`.spring`, `.clip_rounded`, `icon`), Elm-style `Runtime[State, Msg]` (`frame_with_host` & capability-negotiated `frame_with_host_ext`), unified L0–L4 keyboard arbitration, `virtual_list`, ordered `layer_stack` overlays, `PersistSlice`, frozen `InspectorSnapshot` capture, headless `--script` replay, and `AgentCursor` line protocol |
| `base` | `wasm`, `wasm-gc`, `js`, `native` | Seven pure controlled primitives (`Focus`, `Keymap`, `TextInput`, `VirtualList`, `Menu / Popover`, `Command Palette`, `InspectorPanel`) plus `Theme` and `EditField` (`#derive(Eq, Debug, ToJson, FromJson)`, zero closures in models, zero `Runtime`/`request_scroll`) |
| `platform/macos` | `native` (macOS) | Thin `-fobjc-arc` host static library: single-pump `AppKit` fused titlebar, `NSTextInputClient` IME & non-activating Inspector `NSPanel`, isolated `NbResourceDomain` per panel, `Metal` NBFP v1/`NBEX` v1 renderer (rounded SDF clip + linear `iconPSO`), and `CoreText` + SF Symbol/R8 icon atlas |

### Examples

- `examples/demo` — macOS Metal/CoreText interactive demo with IME text input, live resize, and P2.11 Metal/SF Symbol/NSPanel validation tests.
- `examples/workbench` — Fused-titlebar macOS mini-workbench with a 100k-row `VirtualList`, stale-epoch-safe background streaming, `Cmd+K` Command Palette with continuous Chinese IME filtering, nested menus, closed-form spring motion, `Cmd+Option+I` non-activating read-only UI Inspector, and 9 deterministic `--script` replay gates.
- `examples/web_preview` — Zero-import `<100KB` `wasm-gc` browser previewer (`97,212` bytes uncompressed, `484` defined functions, `0` imports; Canvas 2D NBFP v1 consumer).

## Implementation Status

- **Phase 1 (M1.1–M1.6)** — Done: NBFP v1 binary protocol, Flex/Box layout, Metal renderer, CoreText glyph atlas, AppKit window/event ring.
- **Phase 2 Batch 1 (P2.1–P2.4)** — Done: macOS IME/clipboard/fused-titlebar host, `TextEditState` & `TextInput`, 100k-row `Double`-precision `VirtualList` + `StreamGate` + `--script` DSL, `examples/workbench`.
- **Phase 2 Batch 2 (P2.5–P2.11)** — Done:
  - **P2.5** — Done: NBFP v1 round-trip decoder, 6-invariant `audit_scene`, deterministic physical-pixel SVG export, `AgentCursor` (`eval_agent_line`).
  - **P2.6** — Done: `<100KB wasm-gc` `examples/web_preview` (`0` wasm imports, currently locked at `97,212 B` / `484` defined functions) and CI package boundary guardrails.
  - **P2.7** — Done: Focus scopes/roving groups, unified L0–L4 keymap arbitration, macOS F3 key normalization & CI test (`test_f3_key_norm.m`).
  - **P2.8** — Done: Ordered `layer_stack` overlays (`modal`, `topmost`, `Exiting`, `OutsideClick`, cascading `AnchorLost`), zero-layout `Theme` hot-swap, `PersistSlice` row-anchor persistence.
  - **P2.9 (P2.9a + P2.9b)** — Done: Pure MoonBit `base/` controlled primitives + 4-target CI guardrails + `examples/workbench` integration (`Cmd+K` Command Palette with continuous Chinese IME filtering, nested menus, `Theme` hot-swap, `PersistSlice`, and 4 `--script` gates).
  - **P2.10** (`41d83a2`) — Done: Closed-form analytic springs (exact underdamped/critical/overdamped `Double` solver, C¹ velocity-preserving retargeting, `Affine2D` presentation transforms, dual-ε `pending_terminal_accept`, exiting overlay `on_exit_done`, and `--script spring-motion`).
  - **P2.11** (`d198b23`) — Done: Capability-negotiated `submit_ext` (`NBEX` v1 sidecar + bijective C/MoonBit strict validator), 4-way single-source opt-in rounded SDF clip, R8 icon atlas & SF Symbols (`NbResourceDomain` isolation + atomic `(icon_id, epoch)` lifecycle), non-activating `NSPanel` read-only UI Inspector (`base/inspector_panel.mbt`, `Cmd+Option+I`, `--script inspector-ext`), and CI wasm function-count lock (`<= 484`).
- **Next (Phase 3)** — Flagship workbench & OS shell completion (multi-window coordination, `NSMenu`, `NSOpenPanel`/`NSSavePanel`, `.app` packaging, on-demand `NSAccessibility`, host offscreen surface escape hatch for terminal/charts, variable-height lists, and Electron/NSH benchmarks; gate-driven optional items: Opt-1 elastic overscroll, Opt-2 profile-driven ASCII fast path).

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

# 2. Run macOS host F3 key normalization tests & Metal-validated native tests
/usr/bin/clang -fobjc-arc -Wall -Wextra -Werror -O2 -I. \
  platform/macos/native/tests/test_f3_key_norm.m \
  _build/macos/nb_host_macos.o _build/macos/nb_text_atlas.o _build/macos/nb_metal_renderer.o \
  -framework Foundation -framework AppKit -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics \
  -o _build/macos/test_f3_key_norm
_build/macos/test_f3_key_norm

MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/examples/demo -p z23cc/nativebit/examples/workbench

# 3. Headless deterministic workbench script replay (all 9 gates) or interactive launch (Cmd+Opt+I toggles Inspector)
moon build --target native --release --strip examples/workbench
for s in builtin vl-100k stream-flood focus-keymap nested-menu cmd-palette-ime theme-hotswap spring-motion inspector-ext; do
  _build/native/release/build/examples/workbench/workbench.exe --script "$s"
done
moon run --target native --release examples/workbench
moon run --target native --release examples/demo
```

# NativeBit (`z23cc/nativebit`)

High-performance, lightweight self-drawn native UI framework for MoonBit.

NativeBit keeps its entire layout, retained scene graph, input/IME state machine, overlay stack, verification pyramid, and controlled UI primitives in **pure MoonBit** compiling across all four backends (`wasm`, `wasm-gc`, `js`, `native`), paired with a thin `-fobjc-arc` macOS host (`AppKit` + `Metal` + `CoreText`).

## Documentation

- Architecture & roadmap: [docs/architecture.md](docs/architecture.md)
- Phase 1 interface & NBFP v1 binary protocol: [docs/phase1-spec.md](docs/phase1-spec.md)
- Phase 2 Batch 1 spec (IME, `TextInput`, 100k `VirtualList`, `StreamGate`, `--script`, workbench): [docs/phase2-spec.md](docs/phase2-spec.md)
- Phase 2 Batch 2 spec (Verification pyramid, `<100KB wasm-gc`, Focus/Keymap, Overlays, `base/`, Springs, `submit_ext`): [docs/phase2-batch2-spec.md](docs/phase2-batch2-spec.md)

## Package Layout

| Package | Targets | Responsibility |
|---|---|---|
| `z23cc/nativebit` (root) | `wasm`, `wasm-gc`, `js`, `native` | Pure `Color`, `Rect`, and math primitives |
| `engine` | `wasm`, `wasm-gc`, `js`, `native` | Zero-`Msg` retained `Scene`, Flex/Box layout, `Double`-precision virtualized scrolling, NBFP v1 encoder/decoder, deterministic physical-pixel SVG exporter, 6-invariant `audit_scene`, event ring codec, `TextEditState` (IME/grapheme), focus scopes & keymap tables, overlay placement, `StreamGate`, and `--script` parser |
| `element` | `wasm`, `wasm-gc`, `js`, `native` | Declarative `Element[Msg]` DSL, Elm-style `Runtime[State, Msg]`, unified L0–L4 keyboard arbitration, `virtual_list`, ordered `layer_stack` overlays, `PersistSlice`, headless `--script` replay, and `AgentCursor` line protocol |
| `base` | `wasm`, `wasm-gc`, `js`, `native` | Six pure controlled primitives (`Focus`, `Keymap`, `TextInput`, `VirtualList`, `Menu / Popover`, `Command Palette`) plus `Theme` and `EditField` (`#derive(Eq, Debug, ToJson, FromJson)`, zero closures in models, zero `Runtime`/`request_scroll`) |
| `platform/macos` | `native` (macOS) | Thin `-fobjc-arc` host static library: `AppKit` fused titlebar & `NSTextInputClient` IME, `Metal` NBFP v1 renderer, and `CoreText` glyph atlas |

### Examples

- `examples/demo` — macOS Metal/CoreText interactive demo with IME text input and live resize.
- `examples/workbench` — Fused-titlebar macOS mini-workbench with a 100k-row `VirtualList`, stale-epoch-safe background streaming, and headless `--script` replay.
- `examples/web_preview` — Zero-import `<100KB` `wasm-gc` browser previewer (`95,563` bytes uncompressed; Canvas 2D NBFP v1 consumer).

## Implementation Status

- **Phase 1 (M1.1–M1.6)** — Done: NBFP v1 binary protocol, Flex/Box layout, Metal renderer, CoreText glyph atlas, AppKit window/event ring.
- **Phase 2 Batch 1 (P2.1–P2.4)** — Done: macOS IME/clipboard/fused-titlebar host, `TextEditState` & `TextInput`, 100k-row `Double`-precision `VirtualList` + `StreamGate` + `--script` DSL, `examples/workbench`.
- **Phase 2 Batch 2 (in progress)**:
  - **P2.5** — Done: NBFP v1 round-trip decoder, 6-invariant `audit_scene`, deterministic physical-pixel SVG export, `AgentCursor` (`eval_agent_line`).
  - **P2.6** — Done: `<100KB wasm-gc` `examples/web_preview` (`95,563 B`, zero wasm imports) and CI package boundary guardrails.
  - **P2.7** — Done: Focus scopes/roving groups, unified L0–L4 keymap arbitration, macOS F3 key normalization & CI test (`test_f3_key_norm.m`).
  - **P2.8** — Done: Ordered `layer_stack` overlays (`modal`, `topmost`, `Exiting`, `OutsideClick`, cascading `AnchorLost`), zero-layout `Theme` hot-swap, `PersistSlice` row-anchor persistence.
  - **P2.9 (P2.9a + P2.9b)** — Done: Pure MoonBit `base/` 6 controlled primitives + 4-target CI guardrails + `examples/workbench` integration (`Cmd+K` Command Palette with continuous Chinese IME filtering, nested menus, `Theme` hot-swap, `PersistSlice`, and 4 new `--script` gates).
  - **Upcoming (Wave 3)** — P2.10 (closed-form analytic springs), P2.11 (`submit_ext` negotiated rendering & read-only UI Inspector).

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
/usr/bin/clang -fobjc-arc -Wall -Wextra -Werror -O2 \
  platform/macos/native/tests/test_f3_key_norm.m \
  _build/macos/libnb_host_macos.a \
  -framework Foundation -framework AppKit -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics \
  -o _build/macos/test_f3_key_norm
_build/macos/test_f3_key_norm

MTL_DEBUG_LAYER=1 moon test --target native -p z23cc/nativebit/examples/demo -p z23cc/nativebit/examples/workbench

# 3. Headless deterministic workbench script replay or interactive launch
moon build --target native --release examples/workbench
_build/native/release/build/examples/workbench/workbench.exe --script builtin
moon run --target native --release examples/workbench
moon run --target native --release examples/demo
```

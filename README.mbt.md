# NativeBit (`z23cc/nativebit`)

High-performance, lightweight self-drawn native UI framework for MoonBit.

- Architecture & roadmap: [docs/architecture.md](docs/architecture.md)
- Phase 1 interface & binary protocol spec: [docs/phase1-spec.md](docs/phase1-spec.md)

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

```sh
# Check pure MoonBit packages across all backends (wasm, wasm-gc, js, native)
moon check --deny-warn --target all . cmd/main engine element
moon test --target all -p z23cc/nativebit -p z23cc/nativebit/cmd/main -p z23cc/nativebit/engine -p z23cc/nativebit/element

# Build macOS ARC host static library and run Phase 1 Metal/CoreText/AppKit demo & tests
mkdir -p _build/macos
for src in nb_host_macos nb_text_atlas nb_metal_renderer nb_window_macos; do
  /usr/bin/clang -c -fobjc-arc -Wall -Wextra -Werror -O2 "platform/macos/native/${src}.m" -o "_build/macos/${src}.o"
done
rm -f _build/macos/libnb_host_macos.a
/usr/bin/libtool -static -o _build/macos/libnb_host_macos.a _build/macos/nb_host_macos.o _build/macos/nb_text_atlas.o _build/macos/nb_metal_renderer.o _build/macos/nb_window_macos.o
MTL_DEBUG_LAYER=1 moon test --target native examples/demo
moon run --target native --release examples/demo
```

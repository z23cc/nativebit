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
moon check --deny-warn --target all nativebit.mbt cmd/main
moon test --target all -p z23cc/nativebit -p z23cc/nativebit/cmd/main

# Run macOS Phase 0 Metal/CoreText probe tests
moon test --target native platform/macos_probe cmd/phase0_probe
```

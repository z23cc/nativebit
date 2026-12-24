///|
/// The 160x120 NBFP v1 fixture shared with `experiments/win_warp_probe` (D3D11 WARP) so the Vulkan
/// readback is held to the same reference pixels and 2 LSB tolerance.
const Width = 160

///|
const Height = 120

///|
fn box(w : Float, h : Float) -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
}

///|
fn fixture_packet() -> FixedArray[Byte] raise @engine.PacketError {
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    { ..box(160.0, 120.0), direction: Column, pad_l: 16.0, pad_t: 16.0, },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    2UL,
    box(64.0, 40.0),
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(220, 88, 40),
      radius: @nb.Corners::all(12.0),
      shadows: [
        @engine.Shadow::new(
          @nb.Color::rgba(0, 0, 0, 128),
          blur_pt=4.0,
          offset_x_pt=6.0,
        ),
      ],
    }),
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    3UL,
    { ..box(48.0, 32.0), margin_l: 32.0, margin_t: -20.0, },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgba(16, 144, 240, 128),
      shadows: [
        @engine.Shadow::new(@nb.Color::rgba(0, 0, 0, 128), offset_y_pt=4.5),
      ],
    }),
    -1,
    -1,
  )
  let clip = arena.push_box(
    root,
    4UL,
    { ..box(36.0, 20.0), margin_t: 12.0, overflow: Clip, },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    clip,
    5UL,
    box(60.0, 20.0),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(40, 180, 100), }),
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    6UL,
    { ..box(16.0, 12.0), margin_t: 4.0, },
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(200, 170, 30), }),
    -1,
    -1,
  )
  arena.set_root(root)
  let scene = @engine.Scene::new()
  scene.reconcile(arena)
  scene.layout(160.0, 120.0, @engine.DeterministicMetricsShaper::new())
  scene.encode(160.0, 120.0, 1.0, @nb.Color::rgb(34, 54, 78))
}

///|
priv struct Probe {
  x : Int32
  y : Int32
  expected : (Int32, Int32, Int32, Int32)
}

///|
/// Same sample points and expectations as the WARP probe, in `nb_android_spike.h` order.
let probes : FixedArray[Probe] = [
  { x: 150, y: 110, expected: (34, 54, 78, 255), },
  { x: 32, y: 30, expected: (220, 88, 40, 255), },
  { x: 16, y: 16, expected: (34, 54, 78, 255), },
  { x: 56, y: 44, expected: (162, 120, 178, 255), },
  { x: 86, y: 30, expected: (29, 47, 69, 255), },
  { x: 95, y: 72, expected: (29, 46, 68, 255), },
  { x: 51, y: 88, expected: (40, 180, 100, 255), },
  { x: 52, y: 88, expected: (34, 54, 78, 255), },
  { x: 20, y: 108, expected: (200, 170, 30, 255), },
]

///|
fn pixel(
  rgba : FixedArray[Byte],
  width : Int32,
  x : Int32,
  y : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let i = (y * width + x) * 4
  (
    rgba[i].to_int(),
    rgba[i + 1].to_int(),
    rgba[i + 2].to_int(),
    rgba[i + 3].to_int(),
  )
}

///|
fn within_tolerance(
  actual : (Int32, Int32, Int32, Int32),
  expected : (Int32, Int32, Int32, Int32),
) -> Bool {
  let (r, g, b, a) = actual
  let (er, eg, eb, ea) = expected
  (r - er).abs() <= 2 &&
  (g - eg).abs() <= 2 &&
  (b - eb).abs() <= 2 &&
  (a - ea).abs() <= 2
}

///|
/// Packs a pixel as little-endian RGBA8 (`r | g << 8 | b << 16 | a << 24`).
fn pack_rgba(value : (Int32, Int32, Int32, Int32)) -> Int32 {
  let (r, g, b, a) = value
  r | (g << 8) | (b << 16) | (a << 24)
}

///|
fn fnv1a(rgba : FixedArray[Byte]) -> UInt64 {
  rgba.fold(init=0xcbf29ce484222325UL, (hash, byte) => {
    (hash ^ byte.to_uint64()) * 0x100000001b3UL
  })
}

///|
fn hi32(x : UInt64) -> Int32 {
  (x >> 32).to_uint().reinterpret_as_int()
}

///|
fn lo32(x : UInt64) -> Int32 {
  x.to_uint().reinterpret_as_int()
}

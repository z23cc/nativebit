///|
#borrow(out6)
extern "C" fn nb_win_probe_protocol_versions(
  out6 : FixedArray[UInt32],
) -> Int32 = "nb_win_probe_protocol_versions"

///|
extern "C" fn nb_win_probe_u64_roundtrip(x : UInt64) -> UInt64 = "nb_win_probe_u64_roundtrip"

///|
#borrow(packet, rgba, out_w, out_h)
extern "C" fn nb_win_probe_warp_render_nbfp(
  packet : FixedArray[Byte],
  packet_len : Int32,
  rgba : FixedArray[Byte],
  out_cap : Int32,
  out_w : FixedArray[Int32],
  out_h : FixedArray[Int32],
) -> Int32 = "nb_win_probe_warp_render_nbfp"

///|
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
fn format_pixel(value : (Int32, Int32, Int32, Int32)) -> String {
  let (r, g, b, a) = value
  "(\{r},\{g},\{b},\{a})"
}

///|
fn assert_pixel(
  name : String,
  actual : (Int32, Int32, Int32, Int32),
  expected : (Int32, Int32, Int32, Int32),
) -> Unit raise {
  let (r, g, b, a) = actual
  let (er, eg, eb, ea) = expected
  assert_true(
    (r - er).abs() <= 2 &&
    (g - eg).abs() <= 2 &&
    (b - eb).abs() <= 2 &&
    (a - ea).abs() <= 2,
    msg="\{name}: got \{format_pixel(actual)}, expected \{format_pixel(expected)} (tolerance 2 LSB)",
  )
}

///|
fn fnv1a(rgba : FixedArray[Byte]) -> UInt64 {
  rgba.fold(init=0xcbf29ce484222325UL, (hash, byte) => {
    (hash ^ byte.to_uint64()) * 0x100000001b3UL
  })
}

///|
fn hex_bytes(bytes : FixedArray[Byte]) -> String {
  let digits : FixedArray[Char] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f',
  ]
  let builder = StringBuilder(capacity=bytes.length() * 2)
  for byte in bytes {
    let n = byte.to_int()
    builder.write_char(digits[n >> 4])
    builder.write_char(digits[n & 15])
  }
  builder.to_string()
}

///|
fn run_probe() -> Unit raise {
  let versions = FixedArray::make(6, 0U)
  assert_eq(nb_win_probe_protocol_versions(versions), 1)
  assert_eq(versions, [1U, 1U, 1U, 1U, 1U, 1U])
  let abi_value = 0xfedcba9876543210UL
  let returned = nb_win_probe_u64_roundtrip(abi_value)
  assert_eq(returned, abi_value)

  let packet = fixture_packet()
  let rgba = FixedArray::make(Width * Height * 4, b'\x00')
  let out_w = FixedArray::make(1, 0)
  let out_h = FixedArray::make(1, 0)
  let status = nb_win_probe_warp_render_nbfp(
    packet,
    packet.length(),
    rgba,
    rgba.length(),
    out_w,
    out_h,
  )
  assert_eq(status, 0)
  assert_eq((out_w[0], out_h[0]), (Width, Height))

  let clear = pixel(rgba, Width, 150, 110)
  let body = pixel(rgba, Width, 32, 30)
  let corner = pixel(rgba, Width, 16, 16)
  let blend = pixel(rgba, Width, 56, 44)
  let soft = pixel(rgba, Width, 86, 30)
  let sharp = pixel(rgba, Width, 95, 72)
  let inside = pixel(rgba, Width, 51, 88)
  let outside = pixel(rgba, Width, 52, 88)
  let popped = pixel(rgba, Width, 20, 108)
  assert_pixel("background", clear, (34, 54, 78, 255))
  assert_pixel("rounded body", body, (220, 88, 40, 255))
  assert_pixel("rounded corner", corner, (34, 54, 78, 255))
  assert_pixel("linear blend", blend, (162, 120, 178, 255))
  assert_pixel("soft shadow", soft, (29, 47, 69, 255))
  assert_pixel("sharp shadow edge", sharp, (29, 46, 68, 255))
  assert_pixel("inside clip", inside, (40, 180, 100, 255))
  assert_pixel("outside clip", outside, (34, 54, 78, 255))
  assert_pixel("after pop", popped, (200, 170, 30, 255))

  let abi_hex = returned.to_string(radix=16)
  let hash = fnv1a(rgba).to_string(radix=16)
  println(
    "WARP_PROBE_OK versions=1,1,1,1,1,1 u64=\{abi_hex} submit=Accepted size=\{Width}x\{Height} packet_bytes=\{packet.length()} clear=\{format_pixel(clear)} body=\{format_pixel(body)} corner=\{format_pixel(corner)} blend=\{format_pixel(blend)} soft=\{format_pixel(soft)} sharp=\{format_pixel(sharp)} clip_in=\{format_pixel(inside)} clip_out=\{format_pixel(outside)} pop=\{format_pixel(popped)} fnv1a64=\{hash}",
  )
  if @env.args().contains("--dump-rgba") {
    println(hex_bytes(rgba))
  }
}

///|
fn main {
  run_probe() catch {
    error => abort("WARP probe failed: \{error}")
  }
}

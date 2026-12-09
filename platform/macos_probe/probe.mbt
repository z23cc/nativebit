///|
extern "C" fn nb_probe_has_arc() -> Int32 = "nb_probe_has_arc"

///|
extern "C" fn nb_probe_register_cb(
  cb : FuncRef[(Int32, Double, Double) -> Int32],
) -> Int32 = "nb_probe_register_cb"

///|
extern "C" fn nb_probe_fire_cb(kind : Int32, a : Double, b : Double) -> Int32 = "nb_probe_fire_cb"

///|
#borrow(buf)
extern "C" fn nb_probe_sum_borrowed_bytes(
  buf : FixedArray[Byte],
  len : Int32,
) -> Int32 = "nb_probe_sum_borrowed_bytes"

///|
#borrow(text, out_width)
extern "C" fn nb_probe_measure_utf16_text(
  text : String,
  len : Int32,
  font_size : Double,
  out_width : FixedArray[Double],
) -> Int32 = "nb_probe_measure_utf16_text"

///|
extern "C" fn nb_probe_metal_device_ok() -> Int32 = "nb_probe_metal_device_ok"

///|
extern "C" fn nb_probe_gpu_is_uma() -> Int32 = "nb_probe_gpu_is_uma"

///|
extern "C" fn nb_probe_shader_compile_ms() -> Double = "nb_probe_shader_compile_ms"

///|
extern "C" fn nb_probe_last_text_ms() -> Double = "nb_probe_last_text_ms"

///|
extern "C" fn nb_probe_last_full_gpu_ms() -> Double = "nb_probe_last_full_gpu_ms"

///|
extern "C" fn nb_probe_last_dirty_gpu_ms() -> Double = "nb_probe_last_dirty_gpu_ms"

///|
extern "C" fn nb_probe_print_gpu_info() = "nb_probe_print_gpu_info"

///|
#borrow(quad_bytes, text)
extern "C" fn nb_render_offscreen_full(
  width : Int32,
  height : Int32,
  quad_bytes : FixedArray[Byte],
  quad_byte_len : Int32,
  text : String,
  text_len : Int32,
  text_x : Float,
  text_y : Float,
  font_size_px : Float,
  text_rgba : UInt32,
) -> Int32 = "nb_render_offscreen_full"

///|
#borrow(quad_bytes)
extern "C" fn nb_render_offscreen_dirty_quads(
  quad_bytes : FixedArray[Byte],
  quad_byte_len : Int32,
  sx : Int32,
  sy : Int32,
  sw : Int32,
  sh : Int32,
) -> Int32 = "nb_render_offscreen_dirty_quads"

///|
extern "C" fn nb_read_offscreen_pixel_rgba(x : Int32, y : Int32) -> UInt32 = "nb_read_offscreen_pixel_rgba"

///|
#borrow(path_utf8)
extern "C" fn nb_save_offscreen_png(
  path_utf8 : Bytes,
  path_len : Int32,
) -> Int32 = "nb_save_offscreen_png"

///|
extern "C" fn nb_run_window_probe(
  width_pt : Int32,
  height_pt : Int32,
  auto_close_ms : Int32,
) -> Int32 = "nb_run_window_probe"

///|
#derive(Eq, Debug)
pub suberror ProbeError {
  CallbackRegistrationFailed
  InvalidDimensions(Int32, Int32)
  InvalidScissor(Int32, Int32, Int32, Int32)
  RenderFailed(String)
  SavePngFailed
  WindowProbeFailed
}

///|
#derive(Eq, Debug)
pub(all) struct TextMetrics {
  glyph_count : Int32
  width_pt : Double
}

///|
#derive(Eq, Debug)
pub(all) enum ProbeEvent {
  MouseDown(Double, Double)
  KeyDown(Double, Double)
  InsertText(Int32)
  SetMarkedText(Int32, Int32)
  RunLoopTick(Int32)
  Unknown(Int32, Double, Double)
}

///|
pub fn ProbeEvent::from_raw(kind : Int32, a : Double, b : Double) -> ProbeEvent {
  match kind {
    1 => MouseDown(a, b)
    2 => KeyDown(a, b)
    3 => InsertText(a.to_int())
    4 => SetMarkedText(a.to_int(), b.to_int())
    10 => RunLoopTick(a.to_int())
    _ => Unknown(kind, a, b)
  }
}

///|
#derive(Eq, Debug)
pub(all) struct UberQuad {
  rect : @nb.Rect
  corners : @nb.Corners
  fill : @nb.Color
  border : @nb.Color
  border_width : Float
  shadow_blur : Float
  shadow : @nb.Color
  shadow_offset_y : Float
}

///|
pub fn has_objc_arc() -> Bool {
  nb_probe_has_arc() != 0
}

///|
pub fn register_probe_cb(
  cb : FuncRef[(Int32, Double, Double) -> Int32],
) -> Unit raise ProbeError {
  guard nb_probe_register_cb(cb) != 0 else { raise CallbackRegistrationFailed }
}

///|
pub fn fire_probe_cb(kind : Int32, a : Double, b : Double) -> Int32 {
  nb_probe_fire_cb(kind, a, b)
}

///|
pub fn sum_borrowed_bytes(buf : FixedArray[Byte]) -> Int32 {
  nb_probe_sum_borrowed_bytes(buf, buf.length())
}

///|
pub fn measure_utf16_text(text : String, font_size : Double) -> TextMetrics {
  let out = FixedArray::make(1, 0.0)
  let glyph_count = nb_probe_measure_utf16_text(
    text,
    text.length(),
    font_size,
    out,
  )
  { glyph_count, width_pt: out[0], }
}

///|
pub fn metal_device_available() -> Bool {
  nb_probe_metal_device_ok() != 0
}

///|
pub fn gpu_is_uma() -> Bool {
  nb_probe_gpu_is_uma() != 0
}

///|
pub fn shader_compile_ms() -> Double {
  nb_probe_shader_compile_ms()
}

///|
pub fn last_text_ms() -> Double {
  nb_probe_last_text_ms()
}

///|
pub fn last_full_gpu_ms() -> Double {
  nb_probe_last_full_gpu_ms()
}

///|
pub fn last_dirty_gpu_ms() -> Double {
  nb_probe_last_dirty_gpu_ms()
}

///|
pub fn print_gpu_info() -> Unit {
  nb_probe_print_gpu_info()
}

///|
/// Encode `UberQuad` instances into tightly packed 64-byte little-endian records
/// matching `NbUberQuad` in `platform/macos_probe/bridge.m`.
pub fn encode_quads(quads : Array[UberQuad]) -> FixedArray[Byte] {
  let stride = 64
  let buf = FixedArray::make(quads.length() * stride, b'\x00')
  for i = 0; i < quads.length(); i = i + 1 {
    let q = quads[i]
    let off = i * stride
    buf.unsafe_write_uint32_le(off + 0, q.rect.x.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 4, q.rect.y.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 8, q.rect.w.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 12, q.rect.h.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 16, q.corners.tl.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 20, q.corners.tr.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 24, q.corners.br.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 28, q.corners.bl.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 32, q.fill.to_uint())
    buf.unsafe_write_uint32_le(off + 36, q.border.to_uint())
    buf.unsafe_write_uint32_le(off + 40, q.border_width.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 44, q.shadow_blur.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 48, q.shadow.to_uint())
    buf.unsafe_write_uint32_le(
      off + 52,
      q.shadow_offset_y.reinterpret_as_uint(),
    )
    buf.unsafe_write_uint32_le(off + 56, 0U)
    buf.unsafe_write_uint32_le(off + 60, 0U)
  }
  buf
}

///|
pub fn render_offscreen_full(
  width : Int32,
  height : Int32,
  quad_bytes : FixedArray[Byte],
  text : String,
  text_x : Float,
  text_y : Float,
  font_size_px : Float,
  text_color : @nb.Color,
) -> Int32 raise ProbeError {
  guard width > 0 && height > 0 else { raise InvalidDimensions(width, height) }
  let glyphs = nb_render_offscreen_full(
    width,
    height,
    quad_bytes,
    quad_bytes.length(),
    text,
    text.length(),
    text_x,
    text_y,
    font_size_px,
    text_color.to_uint(),
  )
  guard glyphs >= 0 else { raise RenderFailed("offscreen full render failed") }
  glyphs
}

///|
pub fn render_offscreen_dirty_quads(
  quad_bytes : FixedArray[Byte],
  sx : Int32,
  sy : Int32,
  sw : Int32,
  sh : Int32,
) -> Unit raise ProbeError {
  guard sw > 0 && sh > 0 else { raise InvalidScissor(sx, sy, sw, sh) }
  let ok = nb_render_offscreen_dirty_quads(
    quad_bytes,
    quad_bytes.length(),
    sx,
    sy,
    sw,
    sh,
  )
  guard ok != 0 else { raise RenderFailed("offscreen dirty render failed") }
}

///|
pub fn read_offscreen_pixel(x : Int32, y : Int32) -> @nb.Color {
  @nb.Color(nb_read_offscreen_pixel_rgba(x, y))
}

///|
pub fn save_offscreen_png(path_utf8 : Bytes) -> Unit raise ProbeError {
  guard path_utf8.length() > 0 else { raise SavePngFailed }
  guard nb_save_offscreen_png(path_utf8, path_utf8.length()) != 0 else {
    raise SavePngFailed
  }
}

///|
pub fn run_window_probe(
  width_pt : Int32,
  height_pt : Int32,
  auto_close_ms : Int32,
) -> Unit raise ProbeError {
  guard width_pt > 0 && height_pt > 0 else {
    raise InvalidDimensions(width_pt, height_pt)
  }
  guard nb_run_window_probe(width_pt, height_pt, auto_close_ms) != 0 else {
    raise WindowProbeFailed
  }
}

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
pub fn has_objc_arc() -> Bool {
  nb_probe_has_arc() != 0
}

///|
pub fn register_probe_cb(
  cb : FuncRef[(Int32, Double, Double) -> Int32],
) -> Int32 {
  nb_probe_register_cb(cb)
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
pub fn measure_utf16_text(text : String, font_size : Double) -> (Int32, Double) {
  let out = FixedArray::make(1, 0.0)
  let glyphs = nb_probe_measure_utf16_text(text, text.length(), font_size, out)
  (glyphs, out[0])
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
pub(all) struct UberQuad {
  x : Float
  y : Float
  w : Float
  h : Float
  r_tl : Float
  r_tr : Float
  r_br : Float
  r_bl : Float
  fill_rgba : UInt32
  border_rgba : UInt32
  border_width : Float
  shadow_blur : Float
  shadow_rgba : UInt32
  shadow_offset_y : Float
}

///|
pub fn pack_rgba(r : Int32, g : Int32, b : Int32, a : Int32) -> UInt32 {
  (r & 0xFF).reinterpret_as_uint() |
  ((g & 0xFF).reinterpret_as_uint() << 8) |
  ((b & 0xFF).reinterpret_as_uint() << 16) |
  ((a & 0xFF).reinterpret_as_uint() << 24)
}

///|
pub fn encode_quads(quads : Array[UberQuad]) -> FixedArray[Byte] {
  let stride = 64
  let buf = FixedArray::make(quads.length() * stride, b'\x00')
  for i = 0; i < quads.length(); i = i + 1 {
    let q = quads[i]
    let off = i * stride
    buf.unsafe_write_uint32_le(off + 0, q.x.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 4, q.y.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 8, q.w.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 12, q.h.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 16, q.r_tl.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 20, q.r_tr.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 24, q.r_br.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 28, q.r_bl.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 32, q.fill_rgba)
    buf.unsafe_write_uint32_le(off + 36, q.border_rgba)
    buf.unsafe_write_uint32_le(off + 40, q.border_width.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 44, q.shadow_blur.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 48, q.shadow_rgba)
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
  text_rgba : UInt32,
) -> Int32 {
  nb_render_offscreen_full(
    width,
    height,
    quad_bytes,
    quad_bytes.length(),
    text,
    text.length(),
    text_x,
    text_y,
    font_size_px,
    text_rgba,
  )
}

///|
pub fn render_offscreen_dirty_quads(
  quad_bytes : FixedArray[Byte],
  sx : Int32,
  sy : Int32,
  sw : Int32,
  sh : Int32,
) -> Bool {
  nb_render_offscreen_dirty_quads(
    quad_bytes,
    quad_bytes.length(),
    sx,
    sy,
    sw,
    sh,
  ) !=
  0
}

///|
pub fn read_offscreen_pixel_rgba(x : Int32, y : Int32) -> UInt32 {
  nb_read_offscreen_pixel_rgba(x, y)
}

///|
pub fn save_offscreen_png(path_utf8 : Bytes) -> Bool {
  nb_save_offscreen_png(path_utf8, path_utf8.length()) != 0
}

///|
pub fn run_window_probe(
  width_pt : Int32,
  height_pt : Int32,
  auto_close_ms : Int32,
) -> Bool {
  nb_run_window_probe(width_pt, height_pt, auto_close_ms) != 0
}

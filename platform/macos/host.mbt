///|
extern "C" fn nb_host_arc() -> Int32 = "nb_host_arc"

///|
extern "C" fn nb_host_app_create() -> Int64 = "nb_host_app_create"

///|
extern "C" fn nb_host_app_destroy(app_handle : Int64) = "nb_host_app_destroy"

///|
extern "C" fn nb_host_app_metal_available(app_handle : Int64) -> Int32 = "nb_host_app_metal_available"

///|
extern "C" fn nb_host_app_gpu_is_uma(app_handle : Int64) -> Int32 = "nb_host_app_gpu_is_uma"

///|
extern "C" fn nb_host_app_font_epoch(app_handle : Int64) -> UInt32 = "nb_host_app_font_epoch"

///|
extern "C" fn nb_host_app_bump_font_epoch(app_handle : Int64) -> UInt32 = "nb_host_app_bump_font_epoch"

///|
#borrow(text, out_meta, out_size)
extern "C" fn nb_host_shape_paragraph(
  app_handle : Int64,
  text : String,
  utf16_len : Int32,
  font_size_pt : Float,
  max_w_pt : Float,
  out_meta : FixedArray[UInt32],
  out_size : FixedArray[Float],
) -> UInt32 = "nb_host_shape_paragraph"

///|
#borrow(out_ints, out_floats)
extern "C" fn nb_host_shape_read_lines(
  app_handle : Int64,
  shape_id : UInt32,
  out_ints : FixedArray[Int32],
  out_floats : FixedArray[Float],
  capacity : Int32,
) -> Int32 = "nb_host_shape_read_lines"

///|
extern "C" fn nb_host_release_shape(app_handle : Int64, shape_id : UInt32) = "nb_host_release_shape"

///|
extern "C" fn nb_host_offscreen_create(
  app_handle : Int64,
  width_px : Int32,
  height_px : Int32,
) -> Int64 = "nb_host_offscreen_create"

///|
extern "C" fn nb_host_offscreen_destroy(target_handle : Int64) = "nb_host_offscreen_destroy"

///|
#borrow(packet_bytes)
extern "C" fn nb_host_offscreen_submit(
  target_handle : Int64,
  packet_bytes : FixedArray[Byte],
  packet_len : Int32,
) -> Int32 = "nb_host_offscreen_submit"

///|
extern "C" fn nb_host_offscreen_read_pixel(
  target_handle : Int64,
  x_px : Int32,
  y_px : Int32,
) -> UInt32 = "nb_host_offscreen_read_pixel"

///|
#borrow(path_utf8)
extern "C" fn nb_host_offscreen_save_png(
  target_handle : Int64,
  path_utf8 : Bytes,
  path_len : Int32,
) -> Int32 = "nb_host_offscreen_save_png"

///|
#derive(Eq, Debug)
pub suberror HostError {
  ArcDisabled
  AppInitFailed
  TargetInitFailed
  SavePngFailed
}

///|
/// Opaque handle to a macOS host `AppContext` (zero global singleton).
pub struct AppContext {
  priv mut handle : Int64
}

///|
/// Returns `true` iff `libnb_host_macos.a` was compiled with `-fobjc-arc`.
pub fn host_arc_enabled() -> Bool {
  nb_host_arc() == 1
}

///|
pub fn AppContext::new() -> AppContext raise HostError {
  guard nb_host_arc() == 1 else { raise ArcDisabled }
  let handle = nb_host_app_create()
  guard handle != 0L else { raise AppInitFailed }
  { handle, }
}

///|
pub fn AppContext::is_alive(self : AppContext) -> Bool {
  self.handle != 0L
}

///|
pub fn AppContext::metal_available(self : AppContext) -> Bool {
  if self.handle == 0L {
    false
  } else {
    nb_host_app_metal_available(self.handle) != 0
  }
}

///|
pub fn AppContext::gpu_is_uma(self : AppContext) -> Bool {
  if self.handle == 0L {
    false
  } else {
    nb_host_app_gpu_is_uma(self.handle) != 0
  }
}

///|
pub fn AppContext::font_epoch(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_font_epoch(self.handle)
  }
}

///|
pub fn AppContext::bump_font_epoch(self : AppContext) -> UInt32 {
  if self.handle == 0L {
    0U
  } else {
    nb_host_app_bump_font_epoch(self.handle)
  }
}

///|
pub fn AppContext::destroy(self : AppContext) -> Unit {
  if self.handle != 0L {
    nb_host_app_destroy(self.handle)
    self.handle = 0L
  }
}

///|
/// CoreText scale-independent logical `pt` implementation of `@engine.TextLayoutPort`.
pub struct MacosTextShaper {
  priv app : AppContext
}

///|
pub fn MacosTextShaper::new(app : AppContext) -> MacosTextShaper {
  { app, }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn font_epoch(self) {
  self.app.font_epoch()
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  if self.app.handle == 0L {
    return {
      shape_id: 0U,
      font_epoch: 0U,
      width_pt: 0.0,
      height_pt: 0.0,
      lines: [],
    }
  }
  let out_meta : FixedArray[UInt32] = FixedArray::make(4, 0U)
  let out_size : FixedArray[Float] = FixedArray::make(2, 0.0)
  let sid = nb_host_shape_paragraph(
    self.app.handle,
    text,
    text.length(),
    font_size_pt,
    max_w_pt,
    out_meta,
    out_size,
  )
  let epoch = out_meta[1]
  let line_count = out_meta[2].reinterpret_as_int()
  let lines : Array[@engine.ShapedLine] = []
  if sid != 0U && line_count > 0 {
    let out_ints : FixedArray[Int32] = FixedArray::make(line_count * 2, 0)
    let out_floats : FixedArray[Float] = FixedArray::make(line_count * 9, 0.0)
    let written = nb_host_shape_read_lines(
      self.app.handle,
      sid,
      out_ints,
      out_floats,
      line_count,
    )
    for i = 0; i < written; i = i + 1 {
      lines.push({
        utf16_start: out_ints[i * 2 + 0],
        utf16_len: out_ints[i * 2 + 1],
        width_pt: out_floats[i * 9 + 0],
        ascent_pt: out_floats[i * 9 + 1],
        descent_pt: out_floats[i * 9 + 2],
        leading_pt: out_floats[i * 9 + 3],
        baseline_y_pt: out_floats[i * 9 + 4],
        ink_left_pt: out_floats[i * 9 + 5],
        ink_top_pt: out_floats[i * 9 + 6],
        ink_right_pt: out_floats[i * 9 + 7],
        ink_bottom_pt: out_floats[i * 9 + 8],
      })
    }
  }
  {
    shape_id: sid,
    font_epoch: epoch,
    width_pt: out_size[0],
    height_pt: out_size[1],
    lines,
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn release_shape(
  self,
  shape_id,
) {
  if self.app.handle != 0L && shape_id != 0U {
    nb_host_release_shape(self.app.handle, shape_id)
  }
}

///|
/// Offscreen Metal `BGRA8Unorm_sRGB` render target for NBFP v1 verification and `--snap`.
pub struct OffscreenTarget {
  priv mut handle : Int64
}

///|
pub fn OffscreenTarget::new(
  app : AppContext,
  width_px : Int32,
  height_px : Int32,
) -> OffscreenTarget raise HostError {
  guard app.handle != 0L && width_px > 0 && height_px > 0 else {
    raise TargetInitFailed
  }
  let handle = nb_host_offscreen_create(app.handle, width_px, height_px)
  guard handle != 0L else { raise TargetInitFailed }
  { handle, }
}

///|
pub fn OffscreenTarget::submit_packet(
  self : OffscreenTarget,
  packet_bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  if self.handle == 0L {
    return Retry
  }
  match
    nb_host_offscreen_submit(self.handle, packet_bytes, packet_bytes.length()) {
    0 => Accepted
    2 => NeedFull
    3 => NeedReshape
    _ => Retry
  }
}

///|
pub fn OffscreenTarget::read_pixel(
  self : OffscreenTarget,
  x_px : Int32,
  y_px : Int32,
) -> @nb.Color {
  if self.handle == 0L {
    @nb.Color::transparent()
  } else {
    @nb.Color(nb_host_offscreen_read_pixel(self.handle, x_px, y_px))
  }
}

///|
pub fn OffscreenTarget::save_png(
  self : OffscreenTarget,
  path_utf8 : Bytes,
) -> Unit raise HostError {
  guard self.handle != 0L && path_utf8.length() > 0 else { raise SavePngFailed }
  guard nb_host_offscreen_save_png(self.handle, path_utf8, path_utf8.length()) !=
    0 else {
    raise SavePngFailed
  }
}

///|
pub fn OffscreenTarget::destroy(self : OffscreenTarget) -> Unit {
  if self.handle != 0L {
    nb_host_offscreen_destroy(self.handle)
    self.handle = 0L
  }
}

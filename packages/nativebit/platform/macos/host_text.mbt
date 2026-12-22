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
#borrow(text, spans, out_meta, out_size)
extern "C" fn nb_host_shape_code(
  app_handle : Int64,
  text : String,
  utf16_len : Int32,
  font_size_pt : Float,
  max_w_pt : Float,
  spans : FixedArray[UInt32],
  span_count : Int32,
  out_meta : FixedArray[UInt32],
  out_size : FixedArray[Float],
) -> UInt32 = "nb_host_shape_code"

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
extern "C" fn nb_host_release_shape_epoch(
  domain_or_app_handle : Int64,
  shape_id : UInt32,
  expected_font_epoch : UInt32,
) = "nb_host_release_shape_epoch"

///|
#borrow(out_x_pt)
extern "C" fn nb_host_shape_caret_x(
  app_handle : Int64,
  shape_id : UInt32,
  line_idx : Int32,
  abs_utf16 : Int32,
  out_x_pt : FixedArray[Float],
) -> Int32 = "nb_host_shape_caret_x"

///|
#borrow(out_utf16)
extern "C" fn nb_host_shape_utf16_for_x(
  app_handle : Int64,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
  out_utf16 : FixedArray[Int32],
) -> Int32 = "nb_host_shape_utf16_for_x"

///|
#borrow(out_utf16)
extern "C" fn nb_host_shape_glyph_utf16_for_x(
  app_handle : Int64,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
  out_utf16 : FixedArray[Int32],
) -> Int32 = "nb_host_shape_glyph_utf16_for_x"

///|
/// CoreText scale-independent logical `pt` implementation of `@engine.TextLayoutPort`.
/// Reuses internal FFI scratch buffers across `shape_paragraph` calls to avoid per-shape allocations.
pub struct MacosTextShaper {
  priv app : AppContext
  priv win : NativeWindow?
  priv mut last_font_epoch : UInt32
  priv meta_buf : FixedArray[UInt32]
  priv size_buf : FixedArray[Float]
  priv mut ints_buf : FixedArray[Int32]
  priv mut floats_buf : FixedArray[Float]
  priv mut spans_buf : FixedArray[UInt32]
  priv caret_x_buf : FixedArray[Float]
  priv utf16_idx_buf : FixedArray[Int32]
}

///|
pub fn MacosTextShaper::new(app : AppContext) -> MacosTextShaper {
  {
    app,
    win: None,
    last_font_epoch: 0U,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    spans_buf: FixedArray::make(0, 0U),
    caret_x_buf: FixedArray::make(1, 0.0),
    utf16_idx_buf: FixedArray::make(1, 0),
  }
}

///|
/// Create a `MacosTextShaper` bound to a window's isolated `NbResourceDomain` (e.g. Inspector panel).
/// Resolves the live window on every call and safely returns unavailable after `win.destroy()` or `app.destroy()`.
pub fn MacosTextShaper::for_window(
  app : AppContext,
  win : NativeWindow,
) -> MacosTextShaper {
  {
    app,
    win: Some(win),
    last_font_epoch: 0U,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    spans_buf: FixedArray::make(0, 0U),
    caret_x_buf: FixedArray::make(1, 0.0),
    utf16_idx_buf: FixedArray::make(1, 0),
  }
}

///|
fn MacosTextShaper::target_handle(self : MacosTextShaper) -> Int64 {
  if self.app.handle == 0L {
    return 0L
  }
  match self.win {
    Some(w) => w.resource_domain_handle()
    None => self.app.handle
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn font_epoch(self) {
  let h = self.target_handle()
  if h == 0L {
    0U
  } else {
    let ep = nb_host_app_font_epoch(h)
    if ep != 0U {
      self.last_font_epoch = ep
    }
    ep
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  let h = self.target_handle()
  if h == 0L {
    return {
      shape_id: 0U,
      font_epoch: 0U,
      width_pt: 0.0,
      height_pt: 0.0,
      lines: [],
    }
  }
  let sid = nb_host_shape_paragraph(
    h,
    text,
    text.length(),
    font_size_pt,
    max_w_pt,
    self.meta_buf,
    self.size_buf,
  )
  self.read_shaped(h, sid)
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn shape_code(
  self,
  text,
  font_size_pt,
  max_w_pt,
  spans,
) {
  let h = self.target_handle()
  if h == 0L {
    return {
      shape_id: 0U,
      font_epoch: 0U,
      width_pt: 0.0,
      height_pt: 0.0,
      lines: [],
    }
  }
  let need = spans.length() * 3
  if self.spans_buf.length() < need {
    self.spans_buf = FixedArray::make(need, 0U)
  }
  for i, span in spans {
    self.spans_buf[i * 3] = span.start.reinterpret_as_uint()
    self.spans_buf[i * 3 + 1] = span.end.reinterpret_as_uint()
    self.spans_buf[i * 3 + 2] = span.color.to_uint()
  }
  let sid = nb_host_shape_code(
    h,
    text,
    text.length(),
    font_size_pt,
    max_w_pt,
    self.spans_buf,
    spans.length(),
    self.meta_buf,
    self.size_buf,
  )
  self.read_shaped(h, sid)
}

///|
/// Collect the metadata and lines written by the last host shaping call.
fn MacosTextShaper::read_shaped(
  self : MacosTextShaper,
  h : Int64,
  sid : UInt32,
) -> @engine.ShapedParagraph {
  let epoch = self.meta_buf[1]
  if sid != 0U && epoch != 0U {
    self.last_font_epoch = epoch
  }
  let line_count = self.meta_buf[2].reinterpret_as_int()
  let lines : Array[@engine.ShapedLine] = Array(
    capacity=if line_count > 0 { line_count } else { 0 },
  )
  if sid != 0U && line_count > 0 {
    let need_ints = line_count * 2
    if self.ints_buf.length() < need_ints {
      self.ints_buf = FixedArray::make(need_ints, 0)
    }
    let need_floats = line_count * 9
    if self.floats_buf.length() < need_floats {
      self.floats_buf = FixedArray::make(need_floats, 0.0)
    }
    let written = nb_host_shape_read_lines(
      h,
      sid,
      self.ints_buf,
      self.floats_buf,
      line_count,
    )
    for i = 0; i < written; i = i + 1 {
      let ioff = i * 2
      let foff = i * 9
      lines.push({
        utf16_start: self.ints_buf[ioff],
        utf16_len: self.ints_buf[ioff + 1],
        width_pt: self.floats_buf[foff],
        ascent_pt: self.floats_buf[foff + 1],
        descent_pt: self.floats_buf[foff + 2],
        leading_pt: self.floats_buf[foff + 3],
        baseline_y_pt: self.floats_buf[foff + 4],
        ink_left_pt: self.floats_buf[foff + 5],
        ink_top_pt: self.floats_buf[foff + 6],
        ink_right_pt: self.floats_buf[foff + 7],
        ink_bottom_pt: self.floats_buf[foff + 8],
      })
    }
  }
  {
    shape_id: sid,
    font_epoch: epoch,
    width_pt: self.size_buf[0],
    height_pt: self.size_buf[1],
    lines,
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn release_shape(
  self,
  shape_id,
) {
  let h = self.target_handle()
  if h != 0L && shape_id != 0U {
    nb_host_release_shape_epoch(h, shape_id, self.last_font_epoch)
  }
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  self.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
pub impl @engine.TextLayoutPort for MacosTextShaper with fn glyph_utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.glyph_utf16_for_x(shape_id, line_idx, x_pt)
}

///|
/// Query logical-`pt` horizontal caret offset for paragraph-absolute `abs_utf16` on `line_idx`.
/// Returns `None` on stale `shape_id`, `font_epoch` mismatch, or out-of-range indices.
pub fn MacosTextShaper::caret_x_for_utf16(
  self : MacosTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  abs_utf16 : Int32,
) -> Float? {
  let h = self.target_handle()
  if h == 0L || shape_id == 0U {
    return None
  }
  if nb_host_shape_caret_x(h, shape_id, line_idx, abs_utf16, self.caret_x_buf) !=
    0 {
    Some(self.caret_x_buf[0])
  } else {
    None
  }
}

///|
/// Query paragraph-absolute UTF-16 offset nearest to horizontal `x_pt` on `line_idx`.
/// Returns `None` on stale `shape_id`, `font_epoch` mismatch, or out-of-range `line_idx`.
pub fn MacosTextShaper::utf16_for_x(
  self : MacosTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  let h = self.target_handle()
  if h == 0L || shape_id == 0U {
    return None
  }
  if nb_host_shape_utf16_for_x(h, shape_id, line_idx, x_pt, self.utf16_idx_buf) !=
    0 {
    Some(self.utf16_idx_buf[0])
  } else {
    None
  }
}

///|
/// Query paragraph-absolute UTF-16 offset of the visual glyph/cluster directly under `x_pt`
/// on `line_idx` using CoreText `CTRun` positions and advances (exact for LTR, RTL, and BiDi).
pub fn MacosTextShaper::glyph_utf16_for_x(
  self : MacosTextShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  let h = self.target_handle()
  if h == 0L || shape_id == 0U {
    return None
  }
  if nb_host_shape_glyph_utf16_for_x(
      h,
      shape_id,
      line_idx,
      x_pt,
      self.utf16_idx_buf,
    ) !=
    0 {
    Some(self.utf16_idx_buf[0])
  } else {
    None
  }
}

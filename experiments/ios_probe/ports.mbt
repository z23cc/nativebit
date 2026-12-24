///|
/// iOS-P1 probe text/icon ports over the Apple-shared C ABI (`platform/apple/native/`,
/// `docs/phase4-spec.md` §2.3 & §4.2). Same contract as the macOS host shaper, so the packet's
/// `shape_id`/`icon_id` values resolve in the Metal atlases of the very app handle passed in.
extern "C" fn nb_host_app_font_epoch(app_handle : Int64) -> UInt32 = "nb_host_app_font_epoch"

///|
extern "C" fn nb_host_app_icon_epoch(app_handle : Int64) -> UInt32 = "nb_host_app_icon_epoch"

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
extern "C" fn nb_host_release_shape_epoch(
  app_handle : Int64,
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
#borrow(name_utf8, out_size_pt2, out_epoch)
extern "C" fn nb_host_register_sf_symbol(
  app_handle : Int64,
  name_utf8 : Bytes,
  name_len : Int32,
  point_size : Float,
  weight : Int32,
  out_size_pt2 : FixedArray[Float],
  out_epoch : FixedArray[UInt32],
) -> UInt32 = "nb_host_register_sf_symbol"

///|
extern "C" fn nb_host_release_icon(
  app_handle : Int64,
  icon_id : UInt32,
  expected_epoch : UInt32,
) = "nb_host_release_icon"

///|
priv struct IosTextShaper {
  app : Int64
  mut last_font_epoch : UInt32
  meta_buf : FixedArray[UInt32]
  size_buf : FixedArray[Float]
  mut ints_buf : FixedArray[Int32]
  mut floats_buf : FixedArray[Float]
  caret_x_buf : FixedArray[Float]
  utf16_idx_buf : FixedArray[Int32]
  mut shaped : Int32
}

///|
fn IosTextShaper::new(app : Int64) -> IosTextShaper {
  {
    app,
    last_font_epoch: 0U,
    meta_buf: FixedArray::make(4, 0U),
    size_buf: FixedArray::make(2, 0.0),
    ints_buf: FixedArray::make(16, 0),
    floats_buf: FixedArray::make(72, 0.0),
    caret_x_buf: FixedArray::make(1, 0.0),
    utf16_idx_buf: FixedArray::make(1, 0),
    shaped: 0,
  }
}

///|
impl @engine.TextLayoutPort for IosTextShaper with fn font_epoch(self) {
  let ep = nb_host_app_font_epoch(self.app)
  if ep != 0U {
    self.last_font_epoch = ep
  }
  ep
}

///|
impl @engine.TextLayoutPort for IosTextShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  let sid = nb_host_shape_paragraph(
    self.app,
    text,
    text.length(),
    font_size_pt,
    max_w_pt,
    self.meta_buf,
    self.size_buf,
  )
  let epoch = self.meta_buf[1]
  if sid != 0U && epoch != 0U {
    self.last_font_epoch = epoch
    self.shaped = self.shaped + 1
  }
  let line_count = self.meta_buf[2].reinterpret_as_int()
  let lines : Array[@engine.ShapedLine] = []
  if sid != 0U && line_count > 0 {
    if self.ints_buf.length() < line_count * 3 {
      self.ints_buf = FixedArray::make(line_count * 3, 0)
    }
    if self.floats_buf.length() < line_count * 9 {
      self.floats_buf = FixedArray::make(line_count * 9, 0.0)
    }
    let written = nb_host_shape_read_lines(
      self.app,
      sid,
      self.ints_buf,
      self.floats_buf,
      line_count,
    )
    for i in 0..<written {
      let io = i * 3
      let fo = i * 9
      lines.push({
        utf16_start: self.ints_buf[io],
        utf16_len: self.ints_buf[io + 1],
        width_pt: self.floats_buf[fo],
        ascent_pt: self.floats_buf[fo + 1],
        descent_pt: self.floats_buf[fo + 2],
        leading_pt: self.floats_buf[fo + 3],
        baseline_y_pt: self.floats_buf[fo + 4],
        ink_left_pt: self.floats_buf[fo + 5],
        ink_top_pt: self.floats_buf[fo + 6],
        ink_right_pt: self.floats_buf[fo + 7],
        ink_bottom_pt: self.floats_buf[fo + 8],
        gap_after_pt: 0,
        x_pt: 0.0,
        y_pt: 0.0,
        cut: @engine.LineCut::from_code(self.ints_buf[io + 2]),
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
impl @engine.TextLayoutPort for IosTextShaper with fn release_shape(
  self,
  shape_id,
) {
  if shape_id != 0U {
    nb_host_release_shape_epoch(self.app, shape_id, self.last_font_epoch)
  }
}

///|
impl @engine.TextLayoutPort for IosTextShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  if nb_host_shape_caret_x(
      self.app,
      shape_id,
      line_idx,
      abs_utf16,
      self.caret_x_buf,
    ) !=
    0 {
    Some(self.caret_x_buf[0])
  } else {
    None
  }
}

///|
impl @engine.TextLayoutPort for IosTextShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  if nb_host_shape_utf16_for_x(
      self.app,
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

///|
impl @engine.TextLayoutPort for IosTextShaper with fn glyph_utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  if nb_host_shape_glyph_utf16_for_x(
      self.app,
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

///|
/// SF Symbols go through `nb_apple_measure_sf_symbol`/`nb_apple_rasterize_sf_symbol_rgba`
/// (UIKit `UIImage systemImageNamed:` on iOS); the workbench registers no `RawR8` icons.
priv struct IosIconPort {
  app : Int64
  size_buf : FixedArray[Float]
  epoch_buf : FixedArray[UInt32]
  mut resolved : Int32
}

///|
fn IosIconPort::new(app : Int64) -> IosIconPort {
  {
    app,
    size_buf: FixedArray::make(2, 0.0),
    epoch_buf: FixedArray::make(1, 0U),
    resolved: 0,
  }
}

///|
impl @engine.IconPort for IosIconPort with fn icon_epoch(self) {
  nb_host_app_icon_epoch(self.app)
}

///|
impl @engine.IconPort for IosIconPort with fn resolve_icon(self, source) {
  match source {
    SfSymbol(name, point_size_pt, weight) => {
      let utf8 = @wb_app.utf8_bytes(name)
      self.epoch_buf[0] = 0U
      let iid = nb_host_register_sf_symbol(
        self.app,
        utf8,
        utf8.length(),
        point_size_pt,
        weight,
        self.size_buf,
        self.epoch_buf,
      )
      if iid == 0U {
        None
      } else {
        self.resolved = self.resolved + 1
        Some({
          icon_id: iid,
          icon_epoch: self.epoch_buf[0],
          width_pt: self.size_buf[0],
          height_pt: self.size_buf[1],
        })
      }
    }
    RawR8(_) => None
  }
}

///|
impl @engine.IconPort for IosIconPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  if icon_id != 0U {
    nb_host_release_icon(self.app, icon_id, expected_epoch)
  }
}

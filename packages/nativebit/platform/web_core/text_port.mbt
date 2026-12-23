///|
fn host_shape_paragraph(
  text : String,
  size : Float,
  max_w : Float,
  epoch : UInt32,
) -> UInt32 = "host" "shape_paragraph"

///|
fn host_shape_styled(
  text : String,
  size : Float,
  max_w : Float,
  epoch : UInt32,
  style_u16 : String,
  reuse : UInt32,
) -> UInt32 = "host" "shape_styled"

///|
fn host_shape_line_spans(
  id : UInt32,
  line : Int32,
  start : Int32,
  end : Int32,
) -> String = "host" "shape_line_spans_u16"

///|
fn host_shape_metrics(id : UInt32) -> String = "host" "shape_read_metrics_u16"

///|
fn host_shape_caret_x(id : UInt32, line : Int32, abs_utf16 : Int32) -> Float = "host" "shape_caret_x"

///|
fn host_shape_utf16_for_x(id : UInt32, line : Int32, x : Float) -> Int32 = "host" "shape_utf16_for_x"

///|
fn host_shape_glyph_utf16_for_x(id : UInt32, line : Int32, x : Float) -> Int32 = "host" "shape_glyph_utf16_for_x"

///|
fn host_release_shape(id : UInt32, expected_epoch : UInt32) -> Unit = "host" "release_shape"

///|
struct WebTextShaper {
  mut epoch : UInt32
  mut accepted_epoch : UInt32
  mut pending_font_bump : Bool
  shape_epochs : Map[UInt32, UInt32]
}

///|
pub fn WebTextShaper::new() -> WebTextShaper {
  {
    epoch: 1U,
    accepted_epoch: 1U,
    pending_font_bump: false,
    shape_epochs: Map([]),
  }
}

///|
pub fn WebTextShaper::current_font_epoch(self : WebTextShaper) -> UInt32 {
  self.epoch
}

///|
pub fn WebTextShaper::font_ready(self : WebTextShaper) -> Unit {
  self.pending_font_bump = true
}

///|
pub fn WebTextShaper::needs_font_bump(
  self : WebTextShaper,
  marked : Bool,
) -> Bool {
  self.pending_font_bump && !marked
}

///|
pub fn WebTextShaper::apply_pending_font_bump(
  self : WebTextShaper,
  marked : Bool,
) -> Bool {
  if !self.needs_font_bump(marked) {
    return false
  }
  self.pending_font_bump = false
  self.epoch = self.epoch + 1U
  true
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn font_epoch(self) {
  self.epoch
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn shape_paragraph(
  self,
  text,
  size,
  max_w,
) {
  let epoch = self.epoch
  let id = host_shape_paragraph(text, size, max_w, epoch)
  self.shape_epochs[id] = epoch
  decode_shape_metrics(host_shape_metrics(id), id, epoch)
}

///|
fn pack_words(words : Array[UInt32]) -> String {
  let units : FixedArray[UInt16] = FixedArray::make(words.length() * 2, 0)
  for i, word in words {
    units[i * 2] = word.to_uint16()
    units[i * 2 + 1] = (word >> 16).to_uint16()
  }
  raw_utf16(units)
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn shape_styled(
  self,
  req,
) {
  let epoch = self.epoch
  let id = host_shape_styled(
    req.text,
    req.font_size_pt,
    req.max_w_pt,
    epoch,
    pack_words(req.packed()),
    req.reuse,
  )
  self.shape_epochs[id] = epoch
  decode_shape_metrics(host_shape_metrics(id), id, epoch)
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn line_spans(_, q) {
  let s = host_shape_line_spans(q.shape_id, q.line, q.start, q.end)
  Array::makei(s.length() / 4, i => {
    (packed_f32(s, i * 8), packed_f32(s, i * 8 + 4))
  })
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn release_shape(
  self,
  id,
) {
  if self.shape_epochs.get(id) is Some(epoch) {
    self.shape_epochs.remove(id)
    host_release_shape(id, epoch)
  }
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn caret_x_for_utf16(
  _,
  id,
  line,
  abs_utf16,
) {
  let x = host_shape_caret_x(id, line, abs_utf16)
  if x.is_nan() {
    None
  } else {
    Some(x)
  }
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn utf16_for_x(
  _,
  id,
  line,
  x,
) {
  let offset = host_shape_utf16_for_x(id, line, x)
  if offset < 0 {
    None
  } else {
    Some(offset)
  }
}

///|
pub impl @engine.TextLayoutPort for WebTextShaper with fn glyph_utf16_for_x(
  _,
  id,
  line,
  x,
) {
  let offset = host_shape_glyph_utf16_for_x(id, line, x)
  if offset < 0 {
    None
  } else {
    Some(offset)
  }
}

///|
pub fn WebTextShaper::request_reshape(self : WebTextShaper) -> Unit {
  self.epoch = self.epoch + 1U
}

///|
pub fn WebTextShaper::retire_old_shapes(self : WebTextShaper) -> Unit {
  if self.accepted_epoch == self.epoch {
    return
  }
  self.accepted_epoch = self.epoch
  let retired = []
  for id, epoch in self.shape_epochs {
    if epoch != self.epoch {
      retired.push(id)
    }
  }
  for id in retired {
    @engine.TextLayoutPort::release_shape(self, id)
  }
}

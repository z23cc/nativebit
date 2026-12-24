///|
priv struct CanvasPort {
  mut epoch : UInt32
}

///|
fn canvas_shape(text : String, size : Float, epoch : UInt32) -> UInt32 = "host" "shape"

///|
fn canvas_metric(id : UInt32, metric : Int32) -> Float = "host" "metric"

///|
fn canvas_release(id : UInt32) -> Unit = "host" "release"

///|
fn canvas_caret(id : UInt32, offset : Int32) -> Float = "host" "caret"

///|
fn canvas_hit(id : UInt32, x : Float) -> Int32 = "host" "hit"

///|
impl @engine.TextLayoutPort for CanvasPort with fn font_epoch(self) {
  self.epoch
}

///|
impl @engine.TextLayoutPort for CanvasPort with fn shape_paragraph(
  self,
  text,
  size,
  _,
) {
  let id = canvas_shape(text, size, self.epoch)
  let width = canvas_metric(id, 0)
  let ascent = canvas_metric(id, 1)
  let descent = canvas_metric(id, 2)
  {
    shape_id: id,
    font_epoch: self.epoch,
    width_pt: width,
    height_pt: ascent + descent,
    lines: [
      {
        utf16_start: 0,
        utf16_len: text.length(),
        width_pt: width,
        ascent_pt: ascent,
        descent_pt: descent,
        leading_pt: 0.0,
        baseline_y_pt: ascent,
        ink_left_pt: -canvas_metric(id, 3),
        ink_top_pt: -canvas_metric(id, 4),
        ink_right_pt: canvas_metric(id, 5),
        ink_bottom_pt: canvas_metric(id, 6),
        gap_after_pt: 0,
        x_pt: 0.0,
        y_pt: 0.0,
        cut: Whole,
      },
    ],
  }
}

///|
impl @engine.TextLayoutPort for CanvasPort with fn release_shape(_, id) {
  canvas_release(id)
}

///|
impl @engine.TextLayoutPort for CanvasPort with fn caret_x_for_utf16(
  _,
  id,
  line,
  offset,
) {
  guard line == 0 else { return None }
  let x = canvas_caret(id, offset)
  if x.is_nan() {
    None
  } else {
    Some(x)
  }
}

///|
impl @engine.TextLayoutPort for CanvasPort with fn utf16_for_x(_, id, line, x) {
  guard line == 0 else { return None }
  let offset = canvas_hit(id, x)
  if offset < 0 {
    None
  } else {
    Some(offset)
  }
}

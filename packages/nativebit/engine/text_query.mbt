///|
/// Questions about the text a node shows: where a point falls in it, and where a range of it is.
///
/// Points and rects are logical pt in the viewport, with scroll offsets applied and layer
/// animations left out. Answers come from the last layout, so a node whose text changed since then
/// has none until it is laid out again. A `TextInput` answers for the text inside it.

///|
/// The slot that holds the text of `id`, its lines and the viewport position of its first one.
fn Scene::laid_out_text(
  self : Scene,
  id : StableId,
) -> (Int32, ShapedParagraph, Float, Float)? {
  guard self.is_valid(id) else { return None }
  let inner = self.text_slot[id.idx]
  let slot = if inner >= 0 { inner } else { id.idx }
  guard self.shaped[slot] is Some(sp) &&
    sp.font_epoch == self.font_epoch &&
    self.shaped_text[slot] == self.texts[slot] else {
    return None
  }
  let (x, y, _) = self.text_viewport_origin_and_clip(slot, 0.0, 0.0)
  Some((slot, sp, Float::from_double(x), Float::from_double(y)))
}

///|
/// Does `id` hide some of its text behind `max_lines` or an ellipsis? Its accessible text stays
/// complete.
pub fn Scene::is_text_truncated(self : Scene, id : StableId) -> Bool {
  guard self.laid_out_text(id) is Some((slot, sp, _, _)) else { return false }
  let text = self.texts[slot]
  for li in 0..<sp.lines.length() {
    if line_hides_text(sp.lines, li, text) {
      return true
    }
  }
  false
}

///|
/// The UTF-16 offset of the caret position nearest to `(x_pt, y_pt)`. A point outside the text
/// takes the nearest line and its nearest end. Text behind an ellipsis is never the answer.
pub fn[T : TextLayoutPort] Scene::text_position_at(
  self : Scene,
  shaper : T,
  id : StableId,
  x_pt : Float,
  y_pt : Float,
) -> Int32? {
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) else { return None }
  let hit = hit_test_visual_text(
    shaper,
    self.texts[slot],
    sp,
    self.text_styles[slot].font_size_pt,
    x_pt - x,
    y_pt - y,
  )
  hit.map(p => p.0)
}

///|
/// The word around offset `pos`, as Option+Arrow splits words, or the visual line that holds `pos`
/// with `line=true`. The end is exclusive.
pub fn Scene::text_range_at(
  self : Scene,
  id : StableId,
  pos : Int32,
  line~ : Bool = false,
) -> (Int32, Int32)? {
  guard self.laid_out_text(id) is Some((slot, sp, _, _)) else { return None }
  let text = self.texts[slot]
  if !line {
    return Some(word_range_at(text, pos))
  }
  let lines = editable_visual_lines(
    text,
    sp,
    self.text_styles[slot].font_size_pt,
  )
  let (li, _) = resolve_caret_visual_line(lines, pos, Downstream)
  let ln = lines[li]
  Some((ln.utf16_start, ln.utf16_start + ln.utf16_len))
}

///|
/// The rects that cover `[start, end)`: top to bottom, and left to right on a line, which has
/// several where text of both directions meets. Each is as tall as its line. The `…` of a cut line
/// belongs to the last character before it, and hidden text has no rect.
pub fn[T : TextLayoutPort] Scene::text_range_rects(
  self : Scene,
  shaper : T,
  id : StableId,
  start : Int32,
  end : Int32,
) -> Array[@nb.Rect] {
  let out : Array[@nb.Rect] = []
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) else { return out }
  let text = self.texts[slot]
  let lo = align_utf16_down(text, start)
  let hi = align_utf16_up(text, end)
  for li in 0..<sp.lines.length() {
    let (top, bottom) = visual_line_band(sp.lines, li)
    let spans = styled_line_spans(
      q => shaper.line_spans(q),
      sp,
      li,
      text,
      lo,
      hi,
    )
    for span in spans {
      out.push(
        @nb.Rect::new(x + span.0, y + top, span.1 - span.0, bottom - top),
      )
    }
  }
  out
}

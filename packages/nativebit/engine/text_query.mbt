///|
/// Questions about the text a node shows: where a point falls in it, and where a range of it is.
///
/// Points and rects are the layout's: logical pt in the viewport, with scroll offsets applied and
/// transforms left out, which `ShownNode::map` brings to the window. Answers come from the last layout, so a node whose text changed since then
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
  self.laid_out_text(id) is Some((_, sp, _, _)) &&
  !sp.lines.all(ln => ln.cut is Whole)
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
  if line {
    return self
      .text_line_at(id, pos, Downstream)
      .map(line => {
        let (start, end, _) = line
        (start, end)
      })
  }
  guard self.laid_out_text(id) is Some((slot, _, _, _)) else { return None }
  Some(word_range_at(self.texts[slot], pos))
}

///|
/// The start and the end of the visual line of a caret, and the side of `pos` that the caret is on:
/// `Upstream` at a soft line end or on the trailing side of a bidi junction.
pub fn Scene::text_line_at(
  self : Scene,
  id : StableId,
  pos : Int32,
  affinity : CaretAffinity,
) -> (Int32, Int32, CaretAffinity)? {
  guard self.laid_out_text(id) is Some((slot, sp, _, _)) else { return None }
  let size = self.text_styles[slot].font_size_pt
  let lines = editable_visual_lines(self.texts[slot], sp, size)
  let (li, side) = resolve_caret_visual_line(lines, pos, affinity)
  let { utf16_start: start, utf16_len: length, .. } = lines[li]
  Some(
    (
      start,
      start + length,
      if pos > start && pos < start + length {
        affinity
      } else {
        side
      },
    ),
  )
}

///|
/// `text_position_at` for an end of a selection. It also says which line a position at a soft wrap
/// is on, and past the end of a cut line it answers the end of what that line hides, before its line
/// break: the hidden text belongs to the `…`, which belongs to the last character before it.
pub fn[T : TextLayoutPort] Scene::text_caret_at(
  self : Scene,
  shaper : T,
  id : StableId,
  x_pt : Float,
  y_pt : Float,
) -> (Int32, CaretAffinity)? {
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) else { return None }
  let text = self.texts[slot]
  let hit = hit_test_visual_text(
    shaper,
    text,
    sp,
    self.text_styles[slot].font_size_pt,
    x_pt - x,
    y_pt - y,
  )
  guard hit is Some((pos, _)) else { return None }
  for li, ln in sp.lines {
    if ln.utf16_start + ln.utf16_len == pos && !(ln.cut is Whole) {
      let next = if li + 1 < sp.lines.length() {
        sp.lines[li + 1].utf16_start
      } else {
        text.length()
      }
      let mut end = pos
      while end < next && text[end] != 0x0A {
        if text[end] == 0x0D && end + 1 < text.length() && text[end + 1] == 0x0A {
          break
        }
        end += 1
      }
      return Some((end, Downstream))
    }
  }
  hit
}

///|
/// The character under `(x_pt, y_pt)`, the nearest one for a point outside the text: what a double
/// click there selects the word of.
pub fn[T : TextLayoutPort] Scene::text_glyph_at(
  self : Scene,
  shaper : T,
  id : StableId,
  x_pt : Float,
  y_pt : Float,
) -> Int32? {
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) else { return None }
  hit_test_glyph_visual_text(
    shaper,
    self.texts[slot],
    sp,
    self.text_styles[slot].font_size_pt,
    x_pt - x,
    y_pt - y,
  )
}

///|
/// The caret that the last accepted frame drew in `id`, where its group starts from, and that group:
/// by the map of the text, for glyphs can keep their size where boxes do not.
pub fn Scene::drawn_caret(self : Scene, id : StableId) -> (NodeMap, @nb.Rect)? {
  guard self.laid_out_text(id) is Some((slot, _, _, _)) &&
    self.text_overlays.get(slot) is Some({ caret_rect: Some(r), .. }) else {
    return None
  }
  let (text, _) = self.text_in(slot, self.accepted_xforms(), @nb.Rect::zero())
  Some((text.group(), text.flat.map_rect(r)))
}

///|
/// Where a caret at offset `pos` stands: a rect without a width, as tall as its line. In hidden
/// text it stands where the line that hides it ends.
pub fn[T : TextLayoutPort] Scene::text_caret_rect(
  self : Scene,
  shaper : T,
  id : StableId,
  pos : Int32,
  affinity~ : CaretAffinity = Downstream,
) -> @nb.Rect? {
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) else { return None }
  let text = self.texts[slot]
  let lines = editable_visual_lines(
    text,
    sp,
    self.text_styles[slot].font_size_pt,
  )
  let (found, _) = resolve_caret_visual_line(lines, pos, affinity)
  let li = if pos < lines[found].utf16_start {
    (found - 1).max(0)
  } else {
    found
  }
  let ln = lines[li]
  let (top, bottom) = visual_line_band(lines, li)
  let at = pos.clamp(min=ln.utf16_start, max=ln.utf16_start + ln.utf16_len)
  guard self.caret_x_in_box(shaper, slot, sp, lines, li, at, affinity)
    is Some(cx) else {
    return None
  }
  Some(@nb.Rect::new(x + cx, y + top, 0.0, bottom - top))
}

///|
/// Draws `[start, end)` of the text of `id` as selected in `color`, until the overlays are cleared
/// (`clear_all_text_overlays`) or the text is laid out again. Only the lines inside the viewport
/// cost anything. A selected line break shows as a short stretch after its line.
pub fn[T : TextLayoutPort] Scene::paint_text_selection(
  self : Scene,
  shaper : T,
  id : StableId,
  start : Int32,
  end : Int32,
  color : @nb.Color,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Unit {
  guard start < end && self.laid_out_text(id) is Some((slot, sp, _, ty)) else {
    return
  }
  let { map, clip, .. } = self.settled(
    slot,
    @nb.Rect::new(0.0, 0.0, viewport_w_pt, viewport_h_pt),
  )
  guard clip.w > 0.0 && clip.h > 0.0 else { return }
  // The lines are where layout put them, and the clip is where the window shows them.
  let flat = map.within(map.group())
  let top = flat.unmap_point(clip.x, clip.y).1 - ty
  let floor = flat.unmap_point(clip.x, clip.y + clip.h).1 - ty
  let text = self.texts[slot]
  let lo = align_utf16_down(text, start)
  let hi = align_utf16_up(text, end)
  let lines = sp.lines
  let newline_w = self.text_styles[slot].font_size_pt * (0.35 : Float)
  let mut first = 0
  let mut last = lines.length()
  while first < last {
    let mid = first + (last - first) / 2
    if visual_line_band(lines, mid).1 <= top {
      first = mid + 1
    } else {
      last = mid
    }
  }
  let quads : Array[OverlayQuad] = []
  for li in first..<lines.length() {
    let (y, bottom) = visual_line_band(lines, li)
    if y >= floor || lines[li].utf16_start >= hi {
      break
    }
    let spans = if lines[li].cut is Whole {
      visual_line_spans(shaper, sp, lines, li, text, lo, hi, newline_w)
    } else {
      styled_line_spans(q => shaper.line_spans(q), sp, li, lo, hi)
    }
    for s in spans {
      quads.push({
        rect: @nb.Rect::new(s.0, y, s.1 - s.0, max_f(1.0, bottom - y)),
        color,
      })
    }
  }
  guard !quads.is_empty() else { return }
  let ov : TextOverlay = {
    shape_id: sp.shape_id,
    font_epoch: sp.font_epoch,
    selection_rects: quads,
    marked_underlines: [],
    caret_rect: None,
    caret_color: color,
  }
  // Find and selection are independent painters on the same text in one frame.
  if self.text_overlays.get(slot) is Some(previous) {
    previous.selection_rects.append(quads)
  } else {
    self.text_overlays[slot] = ov
  }
  self.grow_cull_reach(
    self.text_anchor_inset_pt(slot) + text_overlay_reach_pt(ov),
  )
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
  guard start < end && self.laid_out_text(id) is Some((slot, sp, x, y)) else {
    return out
  }
  let text = self.texts[slot]
  let lo = align_utf16_down(text, start)
  let hi = align_utf16_up(text, end)
  for li in 0..<sp.lines.length() {
    let (top, bottom) = visual_line_band(sp.lines, li)
    for span in styled_line_spans(q => shaper.line_spans(q), sp, li, lo, hi) {
      out.push(
        @nb.Rect::new(x + span.0, y + top, span.1 - span.0, bottom - top),
      )
    }
  }
  out
}

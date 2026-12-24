///|
/// Paint-only code annotations in UTF-16 code units. Squiggles cover [start, end).
/// Secondary takes (anchor, focus), with a downstream caret at focus.
pub(all) enum CodeDecoration {
  Squiggle(Int32, Int32, @nb.Color)
  Secondary(Int32, Int32)
}

///|
/// Append to this frame's fresh text overlays after primary caret reveal.
/// The caller suppresses annotations while the displayed text is composing.
pub fn Scene::apply_code_decorations(
  self : Scene,
  id : StableId,
  items : Array[CodeDecoration],
  viewport_w : Float,
  viewport_h : Float,
  shaper : &TextLayoutPort,
  gutter~ : Bool = true,
) -> Unit {
  guard self.shaped_of(id) is Some(sp) else { return }
  let slot = id.idx
  let (tx, ty, clip) = self.text_viewport_origin_and_clip(
    slot, viewport_w, viewport_h,
  )
  guard clip.w > 0.0 && clip.h > 0.0 else { return }
  let left = Float::from_double(clip.x.to_double() - tx)
  let top = Float::from_double(clip.y.to_double() - ty)
  let text = self.texts[slot]
  let font = @nb.sanitize_float(self.text_styles[slot].font_size_pt)
  let size : Float = if font > 0.0 { font } else { 14.0 }
  let style = TextOverlayStyle::default()
  let ov : TextOverlay = match self.text_overlays.get(slot) {
    Some(ov) if ov.shape_id == sp.shape_id && ov.font_epoch == sp.font_epoch =>
      ov
    _ =>
      {
        shape_id: sp.shape_id,
        font_epoch: sp.font_epoch,
        selection_rects: [],
        marked_underlines: [],
        caret_rect: None,
        caret_color: style.caret_color,
      }
  }
  let lines = if ov.caret_rect is Some(_) &&
    (sp.lines.is_empty() || text.has_suffix("\n")) {
    editable_visual_lines(text, sp, size)
  } else {
    sp.lines
  }
  // Bound both range work and packet growth, even for overlapping diagnostics.
  let mut visits = 4096
  let mut waves = 2048
  let mut remaining = 1024
  for item in items {
    if visits == 0 || remaining == 0 {
      break
    }
    let (start, end, color) = match item {
      Squiggle(a, b, c) => {
        if a >= b || waves == 0 || c.a() == 0 {
          continue
        }
        (a, b, Some(c))
      }
      Secondary(a, b) => {
        if ov.caret_rect is None {
          continue
        }
        (a.min(b), a.max(b), None)
      }
    }
    if align_utf16_down(text, start) != start ||
      align_utf16_down(text, end) != end {
      continue
    }
    // Skip the offscreen prefix and lines preceding this range in one search.
    let mut first = 0
    let mut last = lines.length()
    while first < last {
      let mid = first + (last - first) / 2
      let ln = lines[mid]
      let (_, bottom) = visual_line_band(lines, mid)
      if bottom <= top || ln.utf16_start + ln.utf16_len < start {
        first = mid + 1
      } else {
        last = mid
      }
    }
    guard lines.get(first) is Some(line) &&
      line.utf16_start <= end &&
      line.baseline_y_pt - line.ascent_pt < top + clip.h else {
      continue
    }
    remaining -= 1
    for li in first..<lines.length() {
      let ln = lines[li]
      let lo = ln.utf16_start
      let hi = lo + ln.utf16_len
      let (y, bottom) = visual_line_band(lines, li)
      if lo > end || y >= top + clip.h || visits == 0 {
        break
      }
      visits -= 1
      if color is Some(c) &&
        lo <= start &&
        start <= hi &&
        gutter &&
        self.layouts[slot].pad_l >= 8.0 &&
        (start < hi || !is_soft_wrap_boundary(lines, li)) {
        ov.marked_underlines.push({
          rect: @nb.Rect::new(-6.0, ln.baseline_y_pt - 6.0, 4.0, 4.0),
          color: c,
        })
      }
      if item is Secondary(_, focus) &&
        focus >= lo &&
        (focus < hi || (focus == hi && !is_soft_wrap_boundary(lines, li))) &&
        self.caret_x_in_box(shaper, slot, sp, lines, li, focus) is Some(x) {
        ov.marked_underlines.push({
          rect: @nb.Rect::new(x, y, style.caret_w_pt, max_f(1.0, bottom - y)),
          color: style.caret_color,
        })
      }
      if start == end {
        continue
      }
      let newline_w : Float = if color is Some(_) {
        0.0
      } else {
        size * (0.35 : Float)
      }
      for
        s in visual_line_spans(
          shaper, sp, lines, li, text, start, end, newline_w,
        ) {
        match color {
          None =>
            ov.selection_rects.push({
              rect: @nb.Rect::new(s.0, y, s.1 - s.0, max_f(1.0, bottom - y)),
              color: style.selection_bg,
            })
          Some(color) => {
            let mut x = max_f(left, s.0)
            let right = min_f(left + clip.w, s.1)
            let base = ln.baseline_y_pt +
              (if gutter {
                max_f(0.0, (ln.descent_pt - 2.0) * (0.5 : Float))
              } else {
                min_f(ln.descent_pt, size * (0.23 : Float))
              })
            let mut dy : Float = 0.0
            while x < right && waves > 0 {
              ov.marked_underlines.push({
                rect: @nb.Rect::new(x, base + dy, min_f(2.0, right - x), 1.0),
                color,
              })
              dy = 1.0 - dy
              x += 2.0
              waves -= 1
            }
          }
        }
      }
      if waves == 0 && color is Some(_) {
        break
      }
    }
  }
  self.text_overlays[slot] = ov
  // The shape is unchanged. Only the added quads can grow the reach.
  self.grow_cull_reach(
    self.text_anchor_inset_pt(slot) + text_overlay_reach_pt(ov),
  )
}

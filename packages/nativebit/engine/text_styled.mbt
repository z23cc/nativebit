///|
/// The styled text layout. A `TextFormat` carries it, and the plain text path only sees `None`,
/// so an app without styled text links nothing of this file.
priv struct TextOps {
  equal : (TextFormat, TextFormat) -> Bool
  restyle : (Scene, Int32, TextStyle) -> Unit
  /// What to ask the port for, or `None` when plain shaping gives the same lines.
  request : (Scene, Int32, Float, UInt32) -> StyledText?
  space : (Scene, Int32, ShapedParagraph) -> ShapedParagraph
  // A closure and not the port: a trait object would link all of the port's queries into apps
  // that only lay text out.
  place : (Scene, Int32, Float, (SpanQuery) -> Array[(Float, Float)]) -> Unit
  /// The run backgrounds, or with `true` the lines drawn over the glyphs.
  paint : (
    TextFormat,
    Bool,
    PacketEncoder,
    @nb.Color,
    Double,
    Double,
    Double,
    Float,
    PixelClip,
  ) -> Unit
}

///|
let text_ops : TextOps = {
  equal: same_format,
  restyle: restyle_slot,
  request: styled_request,
  space: space_styled_lines,
  place: place_styled_slot,
  paint: paint_run_quads,
}

///|
/// One styled paragraph for `TextLayoutPort::shape_styled`.
///
/// The port wraps `text` at `max_w_pt` (`< 0` means unconstrained) when `wrap` is true, keeps at
/// most `max_lines()` lines, and with `ellipsis()` ends a line that hides text with `…`: the last
/// allowed line, or without `wrap` every line wider than `max_w_pt`. It cuts at a cluster boundary
/// and drops the blanks before the `…`. A line reports only the text it shows in `utf16_len`,
/// while its `width_pt` includes the `…`. Alignment and line height are not its business.
///
/// `reuse` is `0` or a live shape of the same text, face and size whose colors alone changed. The
/// port may answer with that shape's lines under the new colors, but always under a new id: the
/// caller releases `reuse`, and a frame compares ids to find what to repaint.
pub struct StyledText {
  text : String
  font_size_pt : Float
  max_w_pt : Float
  wrap : Bool
  format : TextFormat
  runs : Array[TextRun]
  reuse : UInt32
}

///|
pub fn StyledText::new(
  text : String,
  style : TextStyle,
  max_w_pt : Float,
  runs~ : Array[TextRun] = [],
  reuse~ : UInt32 = 0U,
) -> StyledText {
  {
    text,
    font_size_pt: style.font_size_pt,
    max_w_pt,
    wrap: style.wrap,
    format: style.format,
    runs: checked_runs(text, runs),
    reuse,
  }
}

///|
/// The face and colors in the form the native hosts read:
///
/// - `[0]` is the paragraph's face (bits 0-1 weight, 2 italic, 3 mono), 4 for "do not wrap" and 5
///   for "ellipsis", and `[1]` is `max_lines`.
/// - Then five words for each run: `start`, `end`, its resolved face with bit 4 set when it has a
///   color, the bits of its size scale as a float, and the color.
///
/// Runs that only paint a background or a line are left out.
pub fn StyledText::packed(self : StyledText) -> Array[UInt32] {
  let base = self.format.bits
  let out = [
    (base & (FaceBits | EllipsisBit)) | (if self.wrap { 0U } else { 0x10U }),
    base >> 8,
  ]
  for run in self.runs {
    let attrs = run.attrs
    if (attrs & (RunShapeMask | RunColorBit)) == 0U {
      continue
    }
    out.push(run.start.reinterpret_as_uint())
    out.push(run.end.reinterpret_as_uint())
    out.push(
      run_face(base, attrs) |
      (if (attrs & RunColorBit) != 0U { 0x10U } else { 0U }),
    )
    out.push(run.scale.reinterpret_as_uint())
    out.push(run.ink.0)
  }
  out
}

///|
fn run_face(base : UInt32, attrs : UInt32) -> UInt32 {
  let set = (attrs >> 4) & FaceBits
  (base & FaceBits & set.lnot()) | (attrs & set)
}

///|
/// A range of one shaped line for `TextLayoutPort::line_spans`.
pub struct SpanQuery {
  shape_id : UInt32
  line : Int32
  start : Int32
  end : Int32
}

///|
pub fn SpanQuery::new(
  shape_id : UInt32,
  line : Int32,
  start : Int32,
  end : Int32,
) -> SpanQuery {
  { shape_id, line, start, end, }
}

///|
let styled_metrics : StyledMetrics = {
  shape: shape_deterministic,
  spans: deterministic_spans,
}

///|
fn deterministic_spans(
  shaper : DeterministicMetricsShaper,
  q : SpanQuery,
) -> Array[(Float, Float)] {
  guard shaper.caret_x_for_utf16(q.shape_id, q.line, q.start) is Some(a) &&
    shaper.caret_x_for_utf16(q.shape_id, q.line, q.end) is Some(b) else {
    return []
  }
  [(a, b)]
}

///|
fn styled_request(
  scene : Scene,
  slot : Int32,
  wrap_w : Float,
  reuse : UInt32,
) -> StyledText? {
  let text = scene.texts[slot]
  let style = scene.text_styles[slot]
  if style.format.runs is Some(runs) {
    runs.recolor = false
  }
  let items = shown_runs(style.format.runs)
  // An editable node shows all of its text: a hidden caret could not be moved.
  let editable = (scene.control_flags[slot] & ctrl_editable_text) != 0U
  let format = if editable {
    { ..style.format, bits: style.format.bits & (FaceBits | 0xC0U), }
  } else {
    style.format
  }
  let ellipsis = format.ellipsis()
  if (format.bits & 0xC0U.lnot()) == 0U &&
    // The caller keeps the width of an unwrapped line for the ellipsis an editable node drops.
    (style.wrap || !style.format.ellipsis()) &&
    same_runs(items, [], RunShapeMask) &&
    same_runs(items, [], RunColorBit) {
    return None
  }
  let max_w_pt : Float = if !style.wrap && !ellipsis {
    -1.0
  } else if wrap_w >= 0.0 && ellipsis {
    // Same tolerance as a held shape gets for a box a rounding error narrower than its text.
    wrap_w + (1.0 : Float) / (64.0 : Float)
  } else {
    wrap_w
  }
  Some({
    text,
    font_size_pt: style.font_size_pt,
    max_w_pt,
    wrap: style.wrap,
    format,
    runs: items,
    reuse,
  })
}

///|
/// Give every line the pitch `line_height * size`, where size is the largest font size on it, and
/// center the glyphs in it.
fn space_styled_lines(
  scene : Scene,
  slot : Int32,
  sp : ShapedParagraph,
) -> ShapedParagraph {
  let style = scene.text_styles[slot]
  let line_height = style.format.line_height
  guard line_height > 0.0 else { return sp }
  let font_size_pt = style.font_size_pt
  let runs = shown_runs(style.format.runs)
  let mut y : Float = 0.0
  let lines = sp.lines.map(ln => {
    let mut scale : Float = 1.0
    for run in runs {
      if run.start < ln.utf16_start + ln.utf16_len && run.end > ln.utf16_start {
        scale = max_f(scale, run.scale)
      }
    }
    let pitch = line_height * font_size_pt * scale
    let half = (pitch - ln.ascent_pt - ln.descent_pt) * (0.5 : Float)
    let ascent = ln.ascent_pt + half
    let baseline = y + ascent
    y += pitch
    {
      ..ln,
      ascent_pt: ascent,
      descent_pt: ln.descent_pt + half,
      leading_pt: 0.0,
      baseline_y_pt: baseline,
      y_pt: baseline - ln.baseline_y_pt,
    }
  })
  { ..sp, height_pt: y, lines, }
}

///|
/// Align the lines in a box `inner_w` wide, then measure the run backgrounds and lines. Runs after
/// every layout of the node, when its shape and its width are both final.
fn place_styled_slot(
  scene : Scene,
  slot : Int32,
  inner_w : Float,
  spans : (SpanQuery) -> Array[(Float, Float)],
) -> Unit {
  guard scene.shaped[slot] is Some(sp) else { return }
  let text = scene.texts[slot]
  let style = scene.text_styles[slot]
  let sp = match style.format.align() {
    Start => sp
    align => {
      let share : Float = if align is Center { 0.5 } else { 1.0 }
      let lines = sp.lines.mapi((li, ln) => {
        let (left, w) = shown_extent(spans, sp, li, text)
        let x = max_f(0.0, inner_w - w) * share - left
        {
          ..ln,
          x_pt: x,
          ink_left_pt: ln.ink_left_pt - ln.x_pt + x,
          ink_right_pt: ln.ink_right_pt - ln.x_pt + x,
        }
      })
      let sp = { ..sp, lines, }
      // Published geometry holds the lines, so they are replaced and never written.
      scene.shaped[slot] = Some(sp)
      scene.grow_cull_reach(
        scene.text_anchor_inset_pt(slot) + shaped_ink_reach_pt(sp),
      )
      sp
    }
  }
  if style.format.runs is Some(runs) {
    measure_run_quads(scene, slot, sp, runs, style.font_size_pt, spans)
  }
}

///|
/// Left edge and width of what alignment places on line `li`. Blanks at its end do not count, and
/// they sit on its left in right-to-left text. Hosts differ in whether `width_pt` has them.
fn shown_extent(
  spans : (SpanQuery) -> Array[(Float, Float)],
  sp : ShapedParagraph,
  li : Int32,
  text : String,
) -> (Float, Float) {
  let ln = sp.lines[li]
  let end = ln.utf16_start + ln.utf16_len
  let mut at = end
  while at > ln.utf16_start && text[at - 1] is (' ' | '\t') {
    at -= 1
  }
  guard at < end else { return (0.0, ln.width_pt) }
  let mut left : Float = 1.0e30
  let mut right : Float = 0.0
  for s in spans(SpanQuery::new(sp.shape_id, li, ln.utf16_start, at)) {
    left = min_f(left, s.0)
    right = max_f(right, s.1)
  }
  if left < right {
    (left, right - left)
  } else {
    (0.0, 0.0)
  }
}

///|
/// Visual stretches of `[start, end)` on line `li` as `(left, right)` from the paragraph's left
/// edge. The `…` belongs to the last character the line shows.
fn styled_line_spans(
  spans : (SpanQuery) -> Array[(Float, Float)],
  sp : ShapedParagraph,
  li : Int32,
  text : String,
  start : Int32,
  end : Int32,
) -> Array[(Float, Float)] {
  let ln = sp.lines[li]
  let hi = ln.utf16_start + ln.utf16_len
  let a = start.max(ln.utf16_start)
  let b = end.min(hi)
  guard a < b else { return [] }
  let out = spans(SpanQuery::new(sp.shape_id, li, a, b)).map(s => {
    (s.0 + ln.x_pt, s.1 + ln.x_pt)
  })
  if b == hi && line_hides_text(sp.lines, li, text) {
    // The `…` is the part of the line its text leaves free, on one side or the other.
    let mut left = ln.width_pt
    let mut right : Float = 0.0
    for s in spans(SpanQuery::new(sp.shape_id, li, ln.utf16_start, hi)) {
      left = min_f(left, s.0)
      right = max_f(right, s.1)
    }
    let after = ln.width_pt - right
    if after > left {
      out.push((right + ln.x_pt, ln.width_pt + ln.x_pt))
    } else if left > 0.0 {
      out.push((ln.x_pt, left + ln.x_pt))
    }
  }
  out
}

///|
/// Does text follow line `li` that no line shows?
fn line_hides_text(
  lines : Array[ShapedLine],
  li : Int32,
  text : String,
) -> Bool {
  let ln = lines[li]
  let end = ln.utf16_start + ln.utf16_len
  let len = text.length()
  guard end < len && !is_soft_wrap_boundary(lines, li) else { return false }
  match text[end] {
    '\n' => li + 1 == lines.length() && end + 1 < len
    '\r' | '\u{0B}' | '\u{0C}' | '\u{85}' | '\u{2028}' | '\u{2029}' => false
    _ => true
  }
}

///|
fn measure_run_quads(
  scene : Scene,
  slot : Int32,
  sp : ShapedParagraph,
  runs : TextRuns,
  font_size_pt : Float,
  spans : (SpanQuery) -> Array[(Float, Float)],
) -> Unit {
  let below = []
  let above = []
  let text = scene.texts[slot]
  let mut reach : Float = 0.0
  for run in runs.items {
    let fill = run.background.a() != 0
    guard fill || run.underline() || run.strikethrough() else { continue }
    let size = font_size_pt * run.scale
    let thick = max_f(1.0, size / (16.0 : Float))
    let ink = run.color().unwrap_or(@nb.Color::transparent())
    for li in 0..<sp.lines.length() {
      let ln = sp.lines[li]
      if ln.utf16_start >= run.end {
        break
      }
      // The blanks at a wrap hang past the box of an end-aligned line.
      let mut end = run.end
      let stop = ln.utf16_start + ln.utf16_len
      if end >= stop && stop < text.length() && !(text[stop] is ('\n' | '\r')) {
        end = stop
        while end > ln.utf16_start && text[end - 1] is (' ' | '\t') {
          end -= 1
        }
      }
      for span in styled_line_spans(spans, sp, li, text, run.start, end) {
        let (left, right) = span
        let w = right - left
        if fill {
          let (top, bottom) = visual_line_band(sp.lines, li)
          let rect = @nb.Rect::new(left, top, w, bottom - top)
          below.push({ rect, color: run.background, })
          reach = max_f(reach, overlay_rect_reach_pt(rect))
        }
        if run.underline() {
          let y = ln.baseline_y_pt + size * (0.1 : Float)
          let rect = @nb.Rect::new(left, y, w, thick)
          above.push({ rect, color: ink, })
          reach = max_f(reach, overlay_rect_reach_pt(rect))
        }
        if run.strikethrough() {
          let y = ln.baseline_y_pt - size * (0.3 : Float)
          let rect = @nb.Rect::new(left, y, w, thick)
          above.push({ rect, color: ink, })
          reach = max_f(reach, overlay_rect_reach_pt(rect))
        }
      }
    }
  }
  runs.below = below
  runs.above = above
  if reach > 0.0 {
    scene.grow_cull_reach(scene.text_anchor_inset_pt(slot) + reach)
  }
}

///|
fn paint_run_quads(
  format : TextFormat,
  above : Bool,
  enc : PacketEncoder,
  tint : @nb.Color,
  tx_px : Double,
  ty_px : Double,
  scale : Double,
  opacity : Float,
  clip : PixelClip,
) -> Unit {
  guard format.runs is Some(runs) else { return }
  for q in (if above { runs.above } else { runs.below }) {
    let color = if q.color.a() == 0 { tint } else { q.color }
    push_overlay_quad(
      enc,
      tx_px,
      ty_px,
      q.rect,
      scale,
      color,
      opacity,
      1L,
      1L,
      clip,
    )
  }
}

///|
/// Glyph width factor of a face in `DeterministicMetricsShaper`: heavier is wider, and a fixed
/// pitch is wider than the interface font.
fn deterministic_face_factor(face : UInt32) -> Float {
  let weight : Float = match weight_of(face) {
    Regular => 1.0
    Medium => 1.03125
    Semibold => 1.0625
    Bold => 1.125
  }
  if (face & 8U) != 0U {
    weight * (1.0625 : Float)
  } else {
    weight
  }
}

///|
fn shape_deterministic(
  shaper : DeterministicMetricsShaper,
  req : StyledText,
) -> ShapedParagraph {
  let text = req.text
  let len = text.length()
  let clean = @nb.sanitize_float(req.font_size_pt)
  let base : Float = if clean > 0.0 { clean } else { 14.0 }
  // Size and advance of every code unit. A low surrogate has no advance of its own.
  let size = Array::make(len, base)
  let factor = Array::make(len, deterministic_face_factor(req.format.bits))
  for run in req.runs {
    let f = deterministic_face_factor(run_face(req.format.bits, run.attrs))
    for i in run.start..<run.end {
      size[i] = base * run.scale
      factor[i] = f
    }
  }
  let adv : Array[Float] = Array::makei(len, i => {
    if align_utf16_down(text, i) != i {
      0.0
    } else {
      unit_advance(text, i, size[i]).0 * factor[i]
    }
  })
  let limit = req.format.max_lines()
  let ellipsis = req.format.ellipsis()
  let bounded = req.max_w_pt >= 0.0 && !req.max_w_pt.is_inf()
  let lines : Array[ShapedLine] = []
  let mut y : Float = 0.0
  let mut widest : Float = 0.0
  // Adds `[start, end)`. `cut` shortens it until the `…` fits as well.
  let push = (start : Int32, end : Int32, cut : Bool) => {
    let mut end = end
    let mut w : Float = 0.0
    for i in start..<end {
      w += adv[i]
    }
    let mut dots : Float = 0.0
    if cut {
      let dots_at = (i : Int32) => {
        let i = i.min(len - 1)
        size[i] * factor[i] * (0.6 : Float)
      }
      dots = dots_at((end - 1).max(start))
      while end > start &&
            (
              (bounded && w + dots > req.max_w_pt) ||
              text[end - 1] is ' ' ||
              (end < len && text[end] is ('\u{0300}'..<='\u{036F}'))
            ) {
        let prev = prev_code_point(text, end)
        w -= adv[prev]
        end = prev
        dots = dots_at((end - 1).max(start))
      }
    }
    let mut tall : Float = if start == end { base } else { 0.0 }
    for i in start..<end {
      tall = max_f(tall, size[i])
    }
    let ascent = tall * (0.8 : Float)
    let below = tall * (0.2 : Float)
    lines.push({
      utf16_start: start,
      utf16_len: end - start,
      width_pt: w + dots,
      ascent_pt: ascent,
      descent_pt: below,
      leading_pt: below,
      baseline_y_pt: y + ascent,
      ink_left_pt: 0.0,
      ink_top_pt: -ascent,
      ink_right_pt: w + dots,
      ink_bottom_pt: below + below,
      x_pt: 0.0,
      y_pt: 0.0,
    })
    widest = max_f(widest, w + dots)
    y += ascent + below + below
  }
  let mut start = 0
  while true {
    let mut hard = start
    while hard < len && text[hard] != '\n' {
      hard += 1
    }
    // Soft lines of the hard line `[start, hard)`.
    while true {
      let mut end = start
      let mut w : Float = 0.0
      while end < hard &&
            (
              !(req.wrap && bounded) ||
              end == start ||
              w + adv[end] <= req.max_w_pt
            ) {
        w += adv[end]
        end = next_code_point(text, end)
      }
      let last = limit > 0 && lines.length() + 1 == limit
      if last && ellipsis && (end < hard || hard + 1 < len) {
        push(start, hard, true)
      } else {
        push(start, end, ellipsis && !req.wrap && bounded && w > req.max_w_pt)
      }
      start = end
      if last || end >= hard {
        break
      }
    }
    if (limit > 0 && lines.length() >= limit) || hard + 1 >= len {
      break
    }
    start = hard + 1
  }
  let shape_id = shaper.next_shape_id
  shaper.next_shape_id += 1U
  let font_epoch = shaper.font_epoch
  shaper.shapes[shape_id] = {
    font_epoch,
    text,
    font_size_pt: base,
    advances: Some(adv),
    lines,
  }
  { shape_id, font_epoch, width_pt: widest, height_pt: y, lines, }
}

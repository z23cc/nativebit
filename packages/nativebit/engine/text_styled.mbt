///|
/// The styled text layout. A `TextFormat` carries it, and the plain text path only sees `None`,
/// so an app without styled text links nothing of this file.
priv struct TextOps {
  spacing : CodeSpacing?
  equal : (TextFormat, TextFormat) -> Bool
  restyle : (Scene, Int32, TextStyle) -> Unit
  /// The style a slot is shaped from, once its control flags have had their say.
  effective : (Scene, Int32) -> TextStyle
  /// What a shape made from the first effective style lacks to be one of the second.
  mut compare : (TextStyle, TextStyle) -> ShapeChange
  mut request : (String, TextStyle, Float, UInt32) -> StyledText
  /// Does nothing until `TextStyle::with_format` sets a line height or `TextRun::inline_box` makes
  /// a box.
  mut space : (Scene, Int32, ShapedParagraph) -> ShapedParagraph
  /// The last step of that. Does nothing until there is a box.
  mut grow : (Scene, Int32, ShapedParagraph) -> ShapedParagraph
  /// Does nothing until `TextStyle::with_format` aligns text or `TextRun::new` draws beside it, so
  /// an app that only colors code links neither.
  // A closure and not the port: a trait object would link all of the port's queries into apps
  // that only lay text out.
  mut place : (Scene, Int32, Float, (SpanQuery) -> Array[(Float, Float)]) -> Unit
}

///|
priv enum ShapeChange {
  Same
  /// Its lines stay, under other glyph colors.
  Colors
  Lines
}

///|
let text_ops : TextOps = {
  spacing: None,
  equal: same_format,
  restyle: restyle_slot,
  effective: effective_style,
  compare: shape_change,
  request: styled_request,
  space: (_, _, sp) => sp,
  grow: (_, _, sp) => sp,
  place: (_, _, _, _) => (),
}

///|
/// One styled paragraph for `TextLayoutPort::shape_styled`.
///
/// The port wraps `text` at `max_w_pt` when `wrap` is true: below `0` means unconstrained, and `0`
/// is the narrowest box, with one cluster on each line. It keeps at most `max_lines()` lines. With
/// `ellipsis()` it cuts the last allowed line when text follows it, or without `wrap` every line
/// wider than `max_w_pt`.
///
/// A cut line keeps the longest start of the line that fits `max_w_pt` with a `…` in the font of
/// its last cluster, less the blanks before the `…`. After an inline box it has the font, spacing
/// and color of the paragraph instead. The `…` is at the end of the line in reading direction. When
/// not even one cluster fits beside it, the line keeps what fits without it, and always one cluster.
/// A line reports only the text it shows in `utf16_len`, while its `width_pt` includes the `…`, and
/// `cut` says what it leaves out. Alignment and line height are not the port's business.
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
  direction : WritingDirection?
}

///|
/// Without `runs` it takes those of the style. An inline box in them asks for the same as in a scene.
pub fn StyledText::new(
  text : String,
  style : TextStyle,
  max_w_pt : Float,
  runs? : Array[TextRun],
  reuse~ : UInt32 = 0U,
  direction? : WritingDirection,
) -> StyledText {
  let runs = match (runs, style.format.runs) {
    (Some(runs), _) | (None, Some({ raw: runs, .. })) => runs
    (None, None) => []
  }
  let req : StyledText = {
    text,
    font_size_pt: style.font_size_pt,
    max_w_pt,
    wrap: style.wrap,
    format: style.format,
    runs: checked_runs(text, runs),
    direction,
    reuse,
  }
  req.with_boxes()
}

///|
/// Keep cursive scripts in a single shaping context on every host. Include
/// presentation forms, supplementary scripts and join controls within a word.
fn joining_at(text : String, i : Int32) -> Bool {
  guard text.get_char(i) is Some(c) else { return false }
  c.to_int()
  is (0x600..<=0x74F
  | 0x750..<=0x77F
  | 0x7C0..<=0x8FF
  | 0x1800..<=0x18AF
  | 0xA840..<=0xA87F
  | 0xFB50..<=0xFDFF
  | 0xFE70..<=0xFEFC
  | 0x10AC0..<=0x10AFF
  | 0x10B80..<=0x10BAF
  | 0x10D00..<=0x10D3F
  | 0x10EC0..<=0x10EFF
  | 0x10F30..<=0x10FCF
  | 0x11660..<=0x1167F
  | 0x1E900..<=0x1E95F
  | 0x1EE00..<=0x1EEFF)
}

///|
/// Partition both explicit runs and the gaps inheriting the paragraph face.
/// Unstyled gaps need a wire record only for a zero-spacing override.
fn StyledText::spacing_runs(self : StyledText) -> Array[TextRun] {
  let out = []
  let text = self.text
  let base = self.format.letter_spacing
  let add = (run : TextRun) => {
    if run.scaled_spacing(base) == 0 {
      out.push(run)
      return
    }
    let mut start = run.start
    let mut i = start
    while i < run.end {
      if !joining_at(text, i) {
        i = next_code_point(text, i)
        continue
      }
      if start < i {
        out.push(run.with_range(start, i))
      }
      start = i
      while i < run.end &&
            (
              joining_at(text, i) ||
              text.code_unit_at(i).to_int() is (0x200C | 0x200D)
            ) {
        i = next_code_point(text, i)
      }
      out.push({
        ..run,
        start,
        end: i,
        attrs: run.attrs | RunSpacingBit,
        spacing: 0,
      })
      start = i
    }
    if start < run.end {
      out.push(run.with_range(start, run.end))
    }
  }
  let gap = (start : Int32, end : Int32) => {
    if start < end && base != 0 {
      add({
        start,
        end,
        under: None,
        through: None,
        attrs: 0U,
        scale: 1,
        spacing: 0,
        ink: @nb.Color::transparent(),
        background: @nb.Color::transparent(),
      })
    }
  }
  let mut start = 0
  for run in self.runs {
    gap(start, run.start)
    add(run)
    start = run.end
  }
  gap(start, text.length())
  out
}

///|
/// The face and colors in the form the native hosts read:
///
/// - `[0]` is the paragraph's face (bits 0-1 weight, 2 italic, 3 mono), 4 for "do not wrap" and 5
///   for "ellipsis", and `[1]` is `max_lines`.
/// - Then five words for each run: `start`, `end`, its resolved face with bit 4 set when it has a
///   color, the bits of its size scale as a float, and the color.
///
/// Bits 16-23 of both face words identify the app family. Zero keeps Ui or Mono.
/// Bits 7 and 8 force LTR and RTL respectively. Neither keeps host auto-detection.
/// Bit 6 adds a float word to the header and each run for spacing in logical points.
///
/// Bit 5 of a run's face makes it an inline box: one letter that the host does not draw, and makes as
/// wide as the run's spacing whatever its own width is.
///
/// Runs that only paint a background or a line are left out.
pub fn StyledText::packed(self : StyledText) -> Array[UInt32] {
  let base = self.format.bits
  let out = [
    (base & (15U | EllipsisBit)) |
    (base >> 24 << 16) |
    (match self.direction {
      None => 0U
      Some(Ltr) => 128U
      Some(Rtl) => 256U
    }) |
    (if self.wrap { 0U } else { 0x10U }),
    self.format.max_lines().reinterpret_as_uint(),
  ]
  let spacing = self.format.letter_spacing
  let spaced = spacing != 0 || self.runs.any(r => r.spacing != 0)
  if spaced {
    out[0] = out[0] | 64U
    out.push(spacing.reinterpret_as_uint())
  }
  let runs = if spaced { self.spacing_runs() } else { self.runs }
  for run in runs {
    let attrs = run.attrs
    if (attrs & (RunShapeMask | RunColorBit)) == 0U {
      continue
    }
    out.push(run.start.reinterpret_as_uint())
    out.push(run.end.reinterpret_as_uint())
    out.push(run_face(base, attrs) | ((attrs & (RunColorBit | RunBoxBit)) >> 4))
    out.push(run.scale.reinterpret_as_uint())
    out.push(run.ink.0)
    if spaced {
      out.push(run.scaled_spacing(spacing).reinterpret_as_uint())
    }
  }
  out
}

///|
fn run_face(base : UInt32, attrs : UInt32) -> UInt32 {
  let set = (attrs >> 4) & 15U
  let slot = (if (set & 8U) != 0U { attrs } else { base }) >> 24
  (slot << 16) | (base & 15U & set.lnot()) | (attrs & set)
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
  spans: (shaper, q) => {
    if shaper.shapes.get(q.shape_id) is Some(entry) &&
      entry.font_epoch == shaper.font_epoch &&
      entry.visual is Some(v) &&
      q.line >= 0 &&
      q.line < entry.lines.length() {
      return mock_spans(v, entry.lines[q.line], q)
    }
    guard shaper.caret_x_for_utf16(q.shape_id, q.line, q.start) is Some(a) &&
      shaper.caret_x_for_utf16(q.shape_id, q.line, q.end) is Some(b) else {
      return []
    }
    [(min_f(a, b), max_f(a, b))]
  },
}

///|
/// An editable node shows all of its text: a hidden caret could not be moved.
fn effective_style(scene : Scene, slot : Int32) -> TextStyle {
  let style = scene.text_styles[slot]
  if (scene.control_flags[slot] & ctrl_editable_text) == 0U {
    return style
  }
  let bits = style.format.bits & (FaceBits | AlignBits)
  { ..style, format: { ..style.format, bits, }, }
}

///|
/// Compares everything the lines and the glyphs depend on besides text, size and width. Without an
/// ellipsis `wrap` is part of the width.
fn shape_change(held : TextStyle, next : TextStyle) -> ShapeChange {
  let a = held.format
  let b = next.format
  let runs = shown_runs(a.runs)
  let next_runs = shown_runs(b.runs)
  if ((a.bits ^ b.bits) & AlignBits.lnot()) != 0U ||
    a.line_height != b.line_height ||
    !same_spacing(a, b) ||
    a.letter_spacing != b.letter_spacing ||
    // A plain style never comes to `place`, which would move the lines back.
    (b.ops is None && (a.bits & AlignBits) != 0U) ||
    (b.ellipsis() && held.wrap != next.wrap) ||
    !same_runs(runs, next_runs, RunShapeMask) {
    Lines
  } else if same_runs(runs, next_runs, RunColorBit) {
    Same
  } else {
    Colors
  }
}

///|
fn styled_request(
  text : String,
  style : TextStyle,
  wrap_w : Float,
  reuse : UInt32,
) -> StyledText {
  let format = style.format
  {
    text,
    font_size_pt: style.font_size_pt,
    max_w_pt: if wrap_w >= 0.0 && format.ellipsis() {
      // Same tolerance as a held shape gets for a box a rounding error narrower than its text.
      wrap_w + (1.0 : Float) / (64.0 : Float)
    } else {
      wrap_w
    },
    wrap: style.wrap,
    format,
    runs: shown_runs(format.runs),
    direction: None,
    reuse,
  }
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
  guard line_height > 0.0 else { return (text_ops.grow)(scene, slot, sp) }
  let font_size_pt = style.font_size_pt
  let runs = shown_runs(style.format.runs)
  let mut y : Float = 0.0
  let lines = sp.lines.map(ln => {
    let mut scale : Float = 0.0
    let mut covered = 0
    for run in runs {
      let units = run.end.min(ln.utf16_start + ln.utf16_len) -
        run.start.max(ln.utf16_start)
      if units > 0 {
        covered += units
        scale = max_f(scale, run.scale)
      }
    }
    if covered < ln.utf16_len || covered == 0 {
      scale = max_f(scale, 1.0)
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
  (text_ops.grow)(scene, slot, { ..sp, height_pt: y, lines, })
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
  place_aligned_lines(
    scene,
    slot,
    inner_w,
    spans,
    scene.text_styles[slot].format.align(),
  )
}

///|
fn place_aligned_lines(
  scene : Scene,
  slot : Int32,
  inner_w : Float,
  spans : (SpanQuery) -> Array[(Float, Float)],
  align : TextAlign,
) -> Unit {
  guard scene.shaped[slot] is Some(sp) else { return }
  let style = scene.text_styles[slot]
  let sp = if align is Start && sp.lines.all(ln => ln.x_pt == 0.0) {
    sp
  } else {
    let share : Float = if align is Center { 0.5 } else { 1.0 }
    let lines = sp.lines.map(ln => {
      let x : Float = if align is Start {
        0.0
      } else {
        max_f(0.0, inner_w - ln.width_pt) * share
      }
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
  if style.format.runs is Some(runs) {
    measure_run_quads(scene, slot, sp, runs, style.font_size_pt, spans)
  }
}

///|
fn span_extent(spans : Array[(Float, Float)]) -> (Float, Float)? {
  let mut left : Float = 1.0e30
  let mut right : Float = -1.0e30
  for s in spans {
    left = min_f(left, s.0)
    right = max_f(right, s.1)
  }
  if left < right {
    Some((left, right))
  } else {
    None
  }
}

///|
/// Visual stretches of `[start, end)` on line `li` as `(left, right)` from the paragraph's left
/// edge, from left to right. The `…` belongs to the last character the line shows.
fn styled_line_spans(
  spans : (SpanQuery) -> Array[(Float, Float)],
  sp : ShapedParagraph,
  li : Int32,
  start : Int32,
  end : Int32,
) -> Array[(Float, Float)] {
  let ln = sp.lines[li]
  let hi = ln.utf16_start + ln.utf16_len
  let a = start.max(ln.utf16_start)
  let b = end.min(hi)
  let out = []
  guard a < b else { return out }
  let x = ln.x_pt
  for s in spans(SpanQuery::new(sp.shape_id, li, a, b)) {
    add_span(out, s.0 + x, s.1 + x)
  }
  if b == hi &&
    ln.cut is Dotted &&
    span_extent(spans(SpanQuery::new(sp.shape_id, li, ln.utf16_start, hi)))
    is Some((left, right)) {
    // The `…` is the part of the line its text leaves free, on one side or the other.
    if ln.width_pt - right > left {
      add_span(out, right + x, ln.width_pt + x)
    } else {
      add_span(out, x, left + x)
    }
  }
  out
}

///|
/// Where the blanks at the end of `[start, end)` begin that hang past a line that wraps. The native
/// hosts have the same ones in `nb_blank_hangs`.
fn solid_end(text : String, start : Int32, end : Int32) -> Int32 {
  let mut end = end
  while end > start &&
        text[end - 1]
        is (' '
        | '\t'..<='\r'
        | '\u{1680}'
        | '\u{2000}'..<='\u{2006}'
        | '\u{2008}'..<='\u{200B}'
        | '\u{2028}'
        | '\u{2029}'
        | '\u{205F}'
        | '\u{3000}') {
    end -= 1
  }
  end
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
  let mut budget = 4096
  let text = scene.texts[slot]
  let mut reach : Float = 0.0
  for run in runs.items {
    let fill = run.background.a() != 0
    // A quad without a color takes the paragraph's, so transparent text has no lines at all.
    let (ink, inked) = match run.color() {
      Some(c) => (c, c.a() != 0)
      None => (@nb.Color::transparent(), true)
    }
    let underline = inked && run.underline()
    let strike = inked && run.strikethrough()
    guard fill || underline || strike else { continue }
    let size = font_size_pt * run.scale
    let thick = max_f(1.0, size / (16.0 : Float))
    for li in 0..<sp.lines.length() {
      let ln = sp.lines[li]
      if ln.utf16_start >= run.end {
        break
      }
      // The blanks at a wrap hang past the box of an end-aligned line.
      let mut end = run.end
      let stop = ln.utf16_start + ln.utf16_len
      if end >= stop && stop < text.length() && !(text[stop] is ('\n' | '\r')) {
        end = solid_end(text, ln.utf16_start, stop)
      }
      for span in styled_line_spans(spans, sp, li, run.start, end) {
        let (left, right) = span
        let w = right - left
        if fill {
          let (top, bottom) = visual_line_band(sp.lines, li)
          let rect = @nb.Rect::new(left, top, w, bottom - top)
          below.push({ rect, color: run.background, })
          reach = max_f(reach, overlay_rect_reach_pt(rect))
        }
        let first = above.length()
        if underline {
          budget = push_line(
            above,
            left,
            right,
            ln.baseline_y_pt + size * (0.1 : Float),
            thick,
            ink,
            run.under,
            budget,
          )
        }
        if strike {
          budget = push_line(
            above,
            left,
            right,
            ln.baseline_y_pt - size * (0.3 : Float),
            thick,
            ink,
            run.through,
            budget,
          )
        }
        for i in first..<above.length() {
          reach = max_f(reach, overlay_rect_reach_pt(above[i].rect))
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
  let spaced = req.format.letter_spacing != 0 ||
    req.runs.any(r => r.spacing != 0)
  let gaps = Array::make(len, req.format.letter_spacing)
  let factor = Array::make(len, deterministic_face_factor(req.format.bits))
  let runs = if spaced { req.spacing_runs() } else { req.runs }
  for run in runs {
    let f : Float = if (run.attrs & RunBoxBit) != 0U {
      0.0
    } else {
      deterministic_face_factor(run_face(req.format.bits, run.attrs))
    }
    for i in run.start..<run.end {
      size[i] = base * run.scale
      gaps[i] = run.scaled_spacing(req.format.letter_spacing)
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
  if spaced {
    let mut i = 0
    while i < len {
      let end = mock_cluster_end(text, i)
      adv[i] = (adv[i] + gaps[i]).max(0)
      for j in (i + 1)..<end {
        adv[j] = -1
      }
      i = end
    }
  }
  let limit = req.format.max_lines()
  let ellipsis = req.format.ellipsis()
  let bounded = req.max_w_pt >= 0.0 && !req.max_w_pt.is_inf()
  let fits = (w : Float) => !bounded || w <= req.max_w_pt
  let lines : Array[ShapedLine] = []
  let mut y : Float = 0.0
  let mut widest : Float = 0.0
  let push = (start : Int32, end : Int32, w : Float, cut : LineCut) => {
    let mut width_pt = w
    if req.wrap && bounded && !(cut is Dotted) {
      for i in solid_end(text, start, end)..<end {
        width_pt -= adv[i]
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
      width_pt,
      ascent_pt: ascent,
      descent_pt: below,
      leading_pt: below,
      baseline_y_pt: y + ascent,
      ink_left_pt: 0.0,
      ink_top_pt: -ascent,
      ink_right_pt: width_pt,
      ink_bottom_pt: below + below,
      gap_after_pt: 0,
      x_pt: 0.0,
      y_pt: 0.0,
      cut,
    })
    widest = max_f(widest, width_pt)
    y += ascent + below + below
  }
  // Adds what the rules of `StyledText` keep of `[start, stop)`.
  let push_cut = (start : Int32, stop : Int32) => {
    // End and width of the line after each cluster that fits. The first always stays.
    let ends : Array[(Int32, Float)] = if start == stop {
      [(start, 0.0)]
    } else {
      []
    }
    let mut end = start
    let mut w : Float = 0.0
    while end < stop {
      let mut next = if spaced {
        mock_cluster_end(text, end)
      } else {
        next_code_point(text, end)
      }
      while !spaced && next < stop && text[next] is ('\u{0300}'..<='\u{036F}') {
        next += 1
      }
      for i in end..<next {
        w += adv[i].max(0)
      }
      if end > start && !fits(w) {
        break
      }
      end = next
      ends.push((end, w))
    }
    if ellipsis {
      for k = ends.length() - 1; k >= 0; k = k - 1 {
        let mut end = ends[k].0
        let mut w = ends[k].1
        while end > start && text[end - 1] is (' ' | '\t' | '\r') {
          end -= 1
          w -= adv[end]
        }
        let last = (end - 1).max(start)
        let (wide, gap) = if end > start && factor[last] == 0.0 {
          // After an inline box.
          let face = deterministic_face_factor(req.format.bits)
          (base * face, req.format.letter_spacing)
        } else {
          (size[last] * factor[last], gaps[last])
        }
        let dots = (wide * (0.6 : Float) + gap).max(0)
        if fits(w + dots) {
          push(start, end, w + dots, Dotted)
          return
        }
      }
    }
    let (end, w) = ends[ends.length() - 1]
    push(start, end, w, Hidden)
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
            (!(req.wrap && bounded) || end == start || fits(w + adv[end])) {
        w += adv[end]
        end = if spaced {
          mock_cluster_end(text, end)
        } else {
          next_code_point(text, end)
        }
      }
      let last = limit > 0 && lines.length() + 1 == limit
      let hides = last && (end < hard || hard + 1 < len)
      if ellipsis && (hides || (!req.wrap && !fits(w))) {
        push_cut(start, hard)
      } else {
        push(start, end, w, if hides { Hidden } else { Whole })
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
    visual: Some(mock_stops(req, lines, adv, spaced)),
    lines,
  }
  { shape_id, font_epoch, width_pt: widest, height_pt: y, lines, }
}

///|
/// Whether this is a mark or an emoji modifier, which belongs to the character before it.
fn extends_cluster(cp : Int32) -> Bool {
  cp
  is (0x300..<=0x36F
  | 0x591..<=0x5BD
  | 0x64B..<=0x65F
  | 0x1AB0..<=0x1AFF
  | 0x1DC0..<=0x1DFF
  | 0x20D0..<=0x20FF
  | 0xFE00..<=0xFE0F
  | 0xFE20..<=0xFE2F
  | 0x1F3FB..<=0x1F3FF
  | 0xE0020..<=0xE007F
  | 0xE0100..<=0xE01EF)
}

///|
/// Keep marks, emoji modifiers, flag pairs and joined pictographs in one mock cell.
fn mock_cluster_end(text : String, start : Int32) -> Int32 {
  let mut i = next_code_point(text, start)
  if text[start] == '\n' {
    return i
  }
  let mut flag = i == start + 2 &&
    text.code_unit_at(start).to_int() == 0xD83C &&
    text.code_unit_at(start + 1).to_int() is (0xDDE6..<=0xDDFF)
  while i < text.length() && text[i] != '\n' {
    let j = next_code_point(text, i)
    let a = text.code_unit_at(i).to_int()
    let cp = if j == i + 2 {
      0x10000 + (a - 0xD800) * 1024 + text.code_unit_at(i + 1).to_int() - 0xDC00
    } else {
      a
    }
    if cp == 0x200D && j < text.length() && text[j] != '\n' {
      i = next_code_point(text, j)
    } else if (flag && cp is (0x1F1E6..<=0x1F1FF)) || extends_cluster(cp) {
      i = j
    } else {
      break
    }
    flag = false
  }
  i
}

///|
priv enum CodeSpacing {
  Flow(ParagraphFlow)
  Prepared(StyledText, Array[Insertion])
  Blocks(Array[(Int32, Float)])
  Inline(Array[VirtualText], TextOps?)
}

///|
// An inline style captures any block heights in its space closure. Rebuild the
// shape when its projection changes, even if the source and all runs match.
fn same_spacing(a : TextFormat, b : TextFormat) -> Bool {
  match (a.ops, b.ops) {
    (Some(x), Some(y)) if physical_equal(x, y) => true
    (
      Some({ spacing: Some(Blocks(x)), .. }),
      Some({ spacing: Some(Blocks(y)), .. }),
    ) => x == y
    (Some({ spacing: Some(Flow(x)), .. }), Some({ spacing: Some(Flow(y)), .. })) =>
      x == y
    (Some({ spacing: Some(_), .. }), _) | (_, Some({ spacing: Some(_), .. })) =>
      false
    _ => true
  }
}

///|
/// Additional height after a code line, keyed by the UTF-16 offset of its LF.
/// Applied to the same visual lines used by paint, caret, gutter and hit tests.
pub fn TextStyle::with_code_gaps(
  self : TextStyle,
  gaps : Array[(Int32, Float)],
) -> TextStyle {
  guard !gaps.is_empty() else { return self }
  let ordered = gaps.filter(p => p.0 >= 0 && p.1 > 0 && p.1 <= 100000)
  ordered.sort_by((a, b) => a.0.compare(b.0))
  let ops = {
    ..text_ops,
    spacing: Some(Blocks(ordered)),
    space: (scene, slot, raw) => {
      let sp = (text_ops.space)(scene, slot, raw)
      let mut y : Float = 0
      let mut i = 0
      let lines = sp.lines.mapi((index, ln) => {
        let before = y
        let until = sp.lines
          .get(index + 1)
          .map_or(scene.texts[slot].length() + 1, n => n.utf16_start)
        while i < ordered.length() && ordered[i].0 < until {
          y += ordered[i].1
          i += 1
        }
        {
          ..ln,
          baseline_y_pt: ln.baseline_y_pt + before,
          y_pt: ln.y_pt + before,
          gap_after_pt: y - before,
        }
      })
      { ..sp, lines, height_pt: sp.height_pt + y, }
    },
  }
  { ..self, format: { ..self.format, ops: Some(ops), }, }
}

///|
/// Native font descriptor for the attributed text at a UTF-16 offset.
pub fn Scene::text_face_at(
  self : Scene,
  id : StableId,
  offset : Int32,
) -> (UInt32, Float)? {
  guard self.text_of(id) is Some((_, style)) else { return None }
  for r in self.text_runs(id) {
    if r.start <= offset && offset < r.end {
      return Some(
        (run_face(style.format.bits, r.attrs), style.font_size_pt * r.scale),
      )
    }
  }
  Some((run_face(style.format.bits, 0U), style.font_size_pt))
}

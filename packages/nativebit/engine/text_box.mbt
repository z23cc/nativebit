///|
/// Room in a line of text that another node fills: `width` along the line, and `ascent` above and
/// `descent` below its baseline, in points. More than 1,023 above or below counts as 1,023, and less
/// than nothing as nothing. The text has U+FFFC at `at`, and over any other character the box is left
/// out.
///
/// The box is one character: the caret stands on either side of it, a selection takes all of it, and
/// lines break around it as around a letter. A line that is too low for it grows, and the caret with
/// the line. `Scene::inline_box_rect` says where it is.
pub fn TextRun::inline_box(
  at : Int32,
  width : Float,
  ascent : Float,
  descent : Float,
) -> TextRun {
  text_ops.request = (text, style, wrap_w, reuse) => {
    styled_request(text, style, wrap_w, reuse).with_boxes()
  }
  text_ops.compare = change_with_boxes
  text_ops.space = space_styled_lines
  text_ops.grow = grow_lines
  {
    start: at,
    end: at + 1,
    under: None,
    through: None,
    attrs: RunBoxBit | RunSpacingBit,
    // A box paints nothing, so this holds its height.
    ink: @nb.Color((box_side(ascent) << 16) | box_side(descent)),
    background: @nb.Color::transparent(),
    scale: 1.0,
    // A host reads the spacing words only when one of them is not 0.
    spacing: @nb.sanitize_float(width).clamp(min=1.0 / 64.0, max=32768.0),
  }
}

///|
/// In 1/64 points.
fn box_side(v : Float) -> UInt32 {
  (@nb.sanitize_float(v).clamp(min=0.0, max=1023.0) * 64.0)
  .ceil()
  .to_int()
  .reinterpret_as_uint()
}

///|
/// Ascent and descent of the box this run is in `text`.
fn TextRun::box_height(self : TextRun, text : String) -> (Float, Float)? {
  if (self.attrs & RunBoxBit) != 0U &&
    self.end == self.start + 1 &&
    self.end <= text.length() &&
    text[self.start] == 0xFFFC {
    let side = (v : UInt32) => Float::from_int(v.reinterpret_as_int()) / 64
    Some((side(self.ink.0 >> 16), side(self.ink.0 & 0xFFFFU)))
  } else {
    None
  }
}

///|
fn change_with_boxes(held : TextStyle, next : TextStyle) -> ShapeChange {
  let boxes = (style : TextStyle) => {
    shown_runs(style.format.runs).filter(run => (run.attrs & RunBoxBit) != 0U)
  }
  if boxes(held) == boxes(next) {
    shape_change(held, next)
  } else {
    Lines
  }
}

///|
/// `req` with its boxes as a host takes them. Every request goes through this once.
///
/// Hosts break lines on both sides of U+FFFC, even before a comma, so they get a letter in its place.
/// Fonts have no ligature with this one. A mark or a joiner behind it would become one character with
/// the letter, so U+2060 stands in for that.
fn StyledText::with_boxes(req : StyledText) -> StyledText {
  let text = req.text
  let boxes = []
  let runs = req.runs.filter_map(run => {
    if (run.attrs & RunBoxBit) == 0U {
      Some(run)
    } else if run.box_height(text) is Some(_) {
      boxes.push(run.start)
      Some({ ..run, ink: @nb.Color::transparent(), })
    } else {
      None
    }
  })
  { ..req, runs, }.place_boxes(boxes)
}

///|
/// Re-evaluate neutral placeholders when a window supplies the paragraph base.
fn StyledText::place_boxes(
  req : StyledText,
  boxes : Array[Int32],
) -> StyledText {
  guard !boxes.is_empty() else { return req }
  let text = req.text
  let out = StringBuilder()
  let mut from = 0
  for i, rtl in box_directions(text, boxes, req.direction) {
    out.write_view(text[from:boxes[i]])
    out.write_char(if rtl { '\u{5D0}' } else { 'I' })
    from = boxes[i] + 1
    while text.get_char(from) is Some(c) &&
          (c is ('\u{200C}' | '\u{200D}') || extends_cluster(c.to_int())) {
      let next = next_code_point(text, from)
      out.write_string("\u{2060}".repeat(next - from))
      from = next
    }
  }
  out.write_view(text[from:])
  { ..req, text: out.to_string(), }
}

///|
/// Which of the `boxes` stand in right-to-left text, as U+FFFC would: with the letters around it
/// when they agree, and otherwise with the first letter of its line.
fn box_directions(
  text : String,
  boxes : Array[Int32],
  dir : WritingDirection?,
) -> Array[Bool] {
  let out = Array::make(boxes.length(), false)
  let base = dir.map(d => d is Rtl)
  let mut first = base
  let mut before : Bool? = None
  // The boxes that no letter follows yet.
  let mut open = 0
  let mut seen = 0
  let close = (after : Bool?) => {
    let own = if before is Some(_) && before == after { before } else { first }
    for i in open..<seen {
      out[i] = own == Some(true)
    }
    open = seen
  }
  for i in 0..<text.length() {
    let c = text[i].to_int()
    if seen < boxes.length() && boxes[seen] == i {
      seen += 1
    } else if c == 0x0A {
      close(None)
      first = base
      before = None
    } else if strong_rtl(c) is Some(rtl) {
      if first is None {
        first = Some(rtl)
      }
      close(Some(rtl))
      before = Some(rtl)
    }
  }
  close(None)
  out
}

///|
/// Makes each line as high above and below its baseline as the boxes on it.
fn grow_lines(
  scene : Scene,
  slot : Int32,
  sp : ShapedParagraph,
) -> ShapedParagraph {
  let text = scene.texts[slot]
  let runs = shown_runs(scene.text_styles[slot].format.runs)
  let mut down : Float = 0.0
  let lines = sp.lines.map(ln => {
    let mut above = ln.ascent_pt
    let mut below = ln.descent_pt
    for run in runs {
      if run.start >= ln.utf16_start &&
        run.start < ln.utf16_start + ln.utf16_len &&
        run.box_height(text) is Some((ascent, descent)) {
        above = max_f(above, ascent)
        below = max_f(below, descent)
      }
    }
    let shift = down + above - ln.ascent_pt
    down = shift + below - ln.descent_pt
    {
      ..ln,
      ascent_pt: above,
      descent_pt: below,
      baseline_y_pt: ln.baseline_y_pt + shift,
      y_pt: ln.y_pt + shift,
    }
  })
  { ..sp, height_pt: sp.height_pt + down, lines, }
}

///|
/// Where the inline box at offset `at` of the text of `id` is. `None` when there is none, and when
/// `max_lines` or an ellipsis hides it. Like the text, the boxes have no answers from a change of them
/// to the next layout.
pub fn[T : TextLayoutPort] Scene::inline_box_rect(
  self : Scene,
  shaper : T,
  id : StableId,
  at : Int32,
) -> @nb.Rect? {
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) &&
    !(change_with_boxes(self.shaped_style[slot], effective_style(self, slot))
    is Lines) &&
    shown_runs(self.text_styles[slot].format.runs)
    .iter()
    .find_first(run => run.start == at)
    is Some(run) &&
    run.box_height(self.texts[slot]) is Some((ascent, descent)) else {
    return None
  }
  for li, ln in sp.lines {
    if at >= ln.utf16_start && at < ln.utf16_start + ln.utf16_len {
      let spans = shaper.line_spans(
        SpanQuery::new(sp.shape_id, li, at, run.end),
      )
      return span_extent(spans).map(span => {
        @nb.Rect::new(
          x + ln.x_pt + span.0,
          y + ln.baseline_y_pt - ascent,
          run.spacing,
          ascent + descent,
        )
      })
    }
  }
  None
}

///|
/// Ignore digits, punctuation and combining marks when choosing a base.
pub fn strong_rtl(c : Int32) -> Bool? {
  guard !extends_cluster(c) else { return None }
  let rtl = c
    is (0x5BE..<=0x5FF
    | 0x620..<=0x64A
    | 0x66E..<=0x6D5
    | 0x6FA..<=0x8FF
    | 0xFB1D..<=0xFDFF
    | 0xFE70..<=0xFEFC
    | 0xD802..<=0xD803
    | 0xD83A..<=0xD83B
    | 0x10800..<=0x10FFF
    | 0x1E800..<=0x1EFFF)
  if rtl ||
    c
    is (0x41..<=0x5A
    | 0x61..<=0x7A
    | 0xC0..<=0x58F
    | 0x900..<=0x1FFF
    | 0x3040..<=0xD7FF) {
    Some(rtl)
  } else {
    None
  }
}

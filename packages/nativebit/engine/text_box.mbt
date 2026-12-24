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
  text_ops.request = request_with_boxes
  text_ops.compare = change_with_boxes
  text_ops.space = space_styled_lines
  grow_lines_hook.val = grow_lines
  {
    start: at,
    end: at + 1,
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
/// Hosts break lines on both sides of U+FFFC, even before a comma, so they get a letter in its place.
/// Fonts have no ligature with this one.
fn request_with_boxes(
  text : String,
  style : TextStyle,
  wrap_w : Float,
  reuse : UInt32,
) -> StyledText {
  let req = styled_request(text, style, wrap_w, reuse)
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
  guard !boxes.is_empty() else { return { ..req, runs, } }
  let out = StringBuilder()
  let mut from = 0
  for i, rtl in box_directions(text, boxes) {
    out.write_view(text[from:boxes[i]])
    out.write_char(if rtl { '\u{5D0}' } else { 'I' })
    from = boxes[i] + 1
  }
  out.write_view(text[from:])
  { ..req, text: out.to_string(), runs, }
}

///|
/// Which of the `boxes` stand in right-to-left text, as U+FFFC would: with the letters around it
/// when they agree, and otherwise with the first letter of its line.
fn box_directions(text : String, boxes : Array[Int32]) -> Array[Bool] {
  let out = Array::make(boxes.length(), false)
  let mut first : Bool? = None
  let mut before : Bool? = None
  // The boxes that no letter follows yet.
  let mut open = 0
  let mut seen = 0
  let close = (after : Bool?) => {
    let own = if before == after { before } else { first }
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
      first = None
      before = None
    } else {
      let rtl = c
        is (0x590..<=0x8FF
        | 0xFB1D..<=0xFEFC
        | 0xD802..<=0xD803
        | 0xD83A..<=0xD83B)
      if rtl ||
        c is (0x41..<=0x5A | 0x61..<=0x7A | 0xC0..<=0x1FFF | 0x3040..<=0xD7FF) {
        if first is None {
          first = Some(rtl)
        }
        close(Some(rtl))
        before = Some(rtl)
      }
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
/// `max_lines` or an ellipsis hides it.
pub fn[T : TextLayoutPort] Scene::inline_box_rect(
  self : Scene,
  shaper : T,
  id : StableId,
  at : Int32,
) -> @nb.Rect? {
  guard self.laid_out_text(id) is Some((slot, sp, x, y)) &&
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

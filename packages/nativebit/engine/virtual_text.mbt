///|
/// Text inserted for shaping only, at an absolute UTF-16 stop. The caret sits
/// before a ghost and after hints at the same stop.
pub(all) struct VirtualText {
  at : Int32
  text : String
  color : @nb.Color
  ghost : Bool
}

///|
/// Apply after runs and block gaps. Empty input restores the source style.
pub fn TextStyle::with_virtual_text(
  self : TextStyle,
  pieces : Array[VirtualText],
) -> TextStyle {
  let base = match self.format.ops {
    Some({ spacing: Some(Inline(_, old)), .. }) => old
    ops => ops
  }
  if pieces.is_empty() {
    return { ..self, format: { ..self.format, ops: base, }, }
  }
  let ordered = pieces.copy()
  ordered.sort_by((a, b) => {
    if a.at == b.at {
      a.ghost.compare(b.ghost)
    } else {
      a.at.compare(b.at)
    }
  })
  let ops = {
    ..base.unwrap_or(text_ops),
    spacing: Some(Inline(ordered, base)),
  }
  { ..self, format: { ..self.format, ops: Some(ops), }, }
}

///|
priv struct Insertion {
  at : Int32
  lo : Int32
  hi : Int32
  ghost : Bool
}

///|
priv struct TextProjection {
  offsets : Array[Insertion]
  lines : Array[ShapedLine]
}

///|
fn TextProjection::source(self : TextProjection, shown : Int32) -> Int32 {
  let mut delta = 0
  for p in self.offsets {
    if shown < p.lo {
      break
    }
    if shown <= p.hi {
      return p.at
    }
    delta = p.hi - p.at
  }
  shown - delta
}

///|
fn TextProjection::shown(self : TextProjection, at : Int32) -> Int32 {
  let mut delta = 0
  for p in self.offsets {
    if at < p.at || (at == p.at && p.ghost) {
      break
    }
    delta = p.hi - p.at
  }
  at + delta
}

///|
fn project_text(
  req : StyledText,
  pieces : Array[VirtualText],
) -> (StyledText, Array[Insertion]) {
  let text = StringBuilder()
  let runs = []
  let offsets = []
  let mut i = 0
  let mut pos = 0
  let mut delta = 0
  // Split source runs at each insertion so neither syntax nor find colors bleed.
  let emit = (end : Int32) => {
    text.write_view(req.text[pos:end])
    while i < req.runs.length() && req.runs[i].start < end {
      let run = req.runs[i]
      if pos < end && run.end > pos {
        runs.push({
          ..run,
          start: run.start.max(pos) + delta,
          end: run.end.min(end) + delta,
        })
      }
      if run.end > end {
        break
      }
      i += 1
    }
    pos = end
  }
  for piece in pieces {
    let at = piece.at
    if at < pos ||
      at > req.text.length() ||
      align_utf16_down(req.text, at) != at ||
      piece.text.is_empty() ||
      piece.text.contains("\n") ||
      piece.text.contains("\r") {
      continue
    }
    emit(at)
    let lo = at + delta
    let hi = lo + piece.text.length()
    text.write_string(piece.text)
    runs.push(
      TextRun::new(
        lo,
        hi,
        color=piece.color,
        scale=if piece.ghost { 1.0 } else { 0.85 },
      ),
    )
    offsets.push({ at, lo, hi, ghost: piece.ghost, })
    delta = hi - at
  }
  emit(req.text.length())
  ({ ..req, text: text.to_string(), runs, }, offsets)
}

///|
priv struct Projector {
  base : &TextLayoutPort
  shapes : Map[UInt32, TextProjection]
  epoch : Ref[UInt32]
}

///|
/// Wrap each frame's port with the same driver-local shape table.
pub fn virtual_text_port() -> (&TextLayoutPort) -> &TextLayoutPort {
  let shapes = Map([])
  let epoch = Ref(0U)
  base => ({ base, shapes, epoch, } : Projector) as &TextLayoutPort
}

///|
impl TextLayoutPort for Projector with fn font_epoch(self) {
  let now = self.base.font_epoch()
  if now != self.epoch.val {
    self.epoch.val = now
    self.shapes.clear()
  }
  now
}

///|
impl TextLayoutPort for Projector with fn shape_styled(self, req) {
  let (request, offsets) = match req.format.ops {
    Some({ spacing: Some(Inline(pieces, _)), .. }) => project_text(req, pieces)
    Some({ spacing: Some(Prepared(plan, breaks)), .. }) => (plan, breaks)
    _ => return self.base.shape_styled(req)
  }
  let sp = self.base.shape_styled(request)
  let map = { offsets, lines: sp.lines, }
  self.shapes[sp.shape_id] = map
  let lines = sp.lines.map(line => {
    let start = map.source(line.utf16_start)
    let end = map.source(line.utf16_start + line.utf16_len)
    { ..line, utf16_start: start, utf16_len: end - start, }
  })
  { ..sp, lines, }
}

///|
impl TextLayoutPort for Projector with fn release_shape(self, id) {
  self.shapes.remove(id)
  self.base.release_shape(id)
}

///|
impl TextLayoutPort for Projector with fn caret_x_for_utf16(self, id, line, at) {
  let offset = if self.shapes.get(id) is Some(map) &&
    map.lines.get(line) is Some(row) {
    let lo = row.utf16_start
    let hi = lo + row.utf16_len
    guard at >= map.source(lo) && at <= map.source(hi) else { return None }
    map.shown(at).clamp(min=lo, max=hi)
  } else {
    at
  }
  self.base.caret_x_for_utf16(id, line, offset)
}

///|
fn Projector::source(self : Projector, id : UInt32, i : Int32?) -> Int32? {
  if self.shapes.get(id) is Some(map) {
    i.map(x => map.source(x))
  } else {
    i
  }
}

///|
impl TextLayoutPort for Projector with fn utf16_for_x(self, id, line, x) {
  self.source(id, self.base.utf16_for_x(id, line, x))
}

///|
impl TextLayoutPort for Projector with fn glyph_utf16_for_x(self, id, line, x) {
  self.source(id, self.base.glyph_utf16_for_x(id, line, x))
}

///|
impl TextLayoutPort for Projector with fn line_spans(self, q) {
  guard self.shapes.get(q.shape_id) is Some(map) else {
    return self.base.line_spans(q)
  }
  let spans = []
  let mut start = q.start
  let mut delta = 0
  let emit = (end : Int32) => {
    if start < end {
      spans.append(
        self.base.line_spans({ ..q, start: start + delta, end: end + delta, }),
      )
    }
  }
  for p in map.offsets {
    if p.at >= q.end {
      break
    }
    emit(p.at)
    start = start.max(p.at)
    delta = p.hi - p.at
  }
  emit(q.end)
  spans
}

///|
impl TextLayoutPort for Projector with fn shape_paragraph(self, s, size, w) {
  self.base.shape_paragraph(s, size, w)
}

///|
impl TextLayoutPort for Projector with fn flow_box(self, scene, slot, enter) {
  self.base.flow_box(scene, slot, enter)
}

///|
impl TextLayoutPort for Projector with fn flow_placement(self, slot, place) {
  self.base.flow_placement(slot, place)
}

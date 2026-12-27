///|
/// Text v1, staged on the UI thread. Only the acknowledged offer is a baseline.
pub struct AxText {
  id : UInt64
  value : String
  marks : FixedArray[Byte]
  lines : FixedArray[Int32]
  boxes : FixedArray[Int32]
  focus : Int32
  upstream : Bool
  splice : (Int32, Int32, Int32)
}

///|
/// Compare UTF-16 gaps, then widen only the recomputation to whole hard lines.
/// A byte at each gap holds character, word start and paragraph start bits.
fn ax_breaks(
  text : String,
  old : AxText?,
) -> (FixedArray[Byte], (Int32, Int32, Int32)) {
  let n = text.length()
  let before = match old {
    Some(t) => t.value
    None => ""
  }
  let m = before.length()
  if old is Some(t) && text == before {
    return (t.marks, (0, 0, 0))
  }
  let mut a = 0
  while a < n && a < m && text.code_unit_at(a) == before.code_unit_at(a) {
    a += 1
  }
  let mut b = n
  while b > a &&
        m - n + b > a &&
        text.code_unit_at(b - 1) == before.code_unit_at(m - n + b - 1) {
    b -= 1
  }
  let splice = (a, m - n + b - a, b - a)
  let bits = FixedArray::make(n + 1, b'\x00')
  while a > 0 && text.code_unit_at(a - 1) != 10 {
    a -= 1
  }
  while b < n && text.code_unit_at(b) != 10 {
    b += 1
  }
  if b < n {
    b += 1
  }
  if old is Some(t) {
    t.marks.blit_to(bits, len=a)
    t.marks.blit_to(bits, src_offset=m - n + b, dst_offset=b, len=n - b + 1)
  }
  let mut i = a
  while i < b {
    bits[i] = if i == 0 || text.code_unit_at(i - 1) == 10 {
      b'\x07'
    } else {
      b'\x01'
    }
    i = @graphemes.next_boundary(text, i)
  }
  bits[n] = b'\x07'
  i = a
  while i < b {
    let end = @engine.next_word_boundary(text, i)
    // Backward motion over trailing space returns the previous word.
    // It must not create another word at the start of the whitespace.
    let start = character_start(text, @engine.prev_word_boundary(text, end))
    if start >= i && start < b {
      bits[start] = bits[start] | b'\x02'
    }
    i = character_end(text, end)
  }
  (bits, splice)
}

///|
fn SceneDriver::ax_layout(
  self : SceneDriver,
  id : @engine.StableId,
  text : String,
  rect : @nb.Rect,
) -> (FixedArray[Int32], FixedArray[Int32]) {
  guard self.input_shaper is Some(shaper) &&
    self.scene.laid_out_text_shape(id, text, shaper.font_epoch())
    is Some((sp, size)) else {
    return ([], [])
  }
  let lines = if sp.lines.is_empty() ||
    (
      text.has_suffix("\n") &&
      sp.lines.last() is Some(last) &&
      last.utf16_start < text.length()
    ) {
    @engine.editable_visual_lines(text, sp, size)
  } else {
    sp.lines
  }
  let starts = FixedArray::makei(lines.length(), i => lines[i].utf16_start)
  guard self.scene.accepted_text(id) is Some(map) &&
    self.scene.accepted_node(id) is Some(node) &&
    node.visible_rect().bind(r => r.intersect(rect)) is Some(clip) else {
    return (starts, [])
  }
  let view = map.unmap_rect(clip)
  let data : Array[Int32] = []
  let mut low = 0
  let mut high = lines.length()
  while low < high {
    let mid = (low + high) / 2
    if @engine.visual_line_band(lines, mid).1 <= view.y {
      low = mid + 1
    } else {
      high = mid
    }
  }
  for i in low..<lines.length() {
    let (top, bottom) = @engine.visual_line_band(lines, i)
    if top >= view.y + view.h {
      break
    }
    let line = lines[i]
    let end = if i + 1 < lines.length() { starts[i + 1] } else { text.length() }
    // A line's insertion edge covers its omitted LF, including a preceding CR.
    let stop = if end > line.utf16_start && text[end - 1] == 10 {
      @graphemes.prev_boundary(text, end)
    } else {
      line.utf16_start + line.utf16_len
    }
    let mut p = line.utf16_start
    let mut limit = stop
    // Don't enumerate every glyph in a horizontally clipped source line.
    if line.utf16_len > 2048 && line.width_pt > view.w {
      let x = view.x - line.x_pt
      if shaper.utf16_for_x(sp.shape_id, i, x) is Some(left) &&
        shaper.utf16_for_x(sp.shape_id, i, x + view.w) is Some(right) {
        p = @graphemes.prev_boundary(text, left.min(right)).max(p)
        limit = @graphemes.next_boundary(text, left.max(right)).min(stop)
      }
    }
    while p <= limit {
      let q = if p == stop { p } else { @graphemes.next_boundary(text, p) }
      let spans = if p == q {
        let x = if i >= sp.lines.length() {
          0.0F
        } else {
          shaper.caret_x_for_utf16(sp.shape_id, i, p).unwrap_or(line.width_pt)
        }
        [(x, x + 1.0)]
      } else {
        shaper.line_spans(
          @engine.SpanQuery::new(sp.shape_id, i, p, q.min(stop)),
        )
      }
      for span in spans {
        let box = @nb.Rect::new(
          line.x_pt + span.0,
          top,
          (span.1 - span.0).max(0.5),
          bottom - top,
        )
        if map.map_rect(box).intersect(clip) is Some(r) {
          data.push(p)
          data.push(if p == q { end } else { q })
          // The insertion edge of a right-to-left glyph is its right edge.
          let edge = if p == q {
            r.x
          } else {
            let x = shaper
              .caret_x_for_utf16(sp.shape_id, i, p)
              .unwrap_or(span.0)
            map.map_point(line.x_pt + x, top).0.clamp(min=r.x, max=r.x + r.w)
          }
          for v in [r.x, r.y, r.w, r.h, edge] {
            data.push(v.reinterpret_as_uint().reinterpret_as_int())
          }
        }
      }
      if p == q {
        break
      }
      p = q
    }
  }
  (starts, FixedArray::makei(data.length(), i => data[i]))
}

///|
pub fn SceneDriver::ax_expired(self : SceneDriver) -> Unit {
  self.ax_staged = AxOffers::none()
  self.ax_acked = AxOffers::none()
}

///|
/// The native sink must copy all borrowed data before returning. A negative
/// focus marks a protected field. No part of its value is staged.
pub fn SceneDriver::encode_ax_text_v1(
  self : SceneDriver,
  rev : UInt32,
  baseline : Bool,
  stage : (UInt32, AxText) -> Bool,
) -> FixedArray[Byte]? {
  let mut left = 32 * 1024 * 1024
  let prepare = (node : AxRec) => {
    let pk = node.packed_id
    let id = engine_unpack(pk)
    let st = match self.fields.get(pack_id(id)) {
      Some(Secret(_, _)) => {
        let secret : AxText = {
          id: pk,
          value: "",
          focus: -1,
          upstream: false,
          marks: [],
          lines: [],
          boxes: [],
          splice: (0, 0, 0),
        }
        return if stage(self.ax_staged.rev, secret) { 1 } else { -1 }
      }
      Some(Plain(b, _)) if node.role is (TextField | TextArea | ComboBox(_)) =>
        b.state()
      _ => return 0
    }
    let n = st.text.length()
    if n > (8 * 1024 * 1024).min(left) {
      return 0
    }
    left -= n
    let offer = self.ax_staged.nodes[pk]
    let old = match self.ax_acked.nodes.get(pk) {
      Some(prior) if !baseline && prior.binding == offer.binding => prior.doc
      _ => None
    }
    let (marks, splice) = ax_breaks(st.text, old)
    let (lines, boxes) = self.ax_layout(id, st.text, node.rect)
    let doc : AxText = {
      id: pk,
      value: st.text,
      focus: st.focus,
      upstream: st.affinity is Upstream,
      marks,
      lines,
      boxes,
      splice,
    }
    offer.doc = Some(doc)
    guard stage(self.ax_staged.rev, doc) else { return -1 }
    if n == 0 {
      1
    } else if old is Some(_) && splice == (0, 0, 0) {
      2
    } else {
      3
    }
  }
  self.encode_ax(rev, baseline~, prepare~).map(p => p.0)
}

///|
fn SceneDriver::ax_move_text(
  self : SceneDriver,
  id : @engine.StableId,
  r : AxRequest,
) -> Bool {
  if r.kind == 9 && r.offer.inline_value is Some(published) {
    let value = r.offer.selection_value.unwrap_or(published)
    guard r.span is Some((a, b)) &&
      a >= 0 &&
      b >= a &&
      b <= value.length() &&
      self.fields.get(pack_id(id)) is Some(Plain(buffer, _) as field) &&
      buffer.state.text == value else {
      return false
    }
    let mut i = 0
    for end in [a, b] {
      while i < end {
        i = @graphemes.next_boundary(value, i)
      }
      guard i == end else { return false }
    }
    // Verify the exact replacement before unmark can change history or emit an edit.
    if buffer.is_composing() {
      let run = buffer.marked()
      let start = buffer.state.marked_start
      guard (buffer.multiline || @engine.sanitize_single_line(run) == run) &&
        buffer.plan(start, start + buffer.state.marked_len, run, false).kept ==
        run else {
        return false
      }
    }
    return self.edit_field(field, _ => {
      if buffer.is_composing() {
        buffer.unmark() |> ignore
      }
      buffer.install(buffer.state.apply_pointer_range((a, a), (b, b))) |> ignore
      true
    })
  }
  guard r.offer.doc is Some(doc) &&
    r.span is Some((a, b)) &&
    self.fields.get(pack_id(id)) is Some(Plain(buffer, key)) &&
    !buffer.is_composing() &&
    buffer.state.text == doc.value &&
    a >= 0 &&
    b >= a &&
    b < doc.marks.length() &&
    (doc.marks[a] & b'\x01') != 0 &&
    (doc.marks[b] & b'\x01') != 0 else {
    return false
  }
  if r.kind == 9 {
    return self.edit_field(Plain(buffer, key), _ => {
      buffer.install(buffer.state.apply_pointer_range((a, a), (b, b))) |> ignore
      true
    })
  }
  guard self.input_shaper is Some(shaper) else { return false }
  for at in [b, a] {
    guard self.settled_node(id) is Some({ map, .. }) &&
      self.scene.text_caret_rect(shaper, id, at) is Some(caret) else {
      return false
    }
    let level = map.group()
    let rect = map.within(level).map_rect(caret)
    self.scroll_to_rect(id, { level, rect, }, None) |> ignore
    if a == b {
      break
    }
  }
  true
}

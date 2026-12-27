///|
/// Re-run scroll reveal after an inset change even if the caret did not move.
pub fn SceneDriver::request_caret_reveal(self : SceneDriver) -> Unit {
  if self.focused_overlay_edit() is Some(_) {
    self.overlay_revision = None
    self.wake()
  }
}

///|
/// Processes a full shown-text update between turns for a plain single-line
/// field. A stale, malformed or busy request returns false and is never queued.
/// Read ime_model() back even on success: input policy can correct or refuse
/// the proposed text. Only uncommitted text belongs in the marked range.
pub fn SceneDriver::apply_ime_snapshot(
  self : SceneDriver,
  before : ImeModel,
  after : ImeModel,
) -> Bool {
  guard self.pending_input.is_empty() &&
    !self.consuming &&
    !self.framing &&
    !self.in_frame &&
    !self.settling &&
    !self.submitting &&
    !self.graph.is_busy() else {
    return false
  }
  guard before.session == after.session &&
    before.valid_snapshot() &&
    after.valid_snapshot() else {
    return false
  }
  // Reserve the consumer as in begin_consume, without its queue fallback.
  self.wake()
  self.consuming = true
  guard self.prepare_input(ImeUnmark(before.session)) else {
    self.consuming = false
    return false
  }
  defer self.end_consume()
  guard self.ime_target(before.session) is Some(Plain(b, _) as field) &&
    !b.multiline &&
    self.ime_model() == Some(before) else {
    return false
  }
  if after.marked_len > 0 && self.focus_hook is Some({ wait: Some(_), .. }) {
    self.cancel_continuation()
    // A cancelled key sequence can run application code.
    guard self.ime_target(before.session) is Some(Plain(current, _)) &&
      physical_equal(b, current) &&
      self.ime_model() == Some(before) else {
      return false
    }
  }
  self.edit_field(field, _ => {
    b.install_snapshot(before, after)
    true
  })
}

///|
fn ImeModel::valid_snapshot(self : ImeModel) -> Bool {
  let text = self.text
  fn valid_range(start : Int32, len : Int32) -> Bool {
    start >= 0 &&
    len >= 0 &&
    len <= text.length() - start &&
    @engine.align_utf16_down(text, start) == start &&
    @engine.align_utf16_down(text, start + len) == start + len
  }
  guard self.active &&
    valid_range(self.sel_start, self.sel_len) &&
    (if self.marked_len == 0 {
      self.marked_start == -1
    } else {
      valid_range(self.marked_start, self.marked_len)
    }) else {
    return false
  }
  let mut i = 0
  while i < text.length() {
    let unit = text[i]
    if unit.is_leading_surrogate() {
      i += 1
      guard i < text.length() && text[i].is_trailing_surrogate() else {
        return false
      }
    } else if unit.is_trailing_surrogate() {
      return false
    }
    i += 1
  }
  true
}

///|
/// A surrounding deletion keeps the whole selection and composition, including
/// any committed text between them. None of that text is new filter input.
fn ImeModel::keeps_middle(self : ImeModel, next : ImeModel) -> Bool {
  let shift = self.sel_start - next.sel_start
  guard shift >= 0 &&
    self.sel_len == next.sel_len &&
    self.marked_len == next.marked_len &&
    (self.marked_len == 0 || self.marked_start - next.marked_start == shift) else {
    return false
  }
  let start = if next.marked_len > 0 {
    next.sel_start.min(next.marked_start)
  } else {
    next.sel_start
  }
  let end = (next.sel_start + next.sel_len).max(
    next.marked_start + next.marked_len,
  )
  let tail = next.text.length() - end
  next.text.length() <= self.text.length() - shift &&
  same_units(self.text, 0, next.text, 0, start) &&
  same_units(self.text, start + shift, next.text, start, end - start) &&
  same_units(self.text, self.text.length() - tail, next.text, end, tail)
}

///|
/// Locate the replacement in shown coordinates. Bound the common ends at
/// both marks so a finish in place still offers the entire run to the policy.
fn TextBuffer::snapshot_bounds(
  self : TextBuffer,
  next : ImeModel,
) -> (Int32, Int32, Int32) {
  let prev = self.state
  let old = prev.text
  let text = next.text
  if !prev.has_marked() &&
    next.marked_len == 0 &&
    edit_bounds(prev, {
      ..@engine.TextEditState::new(text~),
      focus: next.sel_start,
    })
    is Some(bounds) {
    return bounds
  }
  let mut start = 0
  let mut e = old.length()
  let mut end = text.length()
  while start < e &&
        start < end &&
        start != prev.marked_start &&
        start != next.marked_start &&
        old[start] == text[start] {
    start += 1
  }
  start = @engine.align_utf16_down(text, start)
  while e > start &&
        end > start &&
        e != prev.marked_start + prev.marked_len &&
        end != next.marked_start + next.marked_len &&
        old[e - 1] == text[end - 1] {
    e -= 1
    end -= 1
  }
  (start, @engine.align_utf16_up(old, e), @engine.align_utf16_up(text, end))
}

///|
fn TextBuffer::install_snapshot(
  self : TextBuffer,
  before : ImeModel,
  after : ImeModel,
) -> Unit {
  if before == after {
    return
  }
  let a = after.sel_start
  let f = a + after.sel_len
  if before.keeps_middle(after) ||
    (
      before.text == after.text &&
      before.marked_start == after.marked_start &&
      before.marked_len == after.marked_len
    ) {
    let replaced = self.replaced
    self.install({
      ..self.state,
      text: after.text,
      anchor: a,
      focus: f,
      marked_start: after.marked_start,
      goal_x_pt: -1.0,
      affinity: Downstream,
    })
    |> ignore
    if after.marked_len > 0 {
      self.replaced = replaced
    }
    return
  }
  let (start, old_end, end) = self.snapshot_bounds(after)
  let limit = self.filter.max_utf16_len.max(
    before.text.length() - before.marked_len,
  )
  let pass = self.filter.admission(limit - start - (after.text.length() - end))
  let ms = after.marked_start
  let me = ms + after.marked_len
  // Splitting the one pass at selection boundaries maps arbitrary carets
  // through dropped characters, truncation and single-line normalization.
  let cuts = [a, f, ms, me, end]
  cuts.sort()
  let out = StringBuilder()
  let mut pos = start
  let mut size = start
  let mut anchor = a
  let mut focus = f
  let mut mark = -1
  let mut marked = ""
  for cut in cuts {
    if cut <= pos || cut > end {
      continue
    }
    let composing = pos >= ms && pos < me
    // A selection boundary inside CRLF must not turn one break into two.
    let skip_lf = pos > start &&
      pos != ms &&
      pos != me &&
      after.text[pos - 1] == 13 &&
      after.text[pos] == 10
    let piece = @engine.sanitize_single_line(
      after.text.unsafe_substring(
        start=if skip_lf { pos + 1 } else { pos },
        end=cut,
      ),
    )
    if composing {
      if pos == ms {
        mark = size
      }
      marked = marked + piece
      size += piece.length()
    } else {
      let kept = pass.take(piece)
      out.write_string(kept)
      size += kept.length()
    }
    if a >= cut {
      anchor = size + (a - cut)
    }
    if f >= cut {
      focus = size + (f - cut)
    }
    pos = cut
  }
  self.rejected += pass.rejected
  let kept = out.to_string()
  if before.marked_len == 0 &&
    after.marked_len == 0 &&
    start < end &&
    kept.is_empty() {
    // A wholly refused insertion leaves the original selection intact.
    return
  }
  let base = @engine.TextEditState::new(
    text=after.text.unsafe_substring(start=0, end=start) +
      kept +
      after.text.unsafe_substring(start=end, end=after.text.length()),
  )
  let next = if mark >= 0 {
    base.apply_set_marked_text(mark, 0, 0, 0, marked, [])
  } else {
    if before.marked_len > 0 {
      self.commits += 1
    }
    base
  }
  let replaced = if before.marked_len > 0 {
    self.replaced
  } else {
    Some((start, old_end))
  }
  self.install({ ..next, anchor, focus, }) |> ignore
  self.replaced = replaced
}

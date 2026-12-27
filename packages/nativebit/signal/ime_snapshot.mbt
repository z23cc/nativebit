///|
/// Re-run scroll reveal after an inset change even if the caret did not move.
pub fn SceneDriver::request_caret_reveal(self : SceneDriver) -> Unit {
  if self.focused_overlay_edit() is Some(overlay) {
    self.overlay_revision = Some(
      RevealRequested(self.ime_session, overlay.text),
    )
    self.wake()
  }
}

///|
/// Processes a full shown-text update between turns for a plain single-line
/// field. A stale, malformed or busy request returns false and is never queued.
/// Read ime_model() back even on success: input policy can correct or refuse
/// the proposed text. Only uncommitted text belongs in the marked range.
/// Supply both ends of the replaced half-open UTF-16 range in before.text
/// for an explicit edit. Otherwise replacements target the mark or selection.
pub fn SceneDriver::apply_ime_snapshot(
  self : SceneDriver,
  before : ImeModel,
  after : ImeModel,
  replace_start~ : Int32 = -1,
  replace_end~ : Int32 = -1,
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
    after.valid_snapshot() &&
    before.snapshot_edit(after, replace_start, replace_end) is Some(edit) else {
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
    b.install_snapshot(before, after, edit)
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
priv enum SnapshotEdit {
  KeepMiddle
  Replace(Int32, Int32, Int32)
}

///|
/// Matching characters can belong to the replacement. Never shrink the range
/// by taking a common prefix or suffix of the two displayed strings.
fn ImeModel::snapshot_edit(
  self : ImeModel,
  next : ImeModel,
  replace_start : Int32,
  replace_end : Int32,
) -> SnapshotEdit? {
  let (start, end) = if replace_start == -1 && replace_end == -1 {
    if (
        self.text == next.text &&
        self.marked_start == next.marked_start &&
        self.marked_len == next.marked_len
      ) ||
      self.keeps_middle(next) {
      return Some(KeepMiddle)
    }
    if self.marked_len > 0 {
      (self.marked_start, self.marked_start + self.marked_len)
    } else {
      (self.sel_start, self.sel_start + self.sel_len)
    }
  } else {
    guard replace_start >= 0 &&
      replace_start <= replace_end &&
      replace_end <= self.text.length() &&
      @engine.align_utf16_down(self.text, replace_start) == replace_start &&
      @engine.align_utf16_down(self.text, replace_end) == replace_end else {
      return None
    }
    (replace_start, replace_end)
  }
  let tail = self.text.length() - end
  let inserted_end = next.text.length() - tail
  guard start <= inserted_end &&
    (
      next.marked_len == 0 ||
      (next.marked_start == start && next.marked_len == inserted_end - start)
    ) &&
    same_units(self.text, 0, next.text, 0, start) &&
    same_units(self.text, end, next.text, inserted_end, tail) else {
    return None
  }
  Some(Replace(start, end, inserted_end))
}

///|
/// Project a selection boundary through one admitted run. Within a run the
/// filter can only drop characters or truncate, so match retained scalars
/// in order, without running the policy again.
fn snapshot_position(
  pos : Int32,
  shown : String,
  start : Int32,
  end : Int32,
  actual : String,
  from : Int32,
  to : Int32,
) -> Int32 {
  if pos <= start {
    return from - (start - pos)
  }
  if pos >= end {
    return to + (pos - end)
  }
  if end - start == to - from {
    return from + (pos - start)
  }
  let prefix = @engine.sanitize_single_line(
    shown.unsafe_substring(start~, end=pos),
  )
  let mut at = from
  for ch in prefix {
    if at == to {
      break
    }
    if actual.get_char(at) == Some(ch) {
      at = @engine.next_code_point(actual, at)
    }
  }
  at
}

///|
fn TextBuffer::install_snapshot(
  self : TextBuffer,
  before : ImeModel,
  after : ImeModel,
  edit : SnapshotEdit,
) -> Unit {
  let a = after.sel_start
  let f = a + after.sel_len
  guard edit is Replace(start, end, inserted_end) else {
    if before == after {
      return
    }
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
  let raw = after.text.unsafe_substring(start~, end=inserted_end)
  let mark = after.marked_len > 0
  if a == inserted_end && a == f && !mark {
    self.commit_range(raw, start, end - start) |> ignore
    return
  }
  // A snapshot may put the caret anywhere, including outside a composition.
  // Use the buffer's plan and install the requested selection with the text.
  let typed = @engine.sanitize_single_line(raw)
  let offered = self.plan(start, end, typed, mark)
  let ms = before.marked_start
  let me = ms + before.marked_len
  // As in TextBuffer::edit, a refused replacement removes only the
  // overlap with the old composition, preserving any committed selection.
  let (lo, hi) = if !mark &&
    !typed.is_empty() &&
    offered.kept.is_empty() &&
    !offered.cut {
    if before.marked_len == 0 {
      self.rejected += offered.rejected
      return
    }
    let left = start.max(ms)
    let right = end.min(me)
    if left < right {
      (left, right)
    } else {
      (start, start)
    }
  } else {
    (start, end)
  }
  let plan = if lo == start && hi == end {
    offered
  } else {
    self.plan(lo, hi, typed, false)
  }
  let base = @engine.TextEditState::new(text=plan.text)
  let next = if mark {
    base.apply_set_marked_text(plan.at, 0, 0, 0, plan.kept, [])
  } else {
    base.apply_insert_text(plan.at, 0, plan.kept)
  }
  let retained_end = plan.at + plan.kept.length()
  fn project(pos : Int32) -> Int32 {
    // Only the pieces of the previous composition outside the replacement
    // can have shrunk on either side. All intervening committed text is fixed.
    if pos < start {
      if plan.at == lo {
        return pos
      }
      let stop = me.min(lo)
      return snapshot_position(
        pos,
        before.text,
        ms,
        stop,
        next.text,
        ms,
        stop - (lo - plan.at),
      )
    }
    if pos > inserted_end {
      let old = end + (pos - inserted_end)
      if before.text.length() - hi == next.text.length() - retained_end {
        return retained_end + (old - hi)
      }
      let from = ms.max(hi)
      let tail = before.text.length() - me
      return snapshot_position(
        old,
        before.text,
        from,
        me,
        next.text,
        retained_end + (from - hi),
        next.text.length() - tail,
      )
    }
    snapshot_position(
      pos,
      after.text,
      start,
      inserted_end,
      next.text,
      plan.at,
      retained_end,
    )
  }
  let replaced = if before.marked_len > 0 {
    self.replaced
  } else {
    Some((start, end))
  }
  self.rejected += plan.rejected
  if before.marked_len > 0 && !mark {
    self.commits += 1
  }
  self.install({ ..next, anchor: project(a), focus: project(f), }) |> ignore
  self.replaced = replaced
}

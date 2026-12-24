///|
/// Where the old lines `start..<end` stand among the new ones. `None` when one of them was changed
/// or deleted, or when something was put between them.
pub fn Diff::follow(self : Diff, start : Int32, end : Int32) -> (Int32, Int32)? {
  guard start >= 0 && start < end && end <= self.old.length() else {
    return None
  }
  let mut shift = 0
  for h in self.hunks {
    if h.old_start >= end {
      break
    }
    if h.old_end > start {
      return None
    }
    shift += h.new_end - h.new_start - (h.old_end - h.old_start)
  }
  Some((start + shift, end + shift))
}

///|
/// The text with the hunks made of the old lines that `old` keeps and then the new ones that `new`
/// keeps, and with what is between the hunks from `base`.
fn Diff::choose(
  self : Diff,
  base : ReadOnlyArray[String],
  old : (Int32) -> Bool,
  new : (Int32) -> Bool,
) -> String {
  let out = StringBuilder()
  // Only the last line of a text can lack its LF. In front of another line it needs one.
  let mut open = false
  let put = (line : String) => {
    if open {
      out.write_char('\n')
    }
    out.write_string(line)
    open = !line.has_suffix("\n")
  }
  let is_old = physical_equal(base, self.old)
  let mut at = 0
  for h in self.hunks {
    let (start, end) = if is_old {
      (h.old_start, h.old_end)
    } else {
      (h.new_start, h.new_end)
    }
    for i in at..<start {
      put(base[i])
    }
    for i in h.old_start..<h.old_end {
      if old(i) {
        put(self.old[i])
      }
    }
    for i in h.new_start..<h.new_end {
      if new(i) {
        put(self.new[i])
      }
    }
    at = end
  }
  for i in at..<base.length() {
    put(base[i])
  }
  out.to_string()
}

///|
fn Diff::touches(
  self : Diff,
  old : (Int32, Int32),
  new : (Int32, Int32),
) -> Bool {
  self.hunks
  .iter()
  .any(h => {
    h.old_start.max(old.0) < h.old_end.min(old.1) ||
    h.new_start.max(new.0) < h.new_end.min(new.1)
  })
}

///|
/// The old text after accepting only the changed lines in these half-open ranges: deleted lines in
/// `old` go, added lines in `new` come, below what is left of the old lines of their hunk. Equal
/// lines in the ranges do not matter. `None` when no line in them changed.
pub fn Diff::accept_lines(
  self : Diff,
  old : (Int32, Int32),
  new : (Int32, Int32),
) -> String? {
  guard self.touches(old, new) else { return None }
  Some(
    self.choose(self.old, i => i < old.0 || i >= old.1, i => {
      i >= new.0 && i < new.1
    }),
  )
}

///|
/// The new text without the added lines in `new` and with the deleted lines in `old` back, above
/// what is left of the new lines of their hunk.
pub fn Diff::revert_lines(
  self : Diff,
  old : (Int32, Int32),
  new : (Int32, Int32),
) -> String? {
  guard self.touches(old, new) else { return None }
  Some(
    self.choose(self.new, i => i >= old.0 && i < old.1, i => {
      i < new.0 || i >= new.1
    }),
  )
}

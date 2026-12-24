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

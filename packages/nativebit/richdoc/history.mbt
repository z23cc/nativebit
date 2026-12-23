///|
/// What a step in the history is. Steps of typing beside each other become one, and so do steps of
/// deleting.
#derive(Eq)
priv enum StepKind {
  Typing
  Deleting
  Compose
  /// What an input rule did to text that was typed.
  Rule
  Other
}

///|
/// A step that can be taken back, or made again.
priv struct Entry {
  /// The edits that do it, the first one first.
  edits : Array[Edit]
  before : Selection
  after : Selection
  kind : StepKind
  at_ms : UInt64
}

///|
let max_entries : Int32 = 200

///|
/// A pause in typing this long starts a new step.
let pause_ms : UInt64 = 500UL

///|
/// This entry and the one right before it as one.
fn Entry::after(self : Entry, last : Entry) -> Entry {
  { ..self, before: last.before, edits: absorb(self.edits, last.edits), }
}

///|
/// The edits `newer` and then `older`, in one edit where text beside text allows it. So a step of
/// typing does not grow by an edit for each key.
fn absorb(newer : Array[Edit], older : Array[Edit]) -> Array[Edit] {
  if newer is [a] && older is [b, .. rest] && a.over(b) is Some(one) {
    [one, ..rest]
  } else {
    [..newer, ..older]
  }
}

///|
/// This edit and then `next` as one edit, when both are in the same text and touch.
fn Edit::over(self : Edit, next : Edit) -> Edit? {
  guard self.from is At(a) &&
    self.to is At(b) &&
    next.from is At(c) &&
    next.to is At(d) &&
    a.text == b.text &&
    a.text == c.text &&
    a.text == d.text &&
    self.inserted.blocks.is_empty() &&
    next.inserted.blocks.is_empty() else {
    return None
  }
  // `self` leaves its text from `a` to `end`, and `next` replaces from `c` to `d` then.
  let end = a.offset + self.inserted.head.length()
  let from_c = c.offset - a.offset
  let grow = self.inserted.head.length() - (b.offset - a.offset)
  if c.offset <= a.offset && d.offset >= end {
    // All that `self` put there goes again.
    let removed = Inlines::concat([
      next.removed.head.slice(0, -from_c),
      self.removed.head,
      next.removed.head.slice(end - c.offset, next.removed.head.length()),
    ])
    Some({
      ..next,
      to: At({ ..d, offset: d.offset - grow, }),
      removed: Slice::text(removed),
    })
  } else if c == d && (c.offset == end || c == a) {
    // Text beside the text of `self`, as when what was deleted key by key comes back.
    let inserted = if c == a {
      [next.inserted.head, self.inserted.head]
    } else {
      [self.inserted.head, next.inserted.head]
    }
    Some({ ..self, inserted: Slice::text(Inlines::concat(inserted)), })
  } else {
    None
  }
}

///|
fn Edit::is_nothing(self : Edit) -> Bool {
  self.from == self.to && self.inserted.is_empty()
}

///|
/// This edit for the document that `other` has changed. Both are for the document before. `None`
/// when `other` took away the block it was in.
fn Edit::rebase(self : Edit, other : Edit) -> Edit? {
  let empty = self.from == self.to
  guard other.move_gap(self.from, !empty) is Some(from) &&
    other.move_gap(self.to, false) is Some(to) else {
    return None
  }
  // When `other` replaced all of it, the two ends have crossed.
  let from = match (from, to) {
    (At(a), At(b)) if a.text == b.text && a.offset > b.offset => to
    _ => from
  }
  Some({ ..self, from, to, })
}

///|
fn Edit::move_gap(self : Edit, gap : Gap, after : Bool) -> Gap? {
  match gap {
    End => Some(End)
    At(pos) =>
      match self.follow(pos, after) {
        (_, true) => None
        (pos, false) => Some(At(pos))
      }
    Before(id) => {
      let has = (blocks : ReadOnlyArray[Block]) => {
        blocks.iter().any(b => b.id == id)
      }
      if !has(self.removed.blocks) || has(self.inserted.blocks) {
        Some(gap)
      } else if self.to is At(_) {
        None
      } else {
        Some(self.to)
      }
    }
  }
}

///|
/// Moves the steps of a stack over an edit that was made after all of them. A step that has lost
/// its place goes, and what it did is then a change like that edit for the older ones. `redo` says
/// that the steps lead from `before` to `after`.
fn rebase_entries(entries : Array[Entry], edit : Edit, redo~ : Bool) -> Unit {
  let mut others = [edit]
  let mut i = entries.length()
  while i > 0 && !others.is_empty() {
    i -= 1
    let entry = entries[i]
    let kept = []
    let now = if redo { entry.before } else { entry.after }
    let now = others.fold(init=now, (at, other) => at.follow(other))
    for step in entry.edits {
      let mut moved : Edit? = Some(step)
      let next = []
      // `other` for the document that has the step, and the step for the one that has `other`.
      for other in others {
        let here = moved
        moved = here.bind(step => step.rebase(other))
        match here {
          Some(step) =>
            if other.rebase(step) is Some(other) {
              next.push(other)
            }
          None => next.push(other)
        }
      }
      match moved {
        Some(step) => {
          kept.push(step)
          others = next
        }
        None => others = [step.inverse(), ..others]
      }
    }
    let then = if redo { entry.after } else { entry.before }
    let then = others.fold(init=then, (at, other) => at.follow(other))
    let (before, after) = if redo { (now, then) } else { (then, now) }
    entries[i] = { ..entry, edits: kept, before, after, }
  }
  entries.retain(entry => !entry.edits.is_empty())
}

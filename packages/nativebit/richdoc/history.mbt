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
  /// What does it, the first one first.
  steps : Array[Step]
  before : Spot
  after : Spot
  kind : StepKind
  at_ms : UInt64
}

///|
/// A selection of another time, and whether its focus was after its anchor then.
priv struct Spot {
  selection : Selection
  forward : Bool
}

///|
fn Blocks::spot(self : Blocks, selection : Selection) -> Spot {
  { selection, forward: self.is_forward(selection), }
}

///|
let max_entries : Int32 = 200

///|
/// A pause in typing this long starts a new step.
let pause_ms : UInt64 = 500UL

///|
/// Whether the document is the same with and without it.
fn Entry::is_nothing(self : Entry) -> Bool {
  self.steps.iter().all(step => step.edit.removed == step.edit.inserted)
}

///|
/// This entry and the one right before it as one.
fn Entry::after(self : Entry, last : Entry) -> Entry {
  { ..self, before: last.before, steps: absorb(self.steps, last.steps), }
}

///|
/// The steps `newer` and then `older`, in one edit where text beside text allows it. So a step of
/// typing does not grow by an edit for each key.
fn absorb(newer : Array[Step], older : Array[Step]) -> Array[Step] {
  if newer is [{ edit: a, delta: None, .. }] &&
    older is [{ edit: b, delta: None, .. }, .. rest] &&
    a.over(b) is Some(one) {
    [Step(one), ..rest]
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
/// Moves a step of the history over the edits `others`, which were made after it, and says what they
/// are for the document before it. With `redo` it leads from `before` to `after`.
fn Entry::rebase(
  self : Entry,
  others : Array[Step],
  redo~ : Bool,
) -> (Entry, Array[Step]) {
  let steps = []
  let mut others = others
  let now = if redo { self.before } else { self.after }
  let now = others.fold(init=now, (spot, other) => spot.after(other))
  for step in self.steps {
    let mut mine : Step? = Some(step)
    let next = []
    for other in others {
      match mine {
        Some(step) => {
          let (step, other) = transform(step, other)
          mine = step
          next.append(other)
        }
        None => next.push(other)
      }
    }
    if mine is Some(step) {
      steps.push(step)
    }
    others = next
  }
  let then = if redo { self.after } else { self.before }
  let then = others.fold(init=then, (spot, other) => spot.after(other))
  let (before, after) = if redo { (now, then) } else { (then, now) }
  ({ ..self, steps, before, after, }, others)
}

///|
fn Spot::after(self : Spot, step : Step) -> Spot {
  { ..self, selection: self.selection.follow(step.edit, self.forward), }
}

///|
/// Moves a stack over the edits that were made after all of it. A step with nothing left to do
/// goes.
fn rebase_entries(
  entries : Array[Entry],
  others : Array[Step],
  redo~ : Bool,
) -> Unit {
  let mut others = others
  let mut i = entries.length()
  while i > 0 && !others.is_empty() {
    i -= 1
    let (entry, rest) = entries[i].rebase(others, redo~)
    entries[i] = entry
    others = rest
  }
  entries.retain(entry => !entry.steps.is_empty())
}

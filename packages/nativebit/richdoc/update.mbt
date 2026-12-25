///|
/// What a change did, for a view that keeps a row for each block and for peers.
///
/// A view brings its rows up to date with `splices` in order, then builds the rows that came and
/// those of `changed` anew from the editor, and then the levels of the rows in `context`. Nothing
/// else of it differs.
pub struct Update {
  /// The blocks with other text, another kind or other levels that kept their row.
  changed : Array[UInt64]
  /// Rows that went and came, as `VarListEdit::Splice` has them: the place, how many go there and
  /// how many come. Each is after the ones before it.
  splices : Array[(Int32, Int32, Int32)]
  /// The rows from the first to before the second whose marker or number may differ, although
  /// nothing of the block did.
  context : (Int32, Int32)?
  /// What peers apply with `Editor::apply_remote`.
  edits : Array[Edit]
  /// Where the text that was put in started, and how many of `edits` had been made then. The others
  /// are what Markdown in it did.
  placed : (Pos, Int32)?
  /// The selection now.
  selection : Selection
  /// An edit of a peer changed the text of a composition, which is over. The host has to drop its
  /// marked text. What it had stays as text that was typed.
  composition_ended : Bool
  /// It ended a composition of which nothing is left, and did nothing else: the document is what it
  /// was before that.
  took_back : Bool
}

///|
/// Where two places are after these edits.
pub fn moved(edits : Array[Edit], places : (Pos, Pos)) -> (Pos, Pos) {
  let now = at => edits.fold(init=at, (at, edit) => edit.map(at, after=false))
  (now(places.0), now(places.1))
}

///|
/// What was changed since a command began.
priv struct Report {
  edits : Array[Edit]
  splices : Array[(Int32, Int32, Int32)]
  changed : Map[UInt64, Unit]
  /// The blocks whose levels the edits may have changed, from the first to after the last.
  mut dirty : (Int32, Int32)?
}

///|
fn Report::Report() -> Report {
  { edits: [], splices: [], changed: Map([]), dirty: None, }
}

///|
fn Report::add(self : Report, splice : Splice) -> Unit {
  let { at, gone, come, } = splice
  let most = gone.length().min(come.length())
  let mut head = 0
  let mut levels = false
  while head < most && gone[head].id == come[head].id {
    levels = levels || gone[head].levels != come[head].levels
    if gone[head] != come[head] {
      self.changed[come[head].id] = ()
    }
    head += 1
  }
  let mut tail = 0
  while tail < most - head &&
        gone[gone.length() - 1 - tail].id == come[come.length() - 1 - tail].id {
    let was = gone[gone.length() - 1 - tail]
    let now = come[come.length() - 1 - tail]
    levels = levels || was.levels != now.levels
    if was != now {
      self.changed[now.id] = ()
    }
    tail += 1
  }
  let went = gone.length() - head - tail
  let came = come.length() - head - tail
  if went > 0 || came > 0 {
    self.splices.push((at + head, went, came))
  }
  let grow = came - went
  let end = at + come.length()
  // What was dirty after the splice has moved with it.
  let moved = (i : Int32) => if i >= at + gone.length() { i + grow } else { i }
  let now = if levels || went > 0 || came > 0 { Some((at, end)) } else { None }
  self.dirty = match (self.dirty, now) {
    (None, now) => now
    (Some((from, to)), None) => Some((from, to))
    (Some((from, to)), Some((a, b))) => Some((from.min(a), moved(to).max(b)))
  }
}

///|
fn Report::done(
  self : Report,
  blocks : Blocks,
  selection : Selection,
  placed~ : (Pos, Int32)?,
  composition_ended~ : Bool,
  took_back~ : Bool,
) -> Update {
  {
    changed: self.changed
    .keys()
    .filter(id => blocks.index.contains(id))
    .collect(),
    splices: self.splices,
    context: self.dirty.bind(dirty => {
      let from = dirty.0.min(blocks.list.length())
      // The block after them may have become the first of its item, or no longer be.
      let mut to = (dirty.1 + 1).min(blocks.list.length())
      while to < blocks.list.length() && !blocks.is_fresh(to) {
        to += 1
      }
      if from < to {
        Some((from, to))
      } else {
        None
      }
    }),
    edits: self.edits,
    placed,
    selection,
    composition_ended,
    took_back,
  }
}

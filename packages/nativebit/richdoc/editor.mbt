///|
/// A document being edited: its blocks, the selection, the style of the next text and the history.
///
/// Everything that changes the document answers with an `Update`, or `None` when it does not apply
/// here. The editor is then exactly as it was. It reads no clock: `at_ms` is a time that only grows.
struct Editor {
  blocks : Blocks
  input_rules : Bool
  undos : Array[Entry]
  redos : Array[Entry]
  mut state : State
  mut work : Work
}

///|
/// What a refused step puts back, apart from the blocks.
priv struct State {
  selection : Selection
  /// The style of the next text, when it was asked for at a caret.
  pending : Style?
  ids : Ids
  compose : Composing?
  /// Whether typing may go on in the last entry of the history.
  open : Bool
  /// Whether that entry is what an input rule did right now.
  rule : Bool
}

///|
/// Text that an input method has not settled. It is in the document already.
priv struct Composing {
  from : Pos
  to : Pos
  text : String
  style : Style
  /// `State::pending` before it.
  pending : Style?
  /// What takes it back. The history gets it when the composition ends.
  entry : Entry
}

///|
/// What is under way. `inverses` takes back the current step, the newest edit last.
priv struct Work {
  report : Report
  mut inverses : Array[Step]
  mut rows : Rows?
  mut touched : Bool
  mut composition_ended : Bool
  /// Stop before the first change, which says that there would be one.
  probe : Bool
}

///|
fn Work::Work(probe~ : Bool = false) -> Work {
  {
    report: Report(),
    inverses: [],
    rows: None,
    touched: false,
    composition_ended: false,
    probe,
  }
}

///|
/// Blocks beside each other that a step changed one by one and that kept their text. They are one
/// edit in the end, for the history and for peers.
priv struct Rows {
  at : Int32
  was : Array[Block]
  now : Array[Block]
  mut to : Gap
  /// The one edit that there was so far.
  mut only : Edit?
}

///|
/// Takes down an edit that was made.
fn Work::note(
  self : Work,
  blocks : Blocks,
  step : Step,
  splice : Splice,
) -> Unit {
  let { at, gone, come, } = splice
  if !splice.keeps_text() {
    self.close_rows()
    self.report.edits.push(step.edit)
    self.inverses.push(step.inverse().widened(blocks))
    return
  }
  if self.rows is Some(rows) &&
    at >= rows.at &&
    at <= rows.at + rows.was.length() {
    for i, block in come {
      let k = at - rows.at + i
      if k < rows.now.length() {
        rows.now[k] = block
      } else {
        rows.was.push(gone[i])
        rows.now.push(block)
        rows.to = blocks.boundary(at + i + 1)
      }
    }
    rows.only = None
    return
  }
  self.close_rows()
  self.rows = Some({
    at,
    was: gone,
    now: come,
    to: blocks.boundary(at + come.length()),
    only: Some(step.edit),
  })
}

///|
fn Work::close_rows(self : Work) -> Unit {
  guard self.rows is Some({ at, was, now, to, only, }) else { return }
  self.rows = None
  let edit = match only {
    Some(edit) => edit
    None => {
      let mut start = 0
      let mut end = was.length()
      while start < end && was[start] == now[start] {
        start += 1
      }
      while end > start && was[end - 1] == now[end - 1] {
        end -= 1
      }
      guard start < end else { return }
      let part = (blocks : Array[Block]) => {
        head: no_inlines,
        blocks: ReadOnlyArray::from_array(blocks[start:end].to_owned()),
      }
      {
        from: Before(was[start].id),
        to: if end < was.length() {
          Before(was[end].id)
        } else {
          to
        },
        removed: part(was),
        inserted: part(now),
        near: { text: was[start].id, offset: 0, },
        start: if at + start == 0 {
          Top
        } else {
          Other
        },
      }
    }
  }
  self.report.edits.push(edit)
  self.inverses.push(Step(edit.inverse()))
}

///|
/// Why a step stops early.
priv suberror Stop {
  /// It does not apply here.
  Refused
  /// It would change something, and that was the question.
  Probed
}

///|
/// An editor with the caret at the start.
///
/// `site` goes into the ids of new blocks and containers. Give each editor of a document that peers
/// share another one, and use a site only in one place at a time. Alone it can stay 0.
///
/// Without `input_rules` Markdown that is typed stays text.
pub fn Editor::new(
  document : Document,
  site~ : UInt32 = 0U,
  input_rules~ : Bool = true,
) -> Editor {
  let blocks = Blocks(document)
  let ids = Ids(site)
  {
    blocks,
    input_rules,
    undos: [],
    redos: [],
    state: {
      selection: blocks.caret_near(0, false),
      pending: None,
      ids: ids.after(blocks.list[:]),
      compose: None,
      open: false,
      rule: false,
    },
    work: Work(),
  }
}

///|
/// The document as a value, to save it. It copies the list of blocks, but not the blocks.
pub fn Editor::document(self : Editor) -> Document {
  { blocks: ReadOnlyArray::from_array(self.blocks.list), }
}

///|
/// How many blocks there are.
pub fn Editor::count(self : Editor) -> Int32 {
  self.blocks.list.length()
}

///|
pub fn Editor::block(self : Editor, i : Int32) -> Block? {
  self.blocks.list.get(i)
}

///|
/// Where the block with this id is.
pub fn Editor::index_of(self : Editor, id : UInt64) -> Int32? {
  self.blocks.find(id)
}

///|
/// The containers around the blocks from `from` to before `to`, one list for each block. It looks
/// at these blocks and at those back to where the list or quote starts that the first is in, so ask
/// for all rows of a screen at once.
pub fn Editor::outline(
  self : Editor,
  from : Int32,
  to : Int32,
) -> Array[Array[OutlineLevel]] {
  self.blocks.outline(from, to)
}

///|
pub fn Editor::selection(self : Editor) -> Selection {
  self.state.selection
}

///|
/// Selects from `anchor` to `focus`, moved to places that the document has. An atom block alone is
/// selected with its places 0 and 1. Nothing happens when a block is not there. A composition ends
/// with what it has.
pub fn Editor::select(self : Editor, anchor : Pos, focus : Pos) -> Unit {
  guard self.blocks.settle(anchor, focus, Start) is Some(selection) &&
    selection != self.state.selection else {
    return
  }
  self.end_compose()
  self.land(selection, None)
}

///|
/// The part of a block that is selected, by its places: for an atom from 0 to 1.
pub fn Editor::selected_in(self : Editor, id : UInt64) -> (Int32, Int32)? {
  guard self.blocks.find(id) is Some(i) else { return None }
  let span = self.blocks.span(self.state.selection)
  if i < span.first || i > span.last {
    return None
  }
  let from = if i == span.first { span.from } else { 0 }
  let to = if i == span.last { span.to } else { self.blocks.list[i].extent() }
  Some((from, to))
}

///|
pub fn Editor::can_undo(self : Editor) -> Bool {
  self.is_composing() || !self.undos.is_empty()
}

///|
pub fn Editor::can_redo(self : Editor) -> Bool {
  !self.is_composing() && !self.redos.is_empty()
}

///|
/// An id for a new block or container. A step that needs one is refused when the site has none left.
fn Editor::fresh_id(self : Editor) -> UInt64 raise Stop {
  guard self.state.ids.next() is Some((id, ids)) else { raise Refused }
  self.state = { ..self.state, ids, }
  id
}

///|
fn Editor::set_selection(self : Editor, selection : Selection) -> Unit {
  self.state = { ..self.state, selection, }
}

///|
fn Editor::set_caret(self : Editor, text : UInt64, offset : Int32) -> Unit {
  let pos : Pos = { text, offset, }
  self.set_selection(self.blocks.settled(Range(pos, pos)))
}

///|
/// Says that the step does something although it may make no edit.
fn Editor::touch(self : Editor) -> Unit raise Stop {
  if self.work.probe {
    raise Probed
  }
  self.work.touched = true
}

///|
/// Makes the edit between two gaps, if it changes something, and moves the selection with it.
fn Editor::edit(
  self : Editor,
  from : Gap,
  to : Gap,
  inserted : Slice,
) -> Unit raise Stop {
  guard self.blocks.fit(from, to, inserted) is Some(edit) else { raise Refused }
  if edit.removed == edit.inserted {
    return
  }
  if self.work.probe {
    raise Probed
  }
  self.make(Step(edit))
}

///|
/// Makes a step whose edit fits.
fn Editor::make(self : Editor, step : Step) -> Unit {
  let { edit, .. } = step
  let was = self.state.selection
  let forward = self.blocks.is_forward(was)
  let splice = self.blocks.apply(edit)
  self.work.report.add(splice)
  self.work.note(self.blocks, step, splice)
  self.set_selection(self.blocks.settled(was.follow(edit, forward)))
}

///|
/// Runs `f`, all of it or nothing. Whether it did something.
fn Editor::attempt(self : Editor, f : () -> Unit raise Stop) -> Bool {
  let was = self.state
  self.work.inverses = []
  self.work.touched = false
  let refused = try f() catch {
    Probed => return true
    Refused => true
  } noraise {
    _ => false
  }
  self.work.close_rows()
  if refused {
    // The report keeps both ways, so it still says how to get from the first list to the last.
    for inverse in self.work.inverses.rev() {
      self.make(inverse)
    }
    self.work.close_rows()
    self.work.inverses = []
    self.state = was
    return false
  }
  let done = !self.work.inverses.is_empty() || self.work.touched
  if !done {
    self.state = was
  }
  done
}

///|
/// What was just done, as a step of the history.
fn Editor::entry(
  self : Editor,
  before : Spot,
  kind : StepKind,
  at_ms : UInt64,
) -> Entry {
  {
    steps: self.work.inverses.rev(),
    before,
    after: self.blocks.spot(self.state.selection),
    kind,
    at_ms,
  }
}

///|
/// The one way into the history. `joins` makes one step of this one and the last. A step that did
/// nothing is none, and after another one there is nothing to make again.
fn Editor::record(self : Editor, entry : Entry, joins~ : Bool = false) -> Unit {
  if entry.steps.iter().all(step => step.edit.removed == step.edit.inserted) {
    return
  }
  self.redos.clear()
  if joins && self.undos.last() is Some(last) {
    self.undos[self.undos.length() - 1] = entry.after(last)
    return
  }
  self.undos.push(entry)
  if self.undos.length() > max_entries {
    ignore(self.undos.remove(0))
  }
}

///|
/// Runs `f` as one step of the history. Whether it did something.
fn Editor::step(
  self : Editor,
  kind : StepKind,
  at_ms : UInt64,
  f : () -> Unit raise Stop,
) -> Bool {
  let was = self.state
  let before = self.blocks.spot(was.selection)
  guard self.attempt(() => {
    self.state = { ..self.state, compose: None, open: false, rule: false, }
    f()
  }) else {
    return false
  }
  if self.work.probe {
    self.state = was
    return true
  }
  if was.compose is Some(composing) {
    self.record(composing.entry)
  }
  if self.work.inverses.is_empty() {
    return true
  }
  let goes_on = kind is (Typing | Deleting)
  self.record(
    self.entry(before, kind, at_ms),
    joins=goes_on &&
      was.open &&
      was.selection is Range(a, b) &&
      a == b &&
      self.undos.last() is Some(last) &&
      last.kind == kind &&
      at_ms >= last.at_ms &&
      at_ms - last.at_ms <= pause_ms,
  )
  self.state = { ..self.state, open: goes_on, rule: kind is Rule, }
  true
}

///|
/// Starts what is one `Update` for the view.
fn Editor::begin(self : Editor) -> Unit {
  self.work = Work()
}

///|
/// What was done since `begin`, when `done`.
fn Editor::finish(self : Editor, done : Bool) -> Update? {
  let work = self.work
  self.work = Work()
  if done {
    Some(
      work.report.done(
        self.blocks,
        self.state.selection,
        work.composition_ended,
      ),
    )
  } else {
    None
  }
}

///|
/// Takes back the last step. While composing that is the composition.
pub fn Editor::undo(self : Editor) -> Update? {
  if self.state.compose is Some(_) {
    self.cancel()
  } else {
    self.replay(self.undos, self.redos, true)
  }
}

///|
/// Makes the step again that was taken back last. While composing there is none.
pub fn Editor::redo(self : Editor) -> Update? {
  if self.is_composing() {
    return None
  }
  self.replay(self.redos, self.undos, false)
}

///|
fn Editor::replay(
  self : Editor,
  from : Array[Entry],
  to : Array[Entry],
  back : Bool,
) -> Update? {
  while from.pop() is Some(entry) {
    self.begin()
    self.replay_steps(entry.steps)
    // After the edits of peers there may be nothing left of a step.
    if !self.work.inverses.is_empty() {
      to.push({ ..entry, steps: self.work.inverses.rev(), })
      let spot = if back { entry.before } else { entry.after }
      self.land(spot.selection, None)
      return self.finish(true)
    }
  }
  None
}

///|
/// Makes steps of the history. Each is for the document that it finds. If one was not, it would be
/// left out.
fn Editor::replay_steps(self : Editor, steps : Array[Step]) -> Unit {
  for step in steps {
    for part in step.split() {
      let { from, to, removed, inserted, .. } = part.edit
      if removed != inserted &&
        self.blocks.fit(from, to, inserted) is Some(fit) &&
        part.edit.is_like(fit) {
        self.make(part)
      }
    }
  }
  self.work.close_rows()
}

///|
/// Sets the selection where no text goes on.
fn Editor::land(self : Editor, selection : Selection, pending : Style?) -> Unit {
  self.state = {
    ..self.state,
    selection: self.blocks.settled(selection),
    pending,
    compose: None,
    open: false,
    rule: false,
  }
}

///|
/// Puts text in for the selection, as a key does. A `range` is replaced in place of the selection,
/// as for a correction by the system. A line break in the text is one that stays in the block. While
/// composing it is `commit`, and `range` does not count.
///
/// Markdown typed at the end of the text takes effect as a step of its own, so that undo, or
/// `Backspace` right after it, gives back what was typed.
pub fn Editor::insert(
  self : Editor,
  text : String,
  range? : (Pos, Pos),
  at_ms~ : UInt64,
) -> Update? {
  if self.state.compose is Some(_) {
    return self.commit(Some(text), at_ms~)
  }
  let text = clean(text)
  self.begin()
  let done = match range {
    Some((from, to)) =>
      self.step(Other, at_ms, () => {
        guard self.blocks.settle(from, to, Exact) is Some(Range(_) as range) else {
          raise Refused
        }
        let span = self.blocks.span(range)
        let style = self.style_for(span, None)
        let (from, to) = self.gaps(span)
        self.cut(from, to, Slice::text(from_clean(text, style)))
      })
    None =>
      self.step(Typing, at_ms, () => {
        if text.is_empty() {
          self.delete_selection()
        } else {
          ignore(self.put(from_clean(text, self.typing_style())))
          self.state = { ..self.state, pending: None, }
        }
      })
  }
  if done && range is None {
    self.apply_rules(at_ms)
  }
  self.finish(done)
}

///|
/// Puts text in for the selection, in one edit, and the caret behind it. Where the text starts.
fn Editor::put(self : Editor, text : Inlines) -> Pos raise Stop {
  self.touch()
  let span = self.blocks.span(self.state.selection)
  let first = self.blocks.list[span.first]
  let (from, to) = self.gaps(span)
  let start : Pos = if first.body.is_text() {
    self.cut(from, to, Slice::text(text))
    { text: first.id, offset: span.from, }
  } else {
    let id = self.fresh_id()
    let block = { ..first, id, body: Paragraph(text), }
    self.cut(from, to, { head: no_inlines, blocks: [block], })
    { text: id, offset: 0, }
  }
  self.set_caret(start.text, start.offset + text.length())
  start
}

///|
/// Takes out what is selected and says where something can go in for it.
fn Editor::start_for_text(self : Editor) -> Pos raise Stop {
  if self.caret() is Some((i, offset)) {
    { text: self.blocks.list[i].id, offset, }
  } else {
    self.put(no_inlines)
  }
}

///|
/// Text of an input method that is not settled yet, in place of the selection or of the text before
/// it. `caret` is what the input method selects in it. A `range` counts only for the first text.
/// Until `commit` the text is in the document, and `is_composing` says that it is better not to save
/// it. No text ends the composition.
pub fn Editor::compose(
  self : Editor,
  text : String,
  caret~ : (Int32, Int32),
  range? : (Pos, Pos),
  at_ms~ : UInt64,
) -> Update? {
  self.begin()
  let done = self.compose_text(clean(text), caret, range, at_ms)
  if done && text.is_empty() {
    self.end_compose()
  }
  self.finish(done)
}

///|
fn Editor::compose_text(
  self : Editor,
  text : String,
  caret : (Int32, Int32),
  range : (Pos, Pos)?,
  at_ms : UInt64,
) -> Bool {
  let was = self.state
  let before = self.blocks.spot(was.selection)
  let mut placed : (Pos, Pos, Style)? = None
  guard self.attempt(() => {
      self.touch()
      let (from, style) = match was.compose {
        Some({ from, to, style, .. }) => {
          self.edit(At(from), At(to), Slice::text(from_clean(text, style)))
          (from, style)
        }
        None => {
          if range is Some((from, to)) {
            guard self.blocks.settle(from, to, Exact) is Some(selection) else {
              raise Refused
            }
            self.set_selection(selection)
          }
          let style = self.typing_style()
          (self.put(from_clean(text, style)), style)
        }
      }
      let place = (offset : Int32) => {
        ..from,
        offset: from.offset + align_down(text, offset),
      }
      self.set_selection(
        self.blocks.settled(Range(place(caret.0), place(caret.1))),
      )
      placed = Some((from, place(text.length()), style))
    }) &&
    placed is Some((from, to, style)) else {
    return false
  }
  let entry = self.entry(before, Compose, at_ms)
  let (entry, pending) = match was.compose {
    Some(composing) => (entry.after(composing.entry), composing.pending)
    None => (entry, was.pending)
  }
  self.state = {
    ..self.state,
    pending: None,
    compose: Some({ from, to, text, style, pending, entry, }),
    open: false,
    rule: false,
  }
  true
}

///|
/// Keeps the text of the composition as one step of the history.
fn Editor::end_compose(self : Editor) -> Unit {
  if self.state.compose is Some(composing) {
    self.state = { ..self.state, compose: None, }
    self.record(composing.entry)
  }
}

///|
/// Ends the composition with this text, or with the one it has, as one step of the history. Without
/// a composition it is `insert`.
pub fn Editor::commit(
  self : Editor,
  text : String?,
  at_ms~ : UInt64,
) -> Update? {
  guard self.state.compose is Some(composing) else {
    return text.bind(text => self.insert(text, at_ms~))
  }
  self.begin()
  let done = match text {
    Some(text) => {
      let text = clean(text)
      let end = text.length()
      self.compose_text(text, (end, end), None, at_ms)
    }
    None => {
      self.set_selection(Range(composing.to, composing.to))
      true
    }
  }
  if done {
    self.end_compose()
    self.apply_rules(at_ms)
  }
  self.finish(done)
}

///|
/// Takes the composition back, with what it replaced. The history does not know of it.
pub fn Editor::cancel(self : Editor) -> Update? {
  guard self.state.compose is Some({ entry, pending, .. }) else { return None }
  self.begin()
  self.replay_steps(entry.steps)
  self.land(entry.before.selection, pending)
  self.finish(true)
}

///|
pub fn Editor::is_composing(self : Editor) -> Bool {
  self.state.compose is Some(_)
}

///|
/// Where the text of the composition starts and ends, to draw a line under it.
pub fn Editor::composition(self : Editor) -> (Pos, Pos)? {
  self.state.compose.map(composing => (composing.from, composing.to))
}

///|
/// Makes the edits of a peer, all of them or none. They are no step of the history. Its steps keep
/// what they did where it still is, so undo takes back only what was done here: nothing that a peer
/// wrote goes with it, and nothing that a peer deleted comes back.
///
/// The edits have to be for the document as it is. One that takes away something else than what is
/// there is refused, and so is one with a place that is not there or with an id that is. That an
/// insertion comes too late cannot be seen: to bring the edits of all peers into one order is up to
/// the app.
///
/// A composition goes on when its text is still as it was. Else it ends with the text that is there
/// now, and `Update::composition_ended` says so.
pub fn Editor::apply_remote(self : Editor, edits : Array[Edit]) -> Update? {
  let was = self.state
  self.begin()
  guard self.attempt(() => {
    self.touch()
    for edit in edits {
      guard self.blocks.fit(edit.from, edit.to, edit.inserted) is Some(fit) &&
        edit.is_like(fit) else {
        raise Refused
      }
      if fit.removed != fit.inserted {
        self.make(Step(fit))
      }
      self.state = {
        ..self.state,
        ids: self.state.ids.after(fit.inserted.blocks[:]),
      }
    }
  }) else {
    return self.finish(false)
  }
  for edit in self.work.report.edits {
    let mut others = [Step(edit)]
    if self.state.compose is Some(composing) {
      let (entry, rest) = composing.entry.rebase(others, redo=false)
      others = rest
      let from = edit.map(composing.from, after=true)
      let to = edit.map(composing.to, after=false)
      self.state = {
        ..self.state,
        compose: Some({ ..composing, entry, from, to, }),
      }
    }
    rebase_entries(self.undos, others, redo=false)
    rebase_entries(self.redos, others, redo=true)
  }
  self.state = { ..self.state, open: false, rule: false, }
  if self.state.compose is Some(composing) {
    let { from, to, text, entry, .. } = composing
    if !self.blocks.has_text(from, to, text) {
      self.state = { ..self.state, compose: None, }
      self.record({ ..entry, kind: Typing, })
      self.work.composition_ended = true
    } else if was.compose is Some({ from: old, .. }) &&
      was.selection is Range(anchor, focus) {
      // At an end of the composition the caret could stay with the text beside that.
      let place = (pos : Pos) => {
        ..from,
        offset: from.offset + pos.offset - old.offset,
      }
      self.set_selection(Range(place(anchor), place(focus)))
    }
  }
  self.finish(true)
}

///|
/// Whether this text is between two places of one block.
fn Blocks::has_text(self : Blocks, from : Pos, to : Pos, text : String) -> Bool {
  guard from.text == to.text &&
    from.offset + text.length() == to.offset &&
    self.find(from.text) is Some(i) else {
    return false
  }
  self.list[i].body.raw_text()[from.offset:to.offset] == text
}

///|
/// Whether both do the same.
fn Edit::is_like(self : Edit, other : Edit) -> Bool {
  self.from == other.from &&
  self.to == other.to &&
  self.removed == other.removed &&
  self.inserted == other.inserted
}

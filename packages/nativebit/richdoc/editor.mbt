///|
/// A document being edited: its blocks, the selection, the style of the next text and the history.
///
/// Everything that changes the document answers with an `Update`, or `None` when it does not apply
/// here. The editor is then exactly as it was. It reads no clock: `at_ms` is a time that only grows.
struct Editor {
  /// The upper half of the ids that this editor makes.
  site : UInt64
  blocks : Blocks
  undos : Array[Entry]
  redos : Array[Entry]
  mut state : State
  mut work : Work
  /// Every id there is, once the serials went round. A file may hold the last one.
  mut taken : Map[UInt64, Unit]?
}

///|
/// What a refused step puts back, apart from the blocks.
priv struct State {
  selection : Selection
  /// The style of the next text, when it was asked for at a caret.
  pending : Style?
  /// The lower half of the last id.
  serial : UInt64
  compose : Composing?
  /// Whether typing may go on in the last entry of the history.
  open : Bool
  /// Whether that entry is what an input rule did right now.
  rule : Bool
}

///|
/// Text that an input method has not settled. It is in the document already, and the last entry of
/// the history takes it back.
priv struct Composing {
  from : Pos
  to : Pos
  style : Style
  /// `State::pending` before it.
  pending : Style?
}

///|
/// What is under way. `inverses` takes back the current step, the newest edit last.
priv struct Work {
  report : Report
  mut inverses : Array[Edit]
  mut touched : Bool
  /// Stop before the first change, which says that there would be one.
  probe : Bool
}

///|
fn Work::Work(probe~ : Bool = false) -> Work {
  { report: Report(), inverses: [], touched: false, probe, }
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
pub fn Editor::new(document : Document, site~ : UInt32 = 0U) -> Editor {
  let blocks = Blocks(document)
  let editor = {
    site: site.to_uint64() << 32,
    blocks,
    undos: [],
    redos: [],
    state: {
      selection: blocks.caret_near(0, false),
      pending: None,
      serial: 0UL,
      compose: None,
      open: false,
      rule: false,
    },
    work: Work(),
    taken: None,
  }
  editor.note_ids(blocks.list[:])
  editor
}

///|
/// Makes no id again that is there.
fn Editor::note_ids(self : Editor, blocks : ArrayView[Block]) -> Unit {
  if self.taken is Some(taken) {
    each_id(blocks, id => taken[id] = ())
    return
  }
  let mut serial = self.state.serial
  each_id(blocks, id => {
    if id >> 32 << 32 == self.site {
      serial = serial.max(id - self.site)
    }
  })
  self.state = { ..self.state, serial, }
}

///|
/// Every id that the document has, or can have again by a step of the history.
fn Editor::all_ids(self : Editor) -> Map[UInt64, Unit] {
  let ids : Map[UInt64, Unit] = Map([])
  let note = (blocks : ArrayView[Block]) => each_id(blocks, id => ids[id] = ())
  note(self.blocks.list[:])
  let note_edits = (edits : Array[Edit]) => {
    for edit in edits {
      note(edit.removed.blocks[:])
      note(edit.inserted.blocks[:])
    }
  }
  note_edits(self.work.inverses)
  for entry in self.undos {
    note_edits(entry.edits)
  }
  for entry in self.redos {
    note_edits(entry.edits)
  }
  ids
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
  guard self.blocks.settle(anchor, focus) is Some(selection) &&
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
  !self.undos.is_empty()
}

///|
pub fn Editor::can_redo(self : Editor) -> Bool {
  !self.redos.is_empty()
}

///|
fn Editor::fresh_id(self : Editor) -> UInt64 {
  let mut serial = self.state.serial
  if serial == last_serial && self.taken is None {
    self.taken = Some(self.all_ids())
  }
  if self.taken is Some(taken) {
    serial = free_serial(taken, self.site, serial)
  } else {
    serial += 1UL
  }
  self.state = { ..self.state, serial, }
  self.site + serial
}

///|
fn Editor::set_selection(self : Editor, selection : Selection) -> Unit {
  self.state = { ..self.state, selection, }
}

///|
fn Editor::set_caret(self : Editor, text : UInt64, offset : Int32) -> Unit {
  let pos : Pos = { text, offset, }
  self.set_selection(Range(pos, pos))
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
  self.make(edit)
}

///|
/// Makes an edit that fits.
fn Editor::make(self : Editor, edit : Edit) -> Unit {
  let splice = self.blocks.apply(edit)
  self.work.report.add(edit, splice)
  self.work.inverses.push(edit.inverse())
  self.set_selection(self.blocks.settled(self.state.selection.follow(edit)))
}

///|
/// Runs `f`, all of it or nothing. Whether it did something.
fn Editor::attempt(self : Editor, f : () -> Unit raise Stop) -> Bool {
  let was = self.state
  self.work.inverses = []
  self.work.touched = false
  let done = try f() catch {
    Probed => true
    Refused => false
  } noraise {
    _ => !self.work.inverses.is_empty() || self.work.touched
  }
  if !done || self.work.probe {
    // The report keeps both ways, so it still says how to get from the first list to the last.
    for inverse in self.work.inverses.rev() {
      self.make(inverse)
    }
    self.work.inverses = []
    self.state = was
  }
  done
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
  guard self.attempt(() => {
    self.state = { ..self.state, compose: None, open: false, rule: false, }
    f()
  }) else {
    return false
  }
  if self.work.probe {
    return true
  }
  if was.compose is Some(_) {
    self.drop_idle_entry()
  }
  if self.work.inverses.is_empty() {
    return true
  }
  let entry = {
    edits: self.work.inverses.rev(),
    before: was.selection,
    after: self.state.selection,
    kind,
    at_ms,
  }
  let goes_on = kind is (Typing | Deleting)
  self.redos.clear()
  if goes_on &&
    was.open &&
    was.selection is Range(a, b) &&
    a == b &&
    self.undos.last() is Some(last) &&
    last.kind == kind &&
    at_ms >= last.at_ms &&
    at_ms - last.at_ms <= pause_ms {
    self.undos[self.undos.length() - 1] = entry.after(last)
  } else {
    self.undos.push(entry)
    if self.undos.length() > max_entries {
      ignore(self.undos.remove(0))
    }
  }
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
    Some(work.report.done(self.blocks, self.state.selection))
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
/// Makes the step again that was taken back last.
pub fn Editor::redo(self : Editor) -> Update? {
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
    self.replay_edits(entry.edits)
    // After the edits of peers there may be nothing left of a step.
    if !self.work.inverses.is_empty() {
      to.push({ ..entry, edits: self.work.inverses.rev(), })
      self.land(if back { entry.before } else { entry.after }, None)
      return self.finish(true)
    }
  }
  None
}

///|
/// Makes the edits of an entry that still fit.
fn Editor::replay_edits(self : Editor, edits : Array[Edit]) -> Unit {
  for edit in edits {
    if self.blocks.fit(edit.from, edit.to, edit.inserted) is Some(edit) {
      self.make(edit)
    }
  }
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
        guard self.blocks.settle(from, to) is Some(Range(_) as range) else {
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
  let done = self.attempt(() => {
    self.touch()
    let (from, style) = match was.compose {
      Some({ from, to, style, .. }) => {
        self.edit(At(from), At(to), Slice::text(from_clean(text, style)))
        (from, style)
      }
      None => {
        if range is Some((from, to)) {
          guard self.blocks.settle(from, to) is Some(selection) else {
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
    self.state = {
      ..self.state,
      selection: Range(place(caret.0), place(caret.1)),
      pending: None,
      compose: Some({
        from,
        to: place(text.length()),
        style,
        pending: if was.compose is Some(compose) {
          compose.pending
        } else {
          was.pending
        },
      }),
      open: false,
      rule: false,
    }
  })
  guard done else { return false }
  let entry = {
    edits: self.work.inverses.rev(),
    before: was.selection,
    after: self.state.selection,
    kind: Compose,
    at_ms,
  }
  if was.compose is Some(_) && self.undos.last() is Some(last) {
    self.undos[self.undos.length() - 1] = entry.after(last)
  } else {
    self.redos.clear()
    self.undos.push(entry)
  }
  true
}

///|
/// Keeps the text of the composition as one step of the history.
fn Editor::end_compose(self : Editor) -> Unit {
  if self.state.compose is Some(_) {
    self.state = { ..self.state, compose: None, }
    self.drop_idle_entry()
  }
}

///|
/// Forgets a composition that left everything as it was.
fn Editor::drop_idle_entry(self : Editor) -> Unit {
  if self.undos.last() is Some(last) &&
    last.edits.iter().all(edit => edit.is_nothing()) {
    ignore(self.undos.pop())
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
  guard self.state.compose is Some(composing) && self.undos.pop() is Some(entry) else {
    return None
  }
  self.begin()
  self.replay_edits(entry.edits)
  self.land(entry.before, composing.pending)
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
/// what they did where it still is, so undo takes back only what was done here.
///
/// The edits have to be for the document as it is. To bring those of several peers into one order is
/// up to the app.
pub fn Editor::apply_remote(self : Editor, edits : Array[Edit]) -> Update? {
  self.begin()
  let made = []
  guard self.attempt(() => {
    self.touch()
    for edit in edits {
      self.edit(edit.from, edit.to, edit.inserted)
      self.note_ids(edit.inserted.blocks[:])
    }
    made.append(self.work.report.edits)
  }) else {
    return self.finish(false)
  }
  for edit in made {
    rebase_entries(self.undos, edit, redo=false)
    rebase_entries(self.redos, edit, redo=true)
    if self.state.compose is Some(composing) {
      let (from, from_gone) = edit.follow(composing.from, true)
      let (to, to_gone) = edit.follow(composing.to, false)
      let compose = if from_gone ||
        to_gone ||
        from.text != to.text ||
        from.offset > to.offset {
        None
      } else {
        Some({ ..composing, from, to, })
      }
      self.state = { ..self.state, compose, }
    }
  }
  self.state = { ..self.state, open: false, rule: false, }
  self.finish(true)
}

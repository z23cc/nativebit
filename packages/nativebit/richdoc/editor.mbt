///|
/// A document being edited: its blocks, the selection, the style of the next text and the history.
///
/// Everything that changes the document answers with an `Update`, or `None` when it does not apply
/// here. The editor is then exactly as it was. It reads no clock: `at_ms` is a time that only grows.
struct Editor {
  /// What commands work on: the document or, while they run with the selection in one cell of a
  /// table, that cell as a document of its own.
  mut blocks : Blocks
  /// The document in that time.
  mut whole : Blocks?
  input_rules : Bool
  smart : @graphemes.SmartQuotes?
  mut locked : Bool
  undos : Array[Entry]
  redos : Array[Entry]
  mut state : State
  mut work : Work
  /// Once `counts` was asked for.
  mut tally : Tally?
  mut most : Int32?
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
  /// What the input method selects in the text, which can be within a character.
  caret : (Int32, Int32)
  style : Style
  /// `State::pending` before it.
  pending : Style?
  /// How many characters more there are with it.
  grown : Int32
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
  mut placed : (Pos, Int32)?
  mut composition_ended : Bool
  /// How many edits had been made when a composition ended of which nothing is left.
  mut took_back : Int32?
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
    placed: None,
    composition_ended: false,
    took_back: None,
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
  // The way back of a step that a peer wrote in has to know that text too.
  if !splice.keeps_text() || !step.cells.is_empty() {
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
        ..no_slice,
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
        cell: None,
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
  smart_quotes? : @graphemes.SmartQuotes,
) -> Editor {
  let blocks = Blocks(document)
  let ids = Ids(site)
  {
    blocks,
    whole: None,
    input_rules,
    smart: smart_quotes,
    locked: false,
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
    tally: None,
    most: None,
  }
}

///|
/// While it is locked, whatever would make an edit here is refused, or would set the style of the
/// next text. Text can be selected, and the edits of peers come in. A composition can only end, and
/// it keeps its text as it is.
pub fn Editor::lock(self : Editor, locked : Bool) -> Unit {
  self.locked = locked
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
/// Where the block with this id is, or the table with this cell.
pub fn Editor::index_of(self : Editor, id : UInt64) -> Int32? {
  self.blocks.holder(id)
}

///|
/// The text of a block or of a cell. `None` for a block that is an atom.
pub fn Editor::text(self : Editor, id : UInt64) -> Inlines? {
  self.blocks.text(id)
}

///|
/// Where a cell is: the block that is its table, and the row and the column there.
pub fn Editor::cell(self : Editor, id : UInt64) -> (Int32, Int32, Int32)? {
  self.blocks.cell(id).map(at => (at.0, at.2, at.3))
}

///|
/// The cells of the table that block `i` is that are selected: the one with the caret, a rectangle,
/// or all of them when the selection goes over the table.
pub fn Editor::cells(self : Editor, i : Int32) -> Area? {
  let selection = self.state.selection
  if self.blocks.area(selection) is Some((table, _, area)) {
    return if i == table { Some(area) } else { None }
  }
  let span = self.blocks.span(selection)
  guard i >= span.first && i <= span.last else { return None }
  self.cells_in(span, i).map(part => part.1)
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
/// The blocks that do not show while the details `is_closed` names are closed: each run as its first
/// block and the one behind it. The block before a run is a summary. It goes through all blocks.
pub fn Editor::hidden(
  self : Editor,
  is_closed : (UInt64) -> Bool,
) -> Array[(Int32, Int32)] {
  let { list, .. } = self.blocks
  let out = []
  let mut i = 0
  while i < list.length() {
    let kept = if i > 0 { shared(list[i - 1], list[i]) } else { 0 }
    let levels = list[i].levels
    i += 1
    for depth in kept..<levels.length() {
      if levels[depth] is Fold(id) && is_closed(id) {
        let end = self.blocks.end_of(i - 1, depth)
        if end > i {
          out.push((i, end))
        }
        i = end
        break
      }
    }
  }
  out
}

///|
/// Those of these quotes, items and details that are neither in the document nor in what an undo or
/// a redo here brings back.
pub fn Editor::lost(self : Editor, ids : Iter[UInt64]) -> Array[UInt64] {
  let left = Map::from_iter(ids.map(id => (id, ())))
  let see = (blocks : Iter[Block]) => {
    for block in blocks {
      for level in block.levels {
        left.remove(level.id())
      }
    }
  }
  see(self.document_blocks().list.iter())
  // The last steps first, as what was turned lately is most often in them.
  for stack in [self.redos, self.undos] {
    for i = stack.length() - 1; i >= 0 && !left.is_empty(); i = i - 1 {
      for step in stack[i].steps {
        see(step.edit.removed.blocks.iter())
        see(step.edit.inserted.blocks.iter())
      }
    }
  }
  left.keys().collect()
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
/// The part of a block that is selected, by its places: for an atom from 0 to 1. With the selection
/// in one cell it is the part of that, and nothing of the table.
pub fn Editor::selected_in(self : Editor, id : UInt64) -> (Int32, Int32)? {
  if self.state.selection is Range(a, b) &&
    self.blocks.has_cells(self.state.selection) {
    guard a.text == id && b.text == id else { return None }
    return Some((a.offset.min(b.offset), a.offset.max(b.offset)))
  }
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
  !self.locked && (self.is_composing() || !self.undos.is_empty())
}

///|
pub fn Editor::can_redo(self : Editor) -> Bool {
  !self.locked && !self.is_composing() && !self.redos.is_empty()
}

///|
/// An id for a new block or container. A step that needs one is refused when the site has none left.
fn Editor::fresh_id(self : Editor) -> UInt64 raise Stop {
  while true {
    guard self.state.ids.next() is Some((id, ids)) else { raise Refused }
    self.state = { ..self.state, ids, }
    if !self.document_blocks().cells.contains(id) {
      return id
    }
  }
  raise Refused
}

///|
fn Editor::document_blocks(self : Editor) -> Blocks {
  self.whole.unwrap_or(self.blocks)
}

///|
/// Lets what works on text run in the cell that a selection is in, up to `leave_cell`. Whether it is
/// in one.
fn Editor::enter_cell(self : Editor, selection : Selection) -> Bool {
  guard selection is Range(from, to) &&
    from.text == to.text &&
    self.blocks.inside(from.text) is Some(cell) else {
    return false
  }
  self.whole = Some(self.blocks)
  self.blocks = cell
  true
}

///|
fn Editor::leave_cell(self : Editor) -> Unit {
  self.blocks = self.document_blocks()
  self.whole = None
}

///|
/// A body with ids for its rows and columns. In place of the table with the id `old` it keeps those
/// that this has.
fn Editor::named(self : Editor, body : Body, old? : Block) -> Body raise Stop {
  guard body is Table(table) else { return body }
  let blocks = self.blocks
  let known : Map[UInt64, Unit] = Map([])
  if old is Some(old) {
    each_id([old], id => known[id] = ())
  }
  let is_old = (table : UInt64) => old is Some(old) && old.id == table
  Table(
    table.named(() => self.fresh_id(), id => known.contains(id), name => {
      match blocks.cells.get(name) {
        Some((table, _, _)) => is_old(table)
        None => blocks.find(name) is None
      }
    }),
  )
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
/// Every step comes by here before it changes something. Under the lock it can only be the selection.
fn Editor::pass(self : Editor, selects~ : Bool) -> Unit raise Stop {
  if self.locked && !selects {
    raise Refused
  }
  if self.work.probe {
    raise Probed
  }
}

///|
/// Says that the step does something although it may make no edit.
fn Editor::touch(self : Editor, selects~ : Bool = false) -> Unit raise Stop {
  self.pass(selects~)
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
  // In a cell is text and nothing else.
  if self.whole is Some(_) &&
    !(edit.from is At(_) && edit.to is At(_) && edit.inserted.blocks.is_empty()) {
    raise Refused
  }
  if edit.removed == edit.inserted {
    return
  }
  self.pass(selects=false)
  self.make(Step(edit))
}

///|
fn Editor::note_cell(
  self : Editor,
  table : UInt64,
  step : Step,
  id : UInt64,
  was : Inlines?,
) -> Unit {
  self.work.close_rows()
  self.work.report.edits.push({ ..step.edit, cell: was, })
  self.work.report.changed[table] = ()
  self.work.inverses.push(step.inverse())
  if self.tally is Some({ changed, .. }) {
    changed[id] = ()
  }
}

///|
/// Makes a step whose edit fits.
fn Editor::make(self : Editor, step : Step) -> Unit {
  let blocks = self.document_blocks()
  let was = self.state.selection
  let forward = blocks.is_forward(was)
  let follow = (edit : Edit) => {
    self.set_selection(blocks.settled(was.follow(edit, forward)))
  }
  if step.edit.from is At(pos) && blocks.inside(pos.text) is Some(cell) {
    let cell = if self.whole is Some(_) { self.blocks } else { cell }
    let was = cell.text(pos.text)
    ignore(cell.apply(step.edit))
    self.note_cell(blocks.write(cell), step, pos.text, was)
    follow(step.edit)
    return
  }
  guard! blocks.place(step.edit.from) is Some(from) &&
    blocks.place(step.edit.to) is Some(to)
  // An edit of the history or of a peer was made beside other blocks.
  let edit = { ..step.edit, near: blocks.near(from, to), }
  let step = { ..step, edit, }
  let splice = blocks.apply(edit)
  self.work.report.add(splice)
  self.work.note(blocks, step, splice)
  self.recount(splice.gone)
  self.recount(splice.come)
  follow(edit)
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
    after: self.document_blocks().spot(self.state.selection),
    kind,
    at_ms,
  }
}

///|
/// The one way into the history. `joins` makes one step of this one and the last. A step that did
/// nothing is none, and after another one there is nothing to make again.
fn Editor::record(self : Editor, entry : Entry, joins~ : Bool = false) -> Unit {
  if entry.is_nothing() {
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
  let trimmed = self.trim_composition()
  let was = self.state
  let before = self.document_blocks().spot(was.selection)
  let size = self.size()
  guard self.attempt(() => {
    self.state = { ..self.state, compose: None, open: false, rule: false, }
    f()
    guard self.over(size) <= 0 else { raise Refused }
  }) else {
    return trimmed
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
/// Starts what is one `Update` for the view, in a cell when `text` is in one.
fn Editor::begin(
  self : Editor,
  text? : Selection,
  probe~ : Bool = false,
) -> Unit {
  self.work = Work(probe~)
  if text is Some(selection) {
    ignore(self.enter_cell(selection))
  }
}

///|
/// What was done since `begin`, when `done`.
fn Editor::finish(self : Editor, done : Bool) -> Update? {
  let work = self.work
  self.work = Work()
  self.leave_cell()
  if done {
    Some(
      work.report.done(
        self.blocks,
        self.state.selection,
        placed=work.placed,
        composition_ended=work.composition_ended,
        took_back=work.took_back == Some(work.report.edits.length()),
      ),
    )
  } else {
    None
  }
}

///|
/// Takes back the last step. While composing that is the composition.
pub fn Editor::undo(self : Editor) -> Update? {
  guard !self.locked else { return None }
  if self.state.compose is Some(_) {
    self.cancel()
  } else {
    self.replay(self.undos, self.redos, true)
  }
}

///|
/// Makes the step again that was taken back last. While composing there is none.
pub fn Editor::redo(self : Editor) -> Update? {
  if self.locked || self.is_composing() {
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
  self.begin(
    text=range.map_or(self.state.selection, range => Range(range.0, range.1)),
  )
  let done = match range {
    Some((from, to)) =>
      self.step(Other, at_ms, () => {
        guard self.blocks.range(from, to) is (Range(_) as range) else {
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
  if self.blocks.has_cells(self.state.selection) {
    return self.fill(text)
  }
  self.put_for(self.blocks.span(self.state.selection), text)
}

///|
fn Editor::put_for(
  self : Editor,
  span : Span,
  text : Inlines,
) -> Pos raise Stop {
  let first = self.blocks.list[span.first]
  let (from, to) = self.gaps(span)
  let start : Pos = if first.body.is_text() {
    self.cut(from, to, Slice::text(text))
    { text: first.id, offset: span.from, }
  } else {
    let id = self.fresh_id()
    let block = { ..first, id, body: Paragraph(text), }
    self.cut(from, to, { ..no_slice, blocks: [block], })
    { text: id, offset: 0, }
  }
  self.set_caret(start.text, start.offset + text.length())
  self.place(start)
  start
}

///|
/// `put` for a rectangle of cells: it clears them and puts the text in the first one.
fn Editor::fill(self : Editor, text : Inlines) -> Pos raise Stop {
  guard self.blocks.area(self.state.selection) is Some((_, table, area)) else {
    raise Refused
  }
  self.edit_cells(table, area, _ => no_inlines)
  let start : Pos = { text: table.cell(area.top, area.left), offset: 0, }
  // An edit of its own, or what starts as the old text would count as that.
  self.edit(At(start), At(start), Slice::text(text))
  self.set_caret(start.text, text.length())
  self.place(start)
  start
}

///|
/// Gives cells of a table other texts, with an edit of the text for each that changes. So what a peer
/// does in them meets it as in a paragraph. Another table in place of this one would only say what
/// the texts are before and after.
fn Editor::edit_cells(
  self : Editor,
  table : Table,
  area : Area,
  f : (Inlines) -> Inlines,
) -> Unit raise Stop {
  for row in area.top..<=area.bottom {
    for column in area.left..<=area.right {
      let was = table.rows[row].texts[column]
      let start : Pos = { text: table.cell(row, column), offset: 0, }
      let end = At({ ..start, offset: was.length(), })
      self.edit(At(start), end, Slice::text(f(was)))
    }
  }
}

///|
fn Editor::place(self : Editor, start : Pos) -> Unit {
  self.work.close_rows()
  self.work.placed = Some((start, self.work.report.edits.length()))
}

///|
/// Puts text in as a host does that edits a copy of the text: all of `places` goes and the text
/// comes where the first of them was, with the caret behind it. What is between two of them stays.
/// A place without length only says where. A composition ends first, with what it has, and with
/// `compose` the text starts another one with that selected in it. It is one step of the history,
/// and Markdown in the text stays text.
pub fn Editor::replace(
  self : Editor,
  places : Array[(Pos, Pos)],
  text : String,
  compose? : (Int32, Int32),
  at_ms~ : UInt64,
) -> Update? {
  let text = clean(text)
  self.begin(
    text=places
      .get(0)
      .map_or(self.state.selection, place => Range(place.0, place.1)),
  )
  let done = match compose {
    Some(caret) => self.compose_text(text, caret, Some(places), at_ms)
    None =>
      self.step(Other, at_ms, () => {
        self.touch()
        ignore(self.put_in(places, text))
      })
  }
  if done && text.is_empty() {
    self.end_compose()
  }
  self.finish(done)
}

///|
/// Puts a text of its own in for each of `places`. Each is within one text, and those of the same
/// text are in order. What is put in has the style and the link of the first character that it is for. All of it is
/// one step of the history, and an edit for each place, so what a peer writes between them stays. A
/// composition ends first, with what it has.
pub fn Editor::replace_each(
  self : Editor,
  places : Array[(Pos, Pos, String)],
  at_ms~ : UInt64,
) -> Update? {
  self.begin()
  let done = self.step(Other, at_ms, () => {
    let trimmed = self.work.report.edits.copy()
    // The last one first, so that the others are where they were.
    for place in places.rev_iter() {
      let (from, to, text) = place
      let (from, to) = moved(trimmed, (from, to))
      guard from.text == to.text && self.blocks.text(from.text) is Some(was) else {
        raise Refused
      }
      let style = was.style_at(from.offset).unwrap_or(plain_style)
      self.edit(At(from), At(to), Slice::text(from_clean(clean(text), style)))
    }
  })
  self.finish(done)
}

///|
/// See `replace`. Where the text starts, and its style.
fn Editor::put_in(
  self : Editor,
  places : Array[(Pos, Pos)],
  text : String,
) -> (Pos, Style) raise Stop {
  let spans : Array[Span] = []
  for place in places {
    let (from, to) = moved(self.work.report.edits, place)
    let selection = self.blocks.range(from, to)
    // It began in the cell of the first place.
    if self.blocks.has_cells(selection) {
      raise Refused
    }
    spans.push(
      if from == to && selection is Atom(_) {
        // Beside the atom and not all of it.
        let { first, .. } = self.blocks.span(selection)
        let offset = from.offset.clamp(min=0, max=1)
        { first, from: offset, last: first, to: offset, }
      } else {
        self.blocks.span(selection)
      },
    )
  }
  guard spans.get(0) is Some(first) else { raise Refused }
  let pos = (i : Int32, offset : Int32) => {
    ({ text: self.blocks.list[i].id, offset, } : Pos)
  }
  let mut from = pos(first.first, first.from)
  let mut to = pos(first.last, first.to)
  // The last one first, so that the others are where they were.
  let rest = spans[1:].to_owned()
  rest.sort_by((a, b) => (b.first, b.from).compare((a.first, a.from)))
  for span in rest {
    let (a, b) = self.gaps(span)
    if self.blocks.fit(a, b, no_slice) is Some(edit) {
      from = edit.map(from, after=false)
      to = edit.map(to, after=false)
      self.cut(a, b, no_slice)
    }
  }
  guard self.blocks.find(from.text) is Some(i) &&
    self.blocks.find(to.text) is Some(j) else {
    raise Refused
  }
  let span : Span = { first: i, from: from.offset, last: j, to: to.offset, }
  let style = self.style_for(span, None)
  if span.is_caret() && text.is_empty() {
    // Beside an atom is no text yet, and none is needed.
    self.set_caret(from.text, from.offset)
    self.place(from)
    return (from, style)
  }
  (self.put_for(span, from_clean(text, style)), style)
}

///|
/// Takes out what is selected and says where something can go in for it.
fn Editor::start_for_text(self : Editor) -> Pos raise Stop {
  if self.blocks.has_cells(self.state.selection) {
    raise Refused
  } else if self.caret() is Some((i, offset)) {
    { text: self.blocks.list[i].id, offset, }
  } else {
    self.put(no_inlines)
  }
}

///|
/// Text of an input method that is not settled yet, in place of the selection or of the text before
/// it. `caret` is what the input method selects in it. Until `commit` the text is in the document,
/// and `is_composing` says that it is better not to save it. No text ends the composition.
pub fn Editor::compose(
  self : Editor,
  text : String,
  caret~ : (Int32, Int32),
  at_ms~ : UInt64,
) -> Update? {
  self.begin(text=self.state.selection)
  let done = self.compose_text(clean(text), caret, None, at_ms)
  if done && text.is_empty() {
    self.end_compose()
  }
  self.finish(done)
}

///|
/// Text for the composition that goes on or, for `places`, for another one.
fn Editor::compose_text(
  self : Editor,
  text : String,
  caret : (Int32, Int32),
  places : Array[(Pos, Pos)]?,
  at_ms : UInt64,
) -> Bool {
  let trimmed = places is Some(_) && self.trim_composition()
  let was = self.state
  let before = self.document_blocks().spot(was.selection)
  let size = self.size()
  let going = if places is None { was.compose } else { None }
  let caret = (align_down(text, caret.0), align_down(text, caret.1))
  let mut placed : (Pos, Style)? = None
  guard self.attempt(() => {
      self.touch()
      let (from, style) = match (going, places) {
        (Some({ from, to, style, .. }), _) => {
          self.edit(At(from), At(to), Slice::text(from_clean(text, style)))
          self.place(from)
          (from, style)
        }
        (None, Some(places)) => self.put_in(places, text)
        (None, None) => {
          let style = self.typing_style()
          (self.put(from_clean(text, style)), style)
        }
      }
      self.set_selection(self.blocks.within(from, caret))
      placed = Some((from, style))
    }) &&
    placed is Some((from, style)) else {
    return trimmed
  }
  let entry = self.entry(before, Compose, at_ms)
  let (entry, pending) = match going {
    Some(composing) => (entry.after(composing.entry), composing.pending)
    None => {
      if was.compose is Some(composing) {
        self.record(composing.entry)
      }
      (entry, was.pending)
    }
  }
  let to = { ..from, offset: from.offset + text.length(), }
  let grown = self.size() - size + going.map_or(0, going => going.grown)
  self.state = {
    ..self.state,
    pending: None,
    compose: Some({ from, to, text, caret, style, pending, grown, entry, }),
    open: false,
    rule: false,
  }
  true
}

///|
/// What an input method selects in a text that starts at `from`.
fn Blocks::within(
  self : Blocks,
  from : Pos,
  caret : (Int32, Int32),
) -> Selection {
  let place = (offset : Int32) => {
    ({ ..from, offset: from.offset + offset, } : Pos)
  }
  self.settled(Range(place(caret.0), place(caret.1)))
}

///|
/// Keeps the text of the composition as one step of the history.
fn Editor::end_compose(self : Editor) -> Unit {
  if self.state.compose is Some(composing) {
    self.state = { ..self.state, compose: None, }
    if composing.entry.is_nothing() {
      self.work.took_back = Some(self.work.report.edits.length())
    }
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
  self.begin(text=self.state.selection)
  let done = match text {
    Some(text) if !self.locked => {
      let text = clean(text)
      let end = text.length()
      self.compose_text(text, (end, end), None, at_ms)
    }
    _ => {
      self.set_caret(composing.to.text, composing.to.offset)
      true
    }
  }
  if done {
    ignore(self.trim_composition())
    self.end_compose()
    self.apply_rules(at_ms)
  }
  self.finish(done)
}

///|
/// Takes the composition back, with what it replaced. The history does not know of it.
pub fn Editor::cancel(self : Editor) -> Update? {
  guard self.state.compose is Some({ entry, pending, .. }) else { return None }
  if self.locked {
    return self.commit(None, at_ms=entry.at_ms)
  }
  self.begin()
  self.replay_steps(entry.steps)
  self.land(entry.before.selection, pending)
  self.work.took_back = Some(self.work.report.edits.length())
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
/// An edit of a table, or in a cell, that others have changed since is not refused. It does to the
/// table of now what it did to its own, without what a peer took away and without taking away what a
/// peer wrote, and that is one table for all who get these edits in this order. When none of the
/// edits has something left to do they are refused.
///
/// A composition goes on when its text is still as it was. Else it ends with the text that is there
/// now, and `Update::composition_ended` says so.
pub fn Editor::apply_remote(self : Editor, edits : Array[Edit]) -> Update? {
  self.begin()
  guard self.attempt(() => {
    self.touch(selects=true)
    let mut done = edits.is_empty()
    for late in edits {
      guard self.blocks.caught_up(late) is Some(edit) else { continue }
      guard self.blocks.fit(edit.from, edit.to, edit.inserted) is Some(fit) &&
        edit.is_like(fit) else {
        raise Refused
      }
      if fit.removed != fit.inserted {
        self.make(Step(fit))
        done = true
      } else {
        done = done || late.removed == late.inserted
      }
      self.state = {
        ..self.state,
        ids: self.state.ids.after(fit.inserted.blocks[:]),
      }
    }
    if !done {
      raise Refused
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
    let { from, to, text, caret, entry, .. } = composing
    if self.blocks.has_text(from, to, text) {
      // At an end of it the caret could stay with the text beside that, which may have changed.
      self.set_selection(self.blocks.within(from, caret))
    } else {
      self.state = { ..self.state, compose: None, }
      self.record({ ..entry, kind: Typing, })
      self.work.composition_ended = true
    }
  }
  self.finish(true)
}

///|
/// The edit with each table that it keeps as that is now, and with what its own change and those since
/// then lead to. The block behind such a table may be another one now. One in a cell is brought to
/// the text of now in the same way, and is `None` when that leaves nothing of it.
fn Blocks::caught_up(self : Blocks, late : Edit) -> Edit? raise Stop {
  if late is { cell: Some(was), from: At(from), to: At(to), .. } {
    guard from.text == to.text &&
      from.offset <= to.offset &&
      late.inserted.blocks.is_empty() &&
      Step(late).in_text(was) is Some(mine) else {
      raise Refused
    }
    guard self.cells.contains(from.text) &&
      self.text(from.text) is Some(now) &&
      now != mine else {
      return None
    }
    if now == was {
      return Some(late)
    }
    return transform(Step(late), text_step(from.text, was, now)).0.map(step => {
      step.edit
    })
  }
  let mut edit = late
  let blocks = late.removed.blocks
  for n, block in blocks {
    guard block.body is Table(_) &&
      self.find(block.id) is Some(i) &&
      self.list[i].body is Table(_) &&
      late.inserted.blocks
      .iter()
      .find_first(one => one.id == block.id && one.body is Table(_))
      is Some(mine) &&
      Piece::Mark(block).merged(Mark(mine), Mark(self.list[i])) is Mark(both) else {
      continue
    }
    let with_block = (slice : Slice, block : Block) => {
      let blocks = slice.blocks
        .iter()
        .map(one => if one.id == block.id { block } else { one })
      { ..slice, blocks: ReadOnlyArray::from_iter(blocks), }
    }
    edit = {
      ..edit,
      to: if n == blocks.length() - 1 {
        self.boundary(i + 1)
      } else {
        edit.to
      },
      removed: with_block(edit.removed, self.list[i]),
      inserted: with_block(edit.inserted, both),
    }
  }
  Some(edit)
}

///|
/// Whether this text is between two places of one block or cell.
fn Blocks::has_text(self : Blocks, from : Pos, to : Pos, text : String) -> Bool {
  from.text == to.text &&
  from.offset + text.length() == to.offset &&
  self.text(from.text) is Some(all) &&
  all.text[from.offset:to.offset] == text
}

///|
/// Whether both do the same.
fn Edit::is_like(self : Edit, other : Edit) -> Bool {
  self.from == other.from &&
  self.to == other.to &&
  self.removed == other.removed &&
  self.inserted == other.inserted
}

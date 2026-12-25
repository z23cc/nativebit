///|
/// Shown for all that is selected when the selection goes over blocks. No text of a document has it
/// and no input method makes it, so the end of the blocks cannot be mistaken for what is typed over
/// them.
let selected_blocks = "\u{2029}"

///|
/// The texts that a host was shown of an editor, as far back as it may still send an edit of one.
/// It keeps the rule of `@signal.HostEdit`.
///
/// A host is shown the block with the caret. Of a selection over blocks it is shown the text before
/// it and the text after it, with `selected_blocks` selected between them. An atom is U+FFFC.
priv struct HostText {
  editor : @richdoc.Editor
  mut session : UInt32
  /// The oldest first. The last one is what the host is to show now.
  views : Array[HostView]
  /// What an assistive technology was told, which has no session.
  told : Array[HostView]
  log : HostLog
}

///|
/// The edits since the views that are still there. A view goes through them when the host names it,
/// so views that nobody asks for cost nothing however much they show.
priv struct HostLog {
  steps : @deque.Deque[(@richdoc.Edit, @richdoc.Kept)]
  /// The number of the first step.
  mut start : Int32
  /// What the steps weigh: one for each, and one for each text that it changed.
  mut weight : Int32
  /// How often a run was taken through a step, or a text of a step was looked at. For the tests.
  work : Ref[Int32]
}

///|
/// The number of the next step.
fn HostLog::end(self : HostLog) -> Int32 {
  self.start + self.steps.length()
}

///|
fn HostLog::add(self : HostLog, edits : Array[@richdoc.Edit]) -> Unit {
  for edit in edits {
    let kept = edit.kept()
    self.steps.push_back((edit, kept))
    self.weight += 1 + kept.changed().count()
  }
}

///|
/// Forgets the steps before `oldest`, and more of them when it is too heavy.
fn HostLog::cut(self : HostLog, oldest : Int32) -> Unit {
  while (self.start < oldest || self.weight > max_host_log) &&
        self.steps.pop_front() is Some((_, kept)) {
    self.start += 1
    self.weight -= 1 + kept.changed().count()
  }
}

///|
/// The runs as they are now, from what they were before step `at`. Each goes only through the steps
/// that changed its text.
fn HostLog::carry(
  self : HostLog,
  runs : Array[HostRun],
  at : Int32,
) -> Array[HostRun] {
  guard at < self.end() else { return runs }
  let lost : Map[Int32, Map[UInt64, Unit]] = Map([])
  let changes : Map[UInt64, Array[Int32]] = Map([])
  // Only a run of a selection over blocks can be a tied one, now or after a step.
  let is_over = runs.any(run => run.over)
  for i in (at - self.start)..<self.steps.length() {
    let (edit, kept) = self.steps[i]
    // A tied run disappears with its cell. Finding a neighbouring cell
    // separately for every such run would scan the whole table each time.
    for block in edit.removed.blocks {
      guard is_over && block.body is Table(table) else { continue }
      let cells = lost.get_or_init(i, () => Map([]))
      for r, _ in table.rows {
        for c, _ in table.columns {
          cells[table.cell(r, c)] = ()
        }
      }
    }
    if lost.get(i) is Some(cells) {
      for block in edit.inserted.blocks {
        guard block.body is Table(table) else { continue }
        for r, _ in table.rows {
          for c, _ in table.columns {
            cells.remove(table.cell(r, c))
          }
        }
      }
    }
    for text in kept.changed() {
      self.work.val += 1
      changes.get_or_init(text, () => []).push(i)
    }
  }
  // Replace-all runs backwards. Once a piece lies beyond the remaining
  // replacements, only their combined change in length can affect it.
  let shifts : Map[Int32, (Int32, Int32)] = Map([])
  for text, steps in changes {
    guard steps.length() > 1 else { continue }
    let mut end = 0
    let mut shift = 0
    for i in steps.rev_iter() {
      let edit = self.steps[i].0
      guard edit.from is At(a) &&
        edit.to is At(b) &&
        a.text == text &&
        b.text == text &&
        a.offset >= end &&
        a.offset < b.offset &&
        edit.removed.blocks.is_empty() &&
        edit.inserted.blocks.is_empty() else {
        break
      }
      end = b.offset
      shift += edit.inserted.head.length() - (b.offset - a.offset)
      shifts[i] = (end, shift)
    }
  }
  let out = []
  for run in runs {
    // What is left to do of it, the first part on top.
    let todo = [(run, 0)]
    while todo.pop() is Some((run, from)) {
      let steps = changes.get(run.text).unwrap_or([])
      let next = match steps.binary_search(from) {
        Ok(next) | Err(next) => next
      }
      guard steps.get(next) is Some(i) else {
        add_run(out, run)
        continue
      }
      if shifts.get(i) is Some((end, shift)) && run.from >= end {
        add_run(out, { ..run, from: run.from + shift, to: run.to + shift, })
        continue
      }
      if run.is_tied() && lost.get(i) is Some(cells) && cells.contains(run.text) {
        continue
      }
      self.work.val += 1
      let (edit, kept) = self.steps[i]
      for part in carried(run, edit, kept).rev_iter() {
        todo.push((part, i + 1))
      }
    }
  }
  out
}

///|
/// A text as the host has it: as it was published, with the edits that the host made in it since.
priv struct HostView {
  generation : UInt64
  /// The blocks of its start and its end.
  blocks : (UInt64, UInt64)
  /// Whether it is a block that is an atom, and the host put no text in its place.
  mut atom : Bool
  mut text : String
  mut selection : (Int32, Int32)
  /// Whether the end of the selection that moves is the first one. A host is not told of that.
  mut backward : Bool
  mut marked : (Int32, Int32)?
  /// Where its characters were in the document before step `at` of the log. There is always one.
  mut runs : Array[HostRun]
  mut at : Int32
}

///|
/// A stretch of a host text and its place, from `from` to `to` in one block. When both are as long,
/// each unit has its own place. Else the stretch is one thing: the label of an atom, what the
/// document did not take in, what others took away, or the start of a selection over blocks.
#derive(Eq)
priv struct HostRun {
  length : Int32
  text : UInt64
  from : Int32
  to : Int32
  /// Whether it is of a selection over blocks. The run of its first block has the length, and those of
  /// the others go with it.
  over : Bool
}

///|
fn HostRun::is_tied(self : HostRun) -> Bool {
  self.over && self.length == 0
}

///|
fn HostText::HostText(editor : @richdoc.Editor) -> HostText {
  let log = { steps: @deque.Deque([]), start: 0, weight: 0, work: Ref(0), }
  let view = HostView::look(editor, 1UL, 0)
  { editor, session: 0U, views: [view], told: [], log, }
}

///|
fn HostView::carry(self : HostView, log : HostLog) -> Unit {
  self.runs = log.carry(self.runs, self.at)
  self.at = log.end()
}

///|
fn HostText::current(self : HostText) -> HostView {
  self.views[self.views.length() - 1]
}

///|
/// What to publish. A host that is told of it in a new session knows no text before it.
fn HostText::mirror(self : HostText, session : UInt32) -> @signal.TextMirror {
  self.attend(session)
  self.current().mirror()
}

///|
fn HostView::mirror(self : HostView) -> @signal.TextMirror {
  let { generation, text, selection, marked, .. } = self
  { text, selection, marked, number: generation << @signal.host_edit_bits, }
}

///|
fn HostView::caret(self : HostView) -> Int32 {
  if self.backward {
    self.selection.0
  } else {
    self.selection.1
  }
}

///|
/// What to tell an assistive technology.
fn HostText::read(self : HostText) -> @signal.TextMirror {
  let last = self.told.last()
  let generation = last.map_or(0UL, last => last.generation)
  let now = HostView::look(self.editor, generation + 1UL, self.log.end())
  if last is Some(last) && last.text == now.text && last.runs == now.runs {
    return { ..now.mirror(), number: last.mirror().number, }
  }
  self.told.push(now)
  if self.told.length() > max_told {
    ignore(self.told.remove(0))
  }
  now.mirror()
}

///|
/// Puts text in for all of a text that `read` gave. `None` when nothing of that is left.
fn HostText::replace(
  self : HostText,
  text : String,
  number : UInt64,
  at_ms : UInt64,
) -> @richdoc.Update? {
  let generation = number >> @signal.host_edit_bits
  guard self.told.iter().find_first(view => view.generation == generation)
    is Some(view) &&
    !view.atom else {
    return None
  }
  view.carry(self.log)
  guard view.runs.iter().any(run => run.from < run.to) ||
    (view.text.is_empty() && self.editor.index_of(view.blocks.0) is Some(_)) else {
    return None
  }
  view.put(self.editor, (0, view.text.length()), Insert(text), at_ms)
}

///|
fn HostText::attend(self : HostText, session : UInt32) -> Unit {
  guard session != self.session else { return }
  self.session = session
  let generation = self.current().generation + 1UL
  self.views.clear()
  self.views.push(HostView::look(self.editor, generation, self.log.end()))
}

///|
/// Takes down what something else than the host did: edits, or a move of the selection. Whether a
/// composition of the host ended with it.
fn HostText::follow(self : HostText, edits : Array[@richdoc.Edit]) -> Bool {
  self.log.add(edits)
  let lost = self.current().marked is Some(_) && !self.editor.is_composing()
  self.settle()
  lost
}

///|
/// Makes an edit of the host. What it did, and whether the host still composes although the editor
/// does not.
fn HostText::apply(
  self : HostText,
  edit : @signal.HostEdit,
  at_ms : UInt64,
) -> (@richdoc.Update?, Bool) {
  let editor = self.editor
  let counts = edit.number > 0UL
  let view = if counts {
    self.attend(edit.session)
    let generation = edit.number >> @signal.host_edit_bits
    // The edits of a session come in order.
    while self.views.length() > 1 && self.views[0].generation < generation {
      ignore(self.views.remove(0))
    }
    if self.views[0].generation == generation {
      Some(self.views[0])
    } else {
      None
    }
  } else {
    Some(self.current())
  }
  if view is Some(view) {
    view.carry(self.log)
  }
  let (change, named, in_view) = match (edit.range, view) {
    (None, _) => (edit.change, None, None)
    (Some(_), None) => return (None, false)
    (Some(range), Some(view)) => view.read(edit.change, range)
  }
  let update = match (named, view, change) {
    (Some(range), Some(view), _) => view.put(editor, range, change, at_ms)
    (_, _, Insert(text)) => editor.insert(text, at_ms~)
    (_, _, Compose(text, caret)) => editor.compose(text, caret~, at_ms~)
    (_, _, Settle) => editor.commit(None, at_ms~)
  }
  let { log, .. } = self
  let was = log.end()
  log.add(update.map_or([], update => update.edits))
  let mut lost = false
  let mut renew = false
  if counts && view is Some(view) {
    // Its own text comes in after the edit that put it in, and before what Markdown in it did.
    let is_there = named is Some(range) && view.is_there(range, change)
    let (before, text, after) = view.take(change, in_view, is_there)
    let (start, made) = update
      .bind(update => update.placed)
      .unwrap_or((editor.selection().focus(), -1))
    let put = if made >= 0 {
      log.carry(put_runs(text, start), was + made)
    } else if !text.is_empty() {
      [gone_run(text.length(), start)]
    } else {
      []
    }
    let runs = []
    for part in [log.carry(before, was), put, log.carry(after, was)] {
      for run in part {
        add_run(runs, run)
      }
    }
    if runs.is_empty() {
      runs.push(gone_run(0, start))
    }
    view.runs = runs
    view.at = log.end()
    lost = view.marked is Some(_) && !editor.is_composing()
    // Long before the numbers of one text could run into those of the next.
    renew = (edit.number & ((1UL << @signal.host_edit_bits) - 1UL)) >
      1UL << (@signal.host_edit_bits - 1)
  }
  self.settle(renew~)
  (update, lost)
}

///|
/// Compares what the host has with what it should have. When the two differ, the text gets another
/// number, and what the host still sends for the one before finds its places in that.
fn HostText::settle(self : HostText, renew~ : Bool = false) -> Unit {
  let { views, told, log, .. } = self
  let last = views.length() - 1
  let had = views[last]
  // The last ones are always as of now, so a cut of the log leaves them.
  had.carry(log)
  if told.last() is Some(view) {
    view.carry(log)
  }
  let has = HostView::look(self.editor, had.generation + 1UL, log.end())
  if !renew && had.is_same(has) {
    views[last] = { ..has, generation: had.generation, }
  } else if had.composes_same(has) {
    had.backward = has.backward
  } else {
    views.push(has)
  }
  if views.length() > max_host_views {
    ignore(views.remove(0))
  }
  let all = [..views, ..told]
  log.cut(all.fold(init=log.end(), (at, view) => at.min(view.at)))
  for list in [views, told] {
    list.retain(view => view.at >= log.start)
  }
}

///|
/// A host is some edits behind. One that is further behind loses only the place of an edit with a
/// range.
let max_host_views = 64

///|
/// Enough for one command that changes each of the 20,000 cells that a table can have. A view that is
/// older than the log is unknown, as one of more than `max_host_views` ago.
let max_host_log = 65536

///|
/// What an assistive technology asks for goes by the last tree that the window took, and that is
/// nearly always the last one it was sent.
let max_told = 4

///|
fn @richdoc.Selection::focus(self : @richdoc.Selection) -> @richdoc.Pos {
  match self {
    Range(_, focus) => focus
    Atom(id) => { text: id, offset: 0, }
  }
}

///|
/// The runs of what a host put in at `start`. The document has the text without some characters.
fn put_runs(text : String, start : @richdoc.Pos) -> Array[HostRun] {
  let out = []
  let mut at = start.offset
  for i in 0..<text.length() {
    let size = if @richdoc.leaves_out(text, i) { 0 } else { 1 }
    add_run(out, {
      length: 1,
      text: start.text,
      from: at,
      to: at + size,
      over: false,
    })
    at += size
  }
  out
}

///|
/// Text that is not in the document, with the place where it would be.
fn gone_run(
  length : Int32,
  pos : @richdoc.Pos,
  over~ : Bool = false,
) -> HostRun {
  { length, text: pos.text, from: pos.offset, to: pos.offset, over, }
}

///|
fn HostRun::is_exact(self : HostRun) -> Bool {
  !self.over && self.length == self.to - self.from
}

///|
/// Adds a run, as a part of the last one when it goes on there.
fn add_run(out : Array[HostRun], run : HostRun) -> Unit {
  if out.last() is Some(last) &&
    last.text == run.text &&
    last.to == run.from &&
    last.is_exact() &&
    run.is_exact() {
    out[out.length() - 1] = {
      ..last,
      length: last.length + run.length,
      to: run.to,
    }
  } else {
    out.push(run)
  }
}

///|
/// What a run is after an edit.
fn carried(
  run : HostRun,
  edit : @richdoc.Edit,
  kept : @richdoc.Kept,
) -> Array[HostRun] {
  let out = []
  let { length, text, from, to, over, } = run
  let went = (offset : Int32) => edit.map({ text, offset, }, after=false)
  let parts = kept.find(text, from, to)
  if parts.is_empty() {
    let pos = went(from)
    // A block of a selection that went has nothing to go with the others.
    if !run.is_tied() || pos.text == text {
      out.push(gone_run(length, pos, over~))
    }
    return out
  }
  let is_exact = run.is_exact()
  let mut at = from
  for i, part in parts {
    let (start, end, pos) = part
    if is_exact && start > at {
      add_run(out, gone_run(start - at, went(at)))
    }
    at = end
    add_run(out, {
      length: if is_exact {
        end - start
      } else if i == 0 {
        length
      } else {
        0
      },
      text: pos.text,
      from: pos.offset,
      to: pos.offset + end - start,
      over,
    })
  }
  if is_exact && at < to {
    add_run(out, gone_run(to - at, went(at)))
  }
  out
}

///|
/// The view with nothing in it yet but the blocks that it is of.
fn HostView::look(
  editor : @richdoc.Editor,
  generation : UInt64,
  at : Int32,
) -> HostView {
  let out = StringBuilder()
  let runs : Array[HostRun] = []
  let done = (
    blocks : (UInt64, UInt64),
    atom,
    selection : (Int32, Int32),
    backward,
    marked : (Int32, Int32)?,
  ) => {
    if runs.is_empty() {
      // Nothing is there, or all of it is selected with other blocks.
      runs.push(gone_run(0, { text: blocks.0, offset: 0, }))
    }
    {
      generation,
      blocks,
      atom,
      text: out.to_string(),
      selection,
      backward,
      marked,
      runs,
      at,
    }
  }
  match editor.selection() {
    Atom(id) => {
      show_part(editor, id, (0, 1), out, runs)
      done((id, id), true, (0, 1), false, None)
    }
    Range(anchor, focus) if anchor.text == focus.text => {
      let id = anchor.text
      show_part(editor, id, (0, 0x7FFF_FFFF), out, runs)
      let at = match editor.shown(id) {
        Some(shown) => (pos : @richdoc.Pos) => shown.from_source(pos.offset)
        None => pos => pos.offset
      }
      let (a, b) = (at(anchor), at(focus))
      let marked = editor.composition().map(range => (at(range.0), at(range.1)))
      done((id, id), false, (a.min(b), a.max(b)), b < a, marked)
    }
    // Cells of one table are one thing, as an atom, with the places of all of them.
    Range({ text: id, .. }, { text: to, .. }) if editor.cell(id)
      is Some((i, _, _)) &&
      editor.cell(to) is Some(_) &&
      editor.cells(i) is Some(area) &&
      editor.block(i) is Some({ body: Table(table), .. }) => {
      out.write_string("\u{FFFC}")
      for row in area.top..<=area.bottom {
        for column in area.left..<=area.right {
          let text = table.cell(row, column)
          runs.push({
            length: if runs.is_empty() {
              1
            } else {
              0
            },
            text,
            from: 0,
            to: editor.text(text).map_or(0, text => text.length()),
            over: true,
          })
        }
      }
      done((id, to), true, (0, 1), false, None)
    }
    Range(anchor, focus) => {
      let place = (pos : @richdoc.Pos) => editor.index_of(pos.text).unwrap_or(0)
      let backward = place(focus) < place(anchor)
      let (from, to) = if backward { (focus, anchor) } else { (anchor, focus) }
      show_part(editor, from.text, (0, from.offset), out, runs)
      let at = runs.fold(init=0, (sum, run) => sum + run.length)
      out.write_string(selected_blocks)
      let last = place(to)
      for i in place(from)..<=last {
        guard editor.block(i) is Some(block) else { continue }
        let is_first = block.id == from.text
        runs.push({
          length: if is_first {
            1
          } else {
            0
          },
          text: block.id,
          from: if is_first {
            from.offset
          } else {
            0
          },
          to: if i == last {
            to.offset
          } else {
            block.extent()
          },
          over: true,
        })
      }
      show_part(editor, to.text, (to.offset, 0x7FFF_FFFF), out, runs)
      done((from.text, to.text), false, (at, at + 1), backward, None)
    }
  }
}

///|
/// Writes the part of a block between two of its places, with its runs.
fn show_part(
  editor : @richdoc.Editor,
  id : UInt64,
  range : (Int32, Int32),
  out : StringBuilder,
  runs : Array[HostRun],
) -> Unit {
  let (from, to) = range
  let add = (text : StringView, a : Int32, b : Int32) => {
    out.write_view(text)
    add_run(runs, {
      length: text.length(),
      text: id,
      from: a,
      to: b,
      over: false,
    })
  }
  guard editor.shown(id) is Some(shown) else {
    if from <= 0 && to >= 1 {
      add("\u{FFFC}", 0, 1)
    }
    return
  }
  let mut source = 0
  for run in shown.runs {
    let text = shown.text[run.start:run.end]
    let start = source
    if run.atom is Some(_) {
      source += 1
      if start >= from && source <= to {
        add(text, start, source)
      }
    } else {
      source += text.length()
      let a = start.max(from)
      let b = source.min(to)
      if a < b {
        add(text[a - start:b - start], a, b)
      }
    }
  }
}

///|
/// Whether both have the same text at the same places. The text alone does not say what is selected
/// with other blocks, or which of two characters that look the same is meant.
fn HostView::is_same(self : HostView, other : HostView) -> Bool {
  self.selection == other.selection &&
  self.marked == other.marked &&
  self.text == other.text &&
  self.runs == other.runs
}

///|
/// Whether both have one composition with the same text and caret. What is around it waits until it
/// is over: a new text would end it on Windows.
fn HostView::composes_same(self : HostView, other : HostView) -> Bool {
  guard self.marked is Some((a, a_end)) && other.marked is Some((b, b_end)) else {
    return false
  }
  self.selection.0 - a == other.selection.0 - b &&
  self.selection.1 - a == other.selection.1 - b &&
  self.text[a:a_end] == other.text[b:b_end]
}

///|
/// What an edit without a range is for.
fn HostView::target(self : HostView) -> (Int32, Int32) {
  self.marked.unwrap_or(self.selection)
}

///|
/// What an edit with a range is for the document, and its range in this text. The first range is
/// `None` when the edit says no more than one that has none.
fn HostView::read(
  self : HostView,
  change : @signal.HostChange,
  range : (Int32, Int32),
) -> (@signal.HostChange, (Int32, Int32)?, (Int32, Int32)?) {
  let range = self.clamp(range)
  let is_target = range == self.target()
  if self.is_there(range, change) && !(is_target && self.marked is Some(_)) {
    return (change, Some(range), Some(range))
  }
  if is_target {
    return (change, None, Some(range))
  }
  match change {
    Insert(text) =>
      match self.typed(range, text) {
        Some(text) => (Insert(text), None, None)
        None => (change, Some(range), Some(range))
      }
    Compose(_, _) => (change, Some(range), Some(range))
    Settle => (change, None, None)
  }
}

///|
/// Whether the edit puts in what is there. Then the characters stay the same, and only the caret
/// moves.
fn HostView::is_there(
  self : HostView,
  range : (Int32, Int32),
  change : @signal.HostChange,
) -> Bool {
  change is Insert(text) && self.text[range.0:range.1] == text
}

///|
fn HostView::clamp(self : HostView, range : (Int32, Int32)) -> (Int32, Int32) {
  let start = range.0.clamp(min=0, max=self.text.length())
  (start, range.1.clamp(min=start, max=self.text.length()))
}

///|
/// What text typed for the target gives the same as `text` for `range`. `None` when that would have
/// to type an atom or blocks: those are still there, so the edit is not for the target.
fn HostView::typed(
  self : HostView,
  range : (Int32, Int32),
  text : String,
) -> String? {
  let (from, to) = self.target()
  let was = self.text
  let now = "\{was[:range.0]}\{text}\{was[range.1:]}"
  let end = now.length() - (was.length() - to)
  guard end >= from && now[:from] == was[:from] && now[end:] == was[to:] else {
    return None
  }
  let typed = now[from:end]
  if typed.contains(selected_blocks) || typed.contains("\u{FFFC}") {
    None
  } else {
    Some(typed.to_owned())
  }
}

///|
/// Makes the edit of a range in the document.
fn HostView::put(
  self : HostView,
  editor : @richdoc.Editor,
  range : (Int32, Int32),
  change : @signal.HostChange,
  at_ms : UInt64,
) -> @richdoc.Update? {
  match change {
    Insert(_) if self.is_there(range, change) => {
      let end = self.place_at(range.1)
      editor.replace([(end, end)], "", at_ms~)
    }
    Insert(text) => editor.replace(self.places(editor, range), text, at_ms~)
    Compose(text, caret) =>
      editor.replace(self.places(editor, range), text, compose=caret, at_ms~)
    Settle => editor.commit(None, at_ms~)
  }
}

///|
/// Where text goes that is put in at an offset: behind the nearest character before it that is still
/// there, or else before the nearest one after it.
fn HostView::place_at(self : HostView, offset : Int32) -> @richdoc.Pos {
  let mut before : @richdoc.Pos? = None
  let mut start = 0
  for run in self.runs {
    let end = start + run.length
    if run.from < run.to {
      if start < offset || (run.is_tied() && start <= offset) {
        let to = if run.is_exact() && offset < end {
          run.from + offset - start
        } else {
          run.to
        }
        before = Some({ text: run.text, offset: to, })
      } else {
        return before.unwrap_or({ text: run.text, offset: run.from, })
      }
    }
    start = end
  }
  before.unwrap_or({ text: self.runs[0].text, offset: self.runs[0].from, })
}

///|
/// The places of what is still there of a range, in the order of the host. Text that is one stretch
/// in the document is one place. Without any it is the one where text would go.
fn HostView::places(
  self : HostView,
  editor : @richdoc.Editor,
  range : (Int32, Int32),
) -> Array[(@richdoc.Pos, @richdoc.Pos)] {
  let (from, to) = range
  let out : Array[(@richdoc.Pos, @richdoc.Pos)] = []
  let mut start = 0
  let mut takes = false
  for run in self.runs {
    let a = start.max(from)
    let b = (start + run.length).min(to)
    if !run.is_tied() {
      takes = a < b
    }
    if takes {
      let part = (offset : Int32) => {
        ({ text: run.text, offset, } : @richdoc.Pos)
      }
      let (first, last) = if run.is_exact() {
        (part(run.from + a - start), part(run.from + b - start))
      } else {
        (part(run.from), part(run.to))
      }
      let before = out.last()
      // The end of the block before it is selected too, if that is still the one before it.
      let first = if run.is_tied() &&
        run.from == 0 &&
        before is Some((_, end)) &&
        editor.index_of(end.text) is Some(i) &&
        editor.index_of(run.text) == Some(i + 1) &&
        editor.block(i) is Some(block) {
        { ..end, offset: block.extent(), }
      } else {
        first
      }
      if before is Some((begin, end)) && end == first {
        out[out.length() - 1] = (begin, last)
      } else {
        out.push((first, last))
      }
    }
    start += run.length
  }
  out.retain(place => place.0 != place.1)
  if out.is_empty() {
    let at = self.place_at(from)
    out.push((at, at))
  }
  out
}

///|
/// Makes the edit in the text as the host did. The runs before what it put in, that text, and the
/// runs after it.
fn HostView::take(
  self : HostView,
  change : @signal.HostChange,
  range : (Int32, Int32)?,
  is_there : Bool,
) -> (Array[HostRun], String, Array[HostRun]) {
  let (from, to) = range.unwrap_or(self.target())
  let (text, caret) = match change {
    Insert(text) => (text, None)
    Compose(text, caret) => (text, Some(caret))
    Settle => {
      if self.marked is Some((_, end)) {
        self.selection = (end, end)
      }
      self.marked = None
      return (self.runs, "", [])
    }
  }
  let length = text.length()
  let was = self.runs
  self.text = "\{self.text[:from]}\{text}\{self.text[to:]}"
  let at = (offset : Int32) => from + offset.clamp(min=0, max=length)
  match caret {
    Some((a, b)) if length > 0 => {
      self.selection = (at(a.min(b)), at(a.max(b)))
      self.marked = Some((from, from + length))
    }
    _ => {
      self.selection = (from + length, from + length)
      self.marked = None
    }
  }
  if is_there {
    return (was, "", [])
  }
  if length > 0 {
    self.atom = false
  }
  let before = []
  let after = []
  let mut start = 0
  let mut takes = false
  for run in was {
    let end = start + run.length
    if !run.is_tied() {
      takes = start < to && from < end
    }
    if !takes {
      (if end <= from { before } else { after }).push(run)
    } else if !run.is_tied() {
      // A piece of a thing that went is of no place. When text only came into it, it is still there,
      // before that.
      let rest = (length : Int32, offset : Int32) => {
        if run.is_exact() {
          let from = run.from + offset
          { ..run, length, from, to: from + length, }
        } else if from == to && offset == 0 {
          { ..run, length, }
        } else {
          { ..run, length, to: run.from, }
        }
      }
      if start < from {
        before.push(rest(from - start, 0))
      }
      if end > to {
        after.push(rest(end - to, to - start))
      }
    }
    start = end
  }
  (before, text, after)
}

///|
/// A document that `Ui::rich_editor` shows and edits. The app keeps it, and every change of the
/// document goes through it: what is typed, commands, and the edits of peers.
///
/// Nothing changes while a frame is in flight. The method says so with `false`.
struct RichEditor {
  driver : @signal.SceneDriver
  doc : @richdoc.Editor
  layer : RichLayer
  host : HostText
  /// Bumped with every change of the document and of the selection.
  rev : @signal.Signal[Int32]
  /// The rows that came and went, for the list of the view.
  log : @signal.Signal[@engine.VarListEditLog]
  mut spell : ((RichRows, UInt64, @signal.NodeHandle) -> Unit)?
  mut view : RichView?
  /// Reactive.
  mut is_read_only : () -> Bool
  /// How many settled values the document had, and whether the composition changed it since the last.
  mut settled : UInt64
  mut unsettled : Bool
  mut rejected : Int32
  mut copy_picture : (
    (@richdoc.Picture) -> Bytes?,
    (@signal.CopyResult) -> Unit,
  )?
  /// What the last press selected, in the order of the document.
  mut held : (@richdoc.Pos, @richdoc.Pos)
  /// The node that has the focus and the input method for it, once it is shown.
  mut field : @engine.StableId?
  mut on_edits : ((Array[@richdoc.Edit]) -> Unit)?
  /// What was typed for a list, see `Ui::rich_menu`.
  asked : @signal.Signal[RichQuestion?]
  /// The newest last. Each follows every change.
  finders : Array[RichFind]
  /// See `@richdoc.read_html`.
  allow : (@richdoc.Claim) -> Bool
}

///|
/// An editor of the document that lives in `scope`. Give each peer of a document its own `site`.
/// Without `input_rules` Markdown and addresses that are typed stay text.
///
/// `allow` says which mentions and blocks of the app a paste may bring in. Any page can put them on
/// the clipboard, so let in only those that the app knows. The others come as their text.
pub fn RichEditor::new(
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  document : @richdoc.Document,
  site~ : UInt32 = 0U,
  input_rules~ : Bool = true,
  smart_quotes? : @signal.SmartQuotes,
  allow~ : (@richdoc.Claim) -> Bool = _ => false,
) -> RichEditor {
  let doc = @richdoc.Editor::new(
    document,
    site~,
    input_rules~,
    smart_quotes?=smart_quotes.map(q => {
      (q.double_open, q.double_close, q.single_open, q.single_close)
    }),
  )
  let start = doc.selection().focus()
  {
    driver,
    doc,
    layer: RichLayer(doc),
    host: HostText(doc),
    rev: scope.signal(0),
    log: scope.signal(@engine.VarListEditLog::empty()),
    view: None,
    spell: None,
    is_read_only: () => false,
    settled: 0UL,
    unsettled: false,
    rejected: 0,
    copy_picture: None,
    held: (start, start),
    field: None,
    on_edits: None,
    asked: scope.signal(None),
    finders: [],
    allow,
  }
}

///|
/// The document now. Reactive.
pub fn RichEditor::document(self : RichEditor) -> @richdoc.Document {
  self.rev.get() |> ignore
  self.doc.document()
}

///|
/// Reactive.
pub fn RichEditor::selection(self : RichEditor) -> @richdoc.Selection {
  self.rev.get() |> ignore
  self.doc.selection()
}

///|
/// How many characters the document has, see `@richdoc.Counts`, or how long its texts are as strings
/// with `utf16`. After the first time only what changes is counted again. Reactive.
pub fn RichEditor::characters(
  self : RichEditor,
  utf16~ : Bool = false,
) -> Int32 {
  self.rev.get() |> ignore
  let { characters, units, .. } = self.doc.counts()
  if utf16 {
    units
  } else {
    characters
  }
}

///|
/// How many words the document has, see `@richdoc.Counts`. Reactive.
pub fn RichEditor::words(self : RichEditor) -> Int32 {
  self.rev.get() |> ignore
  self.doc.counts().words
}

///|
/// Whether text of an input method is not settled yet. It is in the document, but it is better not
/// to save it. Reactive.
pub fn RichEditor::is_composing(self : RichEditor) -> Bool {
  self.rev.get() |> ignore
  self.doc.is_composing()
}

///|
/// The style of the next text, or what all of the selected text has. Reactive.
pub fn RichEditor::style(self : RichEditor) -> @richdoc.Style {
  self.rev.get() |> ignore
  self.doc.style()
}

///|
/// Whether `run` would do something. Reactive.
pub fn RichEditor::can(self : RichEditor, command : @richdoc.Command) -> Bool {
  self.rev.get() |> ignore
  self.open().can(command)
}

///|
/// Reactive.
pub fn RichEditor::can_undo(self : RichEditor) -> Bool {
  self.rev.get() |> ignore
  self.open().can_undo()
}

///|
/// Reactive.
pub fn RichEditor::can_redo(self : RichEditor) -> Bool {
  self.rev.get() |> ignore
  self.open().can_redo()
}

///|
/// How many pastes were refused, for they had more text or more blocks than a document takes in.
/// Nothing was replaced then. Reactive.
pub fn RichEditor::rejected(self : RichEditor) -> Int32 {
  self.rev.get() |> ignore
  self.rejected
}

///|
/// Calls `f` with the edits of each change that was made here, for peers to apply. The edits of a
/// peer do not come back.
pub fn RichEditor::on_edits(
  self : RichEditor,
  f : (Array[@richdoc.Edit]) -> Unit,
) -> Unit {
  self.on_edits = Some(f)
}

///|
/// See `@richdoc.Editor::run`.
pub fn RichEditor::run(
  self : RichEditor,
  command : @richdoc.Command,
  range? : (@richdoc.Pos, @richdoc.Pos),
) -> Bool {
  self.change(doc => doc.run(command, range?, at_ms=self.driver.frame_ms()))
}

///|
pub fn RichEditor::undo(self : RichEditor) -> Bool {
  self.change(doc => doc.undo())
}

///|
pub fn RichEditor::redo(self : RichEditor) -> Bool {
  self.change(doc => doc.redo())
}

///|
/// Selects from `anchor` to `focus`, or puts the caret where the two are one.
pub fn RichEditor::select(
  self : RichEditor,
  anchor : @richdoc.Pos,
  focus : @richdoc.Pos,
) -> Bool {
  guard !self.is_held() else { return false }
  let was = self.doc.selection()
  let mut places = (anchor, focus)
  let _ = self.change(doc => {
    // A step for no place only ends a composition that is over the limit.
    let update = doc.replace_each([], at_ms=self.driver.frame_ms())
    places = @richdoc.moved(update.map_or([], update => update.edits), places)
    update
  })
  self.doc.select(places.0, places.1)
  guard self.doc.selection() != was else { return false }
  self.show(None, self.host.follow([]))
  true
}

///|
/// See `@richdoc.Editor::limit`. For a counter, compare it with `characters`.
pub fn RichEditor::limit(self : RichEditor, most : Int32?) -> Unit {
  self.doc.limit(most)
}

///|
/// Makes the edits that a peer made, which have to be for the document as it is.
pub fn RichEditor::apply_remote(
  self : RichEditor,
  edits : Array[@richdoc.Edit],
) -> Bool {
  self.change(sends=false, doc => doc.apply_remote(edits))
}

///|
fn RichEditor::is_held(self : RichEditor) -> Bool {
  self.driver.graph().is_write_gate_closed()
}

///|
fn RichEditor::is_locked(self : RichEditor) -> Bool {
  self.driver.graph().untrack(self.is_read_only)
}

///|
/// The document for an operation that may write: it refuses while the view is read-only. Reactive.
fn RichEditor::open(self : RichEditor) -> @richdoc.Editor {
  self.doc.lock((self.is_read_only)())
  self.doc
}

///|
/// The way of every change that is not an edit of the host.
fn RichEditor::change(
  self : RichEditor,
  f : (@richdoc.Editor) -> @richdoc.Update?,
  sends~ : Bool = true,
) -> Bool {
  guard !self.is_held() &&
    f(self.driver.graph().untrack(() => self.open())) is Some(update) else {
    return false
  }
  self.show(Some(update), self.host.follow(update.edits), own=sends)
  if sends {
    self.send(update)
  }
  true
}

///|
/// What follows from anything that was done with the document. Without an `update` the selection
/// moved. `lost` says that the host still composes a text that is settled here, and `own` that it was
/// not a peer.
fn RichEditor::show(
  self : RichEditor,
  update : @richdoc.Update?,
  lost : Bool,
  own~ : Bool = true,
) -> Unit {
  let edits = update.map_or([], update => update.edits)
  self.open_ends()
  let splices = self.layer.follow(update)
  // As the ends of a selection.
  self.held = edits.fold(init=self.held, (held, edit) => {
    let (from, to) = held
    (edit.map(from, after=from != to), edit.map(to, after=false))
  })
  if self.asked.peek() is Some(asked) {
    self.asked.set_if_changed(self.still_asked(asked, edits, own~)) |> ignore
  }
  for find in self.finders {
    find.follow(edits)
  }
  let changed = self.unsettled || !edits.is_empty()
  self.unsettled = changed && self.doc.is_composing()
  let kept = changed &&
    !self.unsettled &&
    !(update is Some({ took_back: true, .. }))
  if kept {
    self.settled += 1UL
  }
  if lost && self.field is Some(field) {
    self.driver.composition_ended(field, kept~)
  }
  if !splices.is_empty() {
    // All of them are kept for the list to see, or it would start anew.
    let max_keep = splices.length().max(64)
    self.log.update(log => {
      splices.fold(init=log, (log, splice) => {
        log.push(Splice(splice.0, splice.1, splice.2), max_keep~)
      })
    })
  }
  self.wake()
}

///|
/// The blocks that the selection starts and ends in.
fn RichEditor::end_blocks(self : RichEditor) -> Array[Int32] {
  let ends = match self.doc.selection() {
    Range(a, b) => [a.text, b.text]
    Atom(id) => [id]
  }
  ends.filter_map(id => self.doc.index_of(id))
}

///|
/// Opens the details that the selection starts or ends in, so that both ends always show.
fn RichEditor::open_ends(self : RichEditor) -> Unit {
  let { doc, layer, .. } = self
  guard layer.may_hide() else { return }
  for i in self.end_blocks() {
    for one in doc.outline(i, i + 1)[0] {
      if one.level is Fold(id) && !one.first && layer.is_closed(id) {
        layer.turn(id)
      }
    }
  }
}

///|
/// Opens or closes details. A selection in those that close goes to their summary.
fn RichEditor::turn(self : RichEditor, id : UInt64) -> Unit {
  guard !self.is_held() else { return }
  self.select(self.ends().0, self.ends().1) |> ignore
  let { doc, layer, .. } = self
  let ends = self.end_blocks()
  let was = doc.selection()
  layer.turn(id)
  if layer.is_closed(id) {
    for run in doc.hidden(one => one == id) {
      if ends.any(i => i >= run.0 && i < run.1) &&
        doc.block(run.0 - 1) is Some(summary) {
        let text = if summary.body is Table(table) {
          table.cell(0, 0)
        } else {
          summary.id
        }
        let offset = doc.text(text).map_or(0, text => text.length())
        doc.select({ text, offset, }, { text, offset, })
      }
    }
  }
  self.show(None, self.host.follow([]))
  if doc.selection() != was {
    self.reveal()
  }
}

///|
/// The innermost details around the caret.
fn RichEditor::details_here(self : RichEditor) -> UInt64? {
  guard self.end_blocks() is [.., i] && self.doc.block(i) is Some(block) else {
    return None
  }
  block.levels
  .iter()
  .fold(init=None, (found, level) => {
    if level is Fold(id) {
      Some(id)
    } else {
      found
    }
  })
}

///|
fn RichEditor::send(self : RichEditor, update : @richdoc.Update) -> Unit {
  if self.on_edits is Some(f) && !update.edits.is_empty() {
    f(update.edits)
  }
}

///|
fn RichEditor::wake(self : RichEditor) -> Unit {
  if self.view is Some(view) {
    view.places.changed()
  }
  self.rev.update(n => n + 1)
}

///|
/// Makes a node the field of this editor. Whether it is.
fn RichEditor::adopt(
  self : RichEditor,
  node : @signal.NodeHandle,
  key : UInt64,
) -> Bool {
  guard self.driver.adopt_text_target(node, key, self.target()) else {
    return false
  }
  self.field = Some(node.id())
  node
  .scope()
  .on_cleanup(() => if self.field == Some(node.id()) { self.field = None })
  true
}

///|
/// What the driver has of it for the node that is its field.
fn RichEditor::target(self : RichEditor) -> @signal.TextTarget {
  let doc = self.doc
  let now = () => self.driver.frame_ms()
  {
    mirror: session => self.host.mirror(session),
    edit: edit => {
      // It is told of a refusal as of any text that is not what it has.
      self.driver.graph().untrack(() => self.open()) |> ignore
      let was_composing = doc.is_composing()
      let (update, lost) = self.host.apply(edit, now())
      if update is Some(_) || lost {
        self.show(update, lost)
      }
      if edit.change is Insert(text) && !was_composing && update is Some(_) {
        self.ask(text)
      }
      // The app hears of it once all of it is done.
      if update is Some(update) {
        self.reveal()
        self.send(update)
      }
    },
    chord: ev => self.view.bind(view => view.chord(ev)),
    key: ev => self.key(ev),
    select_all: () => self.run(SelectAll) |> ignore,
    copy: cut => self.copy(cut),
    paste: (clip, bare) => self.paste(clip, bare),
    read: () => self.host.read(),
    replace: (text, number) => {
      self.change(_ => self.host.replace(text, number, now()))
    },
    is_composing: () => doc.is_composing(),
    is_read_only: () => self.is_locked(),
    finish: keep => self.finish(keep),
    revision: () => self.settled,
    overlay: () => self.view.bind(view => view.caret()),
  }
}

///|
/// Ends the composition for the driver, which tells the host itself.
fn RichEditor::finish(self : RichEditor, keep : Bool) -> Unit {
  let doc = self.driver.graph().untrack(() => self.open())
  let update = if keep {
    doc.commit(None, at_ms=self.driver.frame_ms())
  } else {
    doc.cancel()
  }
  if update is Some({ edits, .. } as update) {
    self.host.follow(edits) |> ignore
    self.show(Some(update), false)
    self.send(update)
  }
}

///|
/// Whether it took a selector, or a key without one.
fn RichEditor::key(self : RichEditor, ev : @signal.KeyInput) -> Bool {
  match ev.selector {
    s if s == @engine.sel_delete_backward => self.run(Backspace) |> ignore
    s if s == @engine.sel_delete_forward => self.run(Delete) |> ignore
    s if s == @engine.sel_insert_newline => {
      let shift = (ev.mods & @engine.mod_shift) != 0U
      self.run(if shift { HardBreak } else { Enter }) |> ignore
    }
    _ =>
      return match self.view {
        Some(view) => view.key(ev)
        None => false
      }
  }
  self.reveal()
  true
}

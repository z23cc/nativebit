///|
/// A document that `Ui::rich_editor` shows and edits. The app keeps it, and every change of the
/// document goes through it: what is typed, commands, and the edits of peers.
///
/// Nothing changes while a frame is in flight. The method says so with `false`.
struct RichEditor {
  driver : @signal.SceneDriver
  doc : @richdoc.Editor
  host : HostText
  /// Bumped with every change of the document and of the selection.
  rev : @signal.Signal[Int32]
  /// The rows that came and went, for the list of the view.
  log : @signal.Signal[@engine.VarListEditLog]
  mut view : RichView?
  /// Reactive.
  mut is_read_only : () -> Bool
  /// How many settled values the document had, and whether the composition changed it since the last.
  mut settled : UInt64
  mut unsettled : Bool
  mut rejected : Int32
  /// The node that has the focus and the input method for it, once it is shown.
  mut field : @engine.StableId?
  mut on_edits : ((Array[@richdoc.Edit]) -> Unit)?
}

///|
/// An editor of the document that lives in `scope`. Give each peer of a document its own `site`.
/// Without `input_rules` Markdown that is typed stays text.
pub fn RichEditor::new(
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  document : @richdoc.Document,
  site~ : UInt32 = 0U,
  input_rules~ : Bool = true,
) -> RichEditor {
  let doc = @richdoc.Editor::new(document, site~, input_rules~)
  {
    driver,
    doc,
    host: HostText(doc),
    rev: scope.signal(0),
    log: scope.signal(@engine.VarListEditLog::empty()),
    view: None,
    is_read_only: () => false,
    settled: 0UL,
    unsettled: false,
    rejected: 0,
    field: None,
    on_edits: None,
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
  (command is SelectAll || !(self.is_read_only)()) && self.doc.can(command)
}

///|
/// Reactive.
pub fn RichEditor::can_undo(self : RichEditor) -> Bool {
  self.rev.get() |> ignore
  !(self.is_read_only)() && self.doc.can_undo()
}

///|
/// Reactive.
pub fn RichEditor::can_redo(self : RichEditor) -> Bool {
  self.rev.get() |> ignore
  !(self.is_read_only)() && self.doc.can_redo()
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
  self.change(writes=!(command is SelectAll), doc => {
    doc.run(command, range?, at_ms=self.driver.frame_ms())
  })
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
  self.doc.select(anchor, focus)
  guard self.doc.selection() != was else { return false }
  self.follow([])
  self.wake()
  true
}

///|
/// Makes the edits that a peer made, which have to be for the document as it is.
pub fn RichEditor::apply_remote(
  self : RichEditor,
  edits : Array[@richdoc.Edit],
) -> Bool {
  guard !self.is_held() else { return false }
  guard self.doc.apply_remote(edits) is Some(update) else { return false }
  self.follow(update.edits)
  self.show(update)
  true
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
/// The way of every change that is not an edit of the host.
fn RichEditor::change(
  self : RichEditor,
  f : (@richdoc.Editor) -> @richdoc.Update?,
  writes~ : Bool = true,
) -> Bool {
  guard !self.is_held() &&
    !(writes && self.is_locked()) &&
    f(self.doc) is Some(update) else {
    return false
  }
  self.follow(update.edits)
  self.show(update)
  self.send(update)
  true
}

///|
fn RichEditor::follow(self : RichEditor, edits : Array[@richdoc.Edit]) -> Unit {
  if self.host.follow(edits) {
    self.lose_composition()
  }
}

///|
/// The host still composes a text that is settled here.
fn RichEditor::lose_composition(self : RichEditor) -> Unit {
  if self.field is Some(field) {
    self.driver.composition_ended(field)
  }
}

///|
fn RichEditor::show(self : RichEditor, update : @richdoc.Update) -> Unit {
  let changed = self.unsettled || !update.edits.is_empty()
  self.unsettled = changed && self.doc.is_composing()
  if changed && !self.unsettled && !update.took_back {
    self.settled += 1UL
  }
  if !update.splices.is_empty() {
    // All of them are kept for the list to see, or it would start anew.
    let max_keep = update.splices.length().max(64)
    self.log.update(log => {
      update.splices.fold(init=log, (log, splice) => {
        log.push(Splice(splice.0, splice.1, splice.2), max_keep~)
      })
    })
  }
  self.wake()
}

///|
fn RichEditor::send(self : RichEditor, update : @richdoc.Update) -> Unit {
  if self.on_edits is Some(f) && !update.edits.is_empty() {
    f(update.edits)
  }
}

///|
fn RichEditor::wake(self : RichEditor) -> Unit {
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
      guard !self.is_locked() else { return }
      let (update, lost) = self.host.apply(edit, now())
      if lost {
        self.lose_composition()
      }
      // The app hears of it once all of it is done.
      if update is Some(update) {
        self.show(update)
        self.reveal()
        self.send(update)
      }
    },
    key: ev => self.key(ev),
    select_all: () => self.run(SelectAll) |> ignore,
    copy: cut => {
      let slice = doc.copy()
      guard !slice.is_empty() else { return None }
      if cut {
        self.run(Delete) |> ignore
      }
      Some(@richdoc.write_text(slice))
    },
    paste: text => {
      guard !self.is_locked() else { return }
      let read = @richdoc.read_text(text)
      if read.cut {
        self.rejected += 1
        self.wake()
      } else {
        self.run(Paste(read.to_slice())) |> ignore
        self.reveal()
      }
    },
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
/// Ends the composition here. The host does not hear of it.
fn RichEditor::finish(self : RichEditor, keep : Bool) -> Unit {
  let update = if keep {
    self.doc.commit(None, at_ms=self.driver.frame_ms())
  } else {
    self.doc.cancel()
  }
  if update is Some(update) {
    self.host.follow(update.edits) |> ignore
    self.show(update)
    self.send(update)
  }
}

///|
/// Whether it took a selector or a chord.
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

///|
/// One open buffer. Its editor, with the document text and the undo history, lives in `scope`,
/// which is disposed when the buffer is closed or reloaded.
priv struct Document {
  key : UInt64
  scope : @signal.Scope
  buffer : @widgets.CodeEditor
  mut file : @files.DocumentFile?
  mut confirm_reload : Bool
  mut conflict : Bool
  mut recovered : Bool
  mut error : String
  initial : String
  detached : String
  /// The text the document showed, composition included, when an edit was last noted.
  mut shown : String
  /// The committed text when an edit was last noted.
  mut seen : String
}

///|
fn Document::dirty(self : Document) -> Bool {
  match self.file {
    Some(file) => self.buffer.text() != file.text()
    None => self.conflict || self.buffer.text() != self.initial
  }
}

///|
fn language_of(path : String) -> @widgets.CodeLanguage {
  if path == "" || path.has_suffix(".mbt") {
    MoonBit
  } else {
    PlainText
  }
}

///|
/// A new document owned by its own child scope of the Studio. Typing reaches the editor without
/// passing `update`, so an effect notes each change of the shown text as an edit.
fn Studio::new_document(
  self : Studio,
  text : String,
  language : @widgets.CodeLanguage,
  file : @files.DocumentFile?,
  initial? : String,
  detached? : String,
) -> Document {
  let scope = self.owner.child()
  let buffer = @widgets.CodeEditor::new(self.driver, scope, text, language~)
  let doc : Document = {
    key: self.allocate_key(),
    scope,
    buffer,
    file,
    confirm_reload: false,
    conflict: false,
    recovered: false,
    error: "",
    initial: initial.unwrap_or(text),
    detached: detached.unwrap_or(""),
    shown: buffer.buffer().state().text,
    seen: buffer.text(),
  }
  let key = doc.key
  scope.effect(() => {
    buffer.buffer().display() |> ignore
    scope
    .graph()
    .untrack(() => {
      for path, current in self.documents {
        if current.key == key {
          self.note_edit(path, current)
          break
        }
      }
    })
  })
  doc
}

///|
/// What any edit of a document does to the Studio: it cancels a close confirmation for it, ends a
/// reload confirmation, schedules a recovery checkpoint when the text changed and clears an error
/// that is not a conflict. Repeating it for the same text does nothing. A composition committed
/// as the text it showed changes only the committed text, so both are compared.
fn Studio::note_edit(self : Studio, path : String, doc : Document) -> Unit {
  let shown = doc.buffer.buffer().state().text
  if shown == doc.shown && doc.buffer.text() == doc.seen {
    return
  }
  self.edited(path, doc)
}

///|
fn Studio::edited(self : Studio, path : String, doc : Document) -> Unit {
  if self.pending_close == Some(path) {
    self.cancel_close()
  }
  doc.confirm_reload = false
  let text = doc.buffer.text()
  if text != doc.seen {
    self.recovery.schedule()
  }
  if !doc.conflict {
    doc.error = ""
  }
  doc.shown = doc.buffer.buffer().state().text
  doc.seen = text
  self.touch()
}

///|
fn Studio::open_document(
  self : Studio,
  path : String,
) -> Document raise @files.DocumentError {
  let file = @files.DocumentFile::open(self.root, path)
  self.new_document(file.text(), language_of(path), Some(file))
}

///|
fn document_error(err : @files.DocumentError) -> String {
  match err {
    Conflict => "Save conflict · draft kept"
    InvalidPath | NotRegular => "Unavailable file"
    InvalidText => "Expected UTF-8 text without NUL"
    TooLarge => "Exceeds 128 KiB"
    ReadOnly => "Read-only file"
    Io(_) => "File operation failed"
  }
}

///|
#warnings("-unused_constructor")
priv enum EditorCmd {
  /// The editor operations the Studio drives itself: the smoke run and the tests. `Edit` installs a
  /// whole edit state as the user would type it, composition included.
  Edit(@engine.TextEditState)
  SetQuery(String)
  SetReplacement(String)
  ReplaceAll
  Undo
  Redo
}

///|
fn Studio::apply_editor(self : Studio, doc : Document, cmd : EditorCmd) -> Unit {
  let editor = doc.buffer
  match cmd {
    Edit(state) => {
      let buffer = editor.buffer()
      let prev = buffer.state()
      let committed = state.apply_discard_marked()
      let op = @engine.EditOp::from_diff(
        Replace,
        prev.committed_text(),
        prev.selection_range(),
        committed.text,
        committed.selection_range(),
      )
      guard self.driver.set_edit_state(buffer, committed) ||
        buffer.state() == committed.normalized() else {
        return
      }
      if op is Some(op) {
        editor.record(op)
      }
      if state.has_marked() {
        let (start, end) = state.selection_range()
        let marked = state.text.unsafe_substring(
          start=state.marked_start,
          end=state.marked_start + state.marked_len,
        )
        buffer.set_marked(
          marked,
          sel_start=start - state.marked_start,
          sel_len=end - start,
          clauses=state.marked_clauses,
        )
        |> ignore
      }
    }
    SetQuery(query) => editor.set_query(query) |> ignore
    SetReplacement(text) => editor.set_replacement(text) |> ignore
    ReplaceAll => editor.replace_all() |> ignore
    Undo => editor.undo() |> ignore
    Redo => editor.redo() |> ignore
  }
}

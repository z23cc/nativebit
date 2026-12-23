///|
priv struct RenameChange {
  path : String
  disk : @files.DocumentFile
  after : String
  caret : Int32
}

///|
priv struct RenameRow {
  location : String
  before : String
  after : String
}

///|
priv struct RenamePlan {
  name : String
  files : Array[RenameChange]
  rows : Array[RenameRow]
}

///|
priv struct RenameLookup {
  name : String
  snapshot : RenamePlan?
}

///|
priv enum RenamePhase {
  Closed
  Prompt(String)
  Pending(RenameLookup)
  Preview(RenamePlan)
}

///|
priv struct RenameDialog {
  phase : @signal.Signal[RenamePhase]
  input : @signal.TextBuffer
  mut old : String
  mut at : Int32
}

///|
fn RenameDialog::new(sc : @signal.Scope) -> RenameDialog {
  {
    phase: sc.signal(Closed),
    input: @signal.TextBuffer::new(sc, filter=line_filter()),
    old: "",
    at: 0,
  }
}

///|
fn LanguageSession::close_rename(self : LanguageSession) -> Unit {
  self.cancel_symbol()
  self.rename.phase.set(Closed)
}

///|
fn Studio::begin_rename(
  self : Studio,
  session : LanguageSession,
  doc : Document,
) -> Unit {
  guard self.reference_source_current(doc) else {
    return session.notify("Save or reload this file before renaming")
  }
  let text = doc.buffer.text()
  let (offset, _) = doc.buffer.selection_range()
  guard offset < text.length() else {
    return session.notify("Place the caret inside a name")
  }
  let (a, b) = @engine.word_range_at(text, offset)
  let old = text[a:b].to_owned()
  guard rename_identifier(old) else {
    return session.notify("Place the caret inside a name")
  }
  let dialog = session.rename
  self.driver.reload_text(dialog.input, "") |> ignore
  dialog.old = old
  dialog.at = a
  dialog.phase.set(
    Prompt("Preview changes before applying them to open buffers."),
  )
}

///|
fn Studio::preview_rename(self : Studio, session : LanguageSession) -> Unit {
  let dialog = session.rename
  guard dialog.phase.peek() is Prompt(_) && !dialog.input.is_composing() else {
    return
  }
  let name = dialog.input.text()
  guard rename_identifier(name) &&
    name != dialog.old &&
    (name[0] >= 'A' && name[0] <= 'Z') ==
    (dialog.old[0] >= 'A' && dialog.old[0] <= 'Z') else {
    return dialog.phase.set(
      Prompt("Use a different identifier with the same initial case."),
    )
  }
  guard !session.inbox.offline &&
    self.reference_source_current(self.documents[self.path]) else {
    return dialog.phase.set(
      Prompt("Check the language service and reload the saved source."),
    )
  }
  session.request_rename({ name, snapshot: None, })
}

///|
/// A rename response has no target versions. The first server discovers
/// the target set. Only trust edits repeated by a fresh server started
/// after capturing those files, with the same versions on both sides.
fn LanguageSession::request_rename(
  session : LanguageSession,
  lookup : RenameLookup,
) -> Unit {
  session.reset()
  session.workspace.index_ready = false
  session.workspace.checking = true
  session.status.set("Checking…")
  session.rename.phase.set(Pending(lookup))
  session.query = Some({
    rpc_name: "textDocument/rename",
    revision: session.revision.get(),
    offset: session.rename.at,
    id: None,
    answer: None,
  })
}

///|
fn Studio::rename_disk(self : Studio, path : String) -> @files.DocumentFile? {
  let file = @files.DocumentFile::open(self.root, path) catch {
    _ => return None
  }
  for other, doc in self.documents {
    if other == path {
      guard doc.file is Some(opened) &&
        opened.same_file(file) &&
        opened.version() == file.version() &&
        !doc.dirty() &&
        !doc.buffer.is_composing() &&
        !doc.conflict &&
        doc.text.peek() is Some(_) else {
        return None
      }
    } else if doc.file is Some(other_file) && other_file.same_file(file) {
      return None
    }
  }
  Some(file)
}

///|
/// Keep a bounded excerpt around each occurrence even on very long lines.
fn rename_row(
  path : String,
  range : Json,
  source : String,
  a : Int32,
  b : Int32,
  name : String,
) -> RenameRow {
  let ((line, col), _) = navigation_span(range).unwrap()
  let mut start = a
  let mut end = b
  while start > 0 &&
        a - start < 24 &&
        source[start - 1] != '\n' &&
        source[start - 1] != '\r' {
    start -= 1
  }
  while end < source.length() &&
        end - b < 24 &&
        source[end] != '\n' &&
        source[end] != '\r' {
    end += 1
  }
  let (left, right) = @engine.align_utf16_range_outward(source, start, end)
  {
    location: "\{path}:\{line+1}:\{col+1}",
    before: source[left:right].to_owned(),
    after: source[left:a].to_owned() + name + source[b:right].to_owned(),
  }
}

///|
fn Studio::rename_plan(
  self : Studio,
  session : LanguageSession,
  answer : Json,
  name : String,
) -> RenamePlan? {
  guard rename_edits(session.root, answer, name) is Some(files) else {
    return None
  }
  let dialog = session.rename
  let changes : Array[RenameChange] = []
  let rows = []
  let mut found = false
  let mut count = self.documents.length()
  for file in files {
    let path = file.path
    if !self.documents.contains(path) {
      count += 1
    }
    guard count <= 17 &&
      self.rename_disk(path) is Some(disk) &&
      !changes.any(change => change.disk.same_file(disk)) else {
      return None
    }
    let source = disk.text()
    guard renamed_text(source, file, dialog.old, name) is Some(after) &&
      @utf8.encode(after).length() <= 131072 else {
      return None
    }
    let mut caret = 0
    for i, range in file.ranges {
      let (a, b) = definition_range(source, range).unwrap()
      if path == self.path && a == dialog.at {
        found = true
        caret = a + i * (name.length() - dialog.old.length())
      }
      rows.push(rename_row(path, range, source, a, b, name))
    }
    changes.push({ path, disk, after, caret, })
  }
  if found {
    Some({ name, files: changes, rows, })
  } else {
    None
  }
}

///|
fn Studio::receive_rename(
  self : Studio,
  session : LanguageSession,
  answer : Json,
) -> Unit {
  let dialog = session.rename
  guard dialog.phase.peek() is Pending(lookup) else { return }
  guard self.rename_plan(session, answer, lookup.name) is Some(plan) else {
    return dialog.phase.set(
      Prompt("Cannot preview. Check the symbol, saved files and buffer limit."),
    )
  }
  guard lookup.snapshot is Some(previous) else {
    return session.request_rename({ ..lookup, snapshot: Some(plan), })
  }
  if !same_rename(previous, plan) {
    return dialog.phase.set(
      Prompt("Files changed during lookup. Preview again."),
    )
  }
  dialog.phase.set(Preview(plan))
}

///|
fn same_rename(before : RenamePlan, after : RenamePlan) -> Bool {
  guard before.files.length() == after.files.length() else { return false }
  for i, file in before.files {
    let current = after.files[i]
    guard file.path == current.path &&
      file.disk.same_file(current.disk) &&
      file.disk.version() == current.disk.version() &&
      file.after == current.after else {
      return false
    }
  }
  true
}

///|
fn Studio::apply_rename(
  self : Studio,
  session : LanguageSession,
  plan : RenamePlan,
) -> Unit {
  let dialog = session.rename
  guard self.language is Some(current) &&
    physical_equal(current, session) &&
    dialog.phase.peek() is Preview(active) &&
    physical_equal(active, plan) &&
    !dialog.input.is_composing() &&
    dialog.input.text() == plan.name &&
    !self.driver.graph().is_write_gate_closed() else {
    return
  }
  // Validate the entire snapshot before opening even the first buffer. There
  // are no callbacks, waits or filesystem writes in the commit loop.
  for change in plan.files {
    guard self.rename_disk(change.path) is Some(disk) &&
      disk.same_file(change.disk) &&
      disk.version() == change.disk.version() else {
      return dialog.phase.set(
        Prompt("Files changed. No edits applied. Preview again."),
      )
    }
  }
  session.close_rename()
  for change in plan.files {
    let path = change.path
    let doc = match self.documents.get(path) {
      Some(doc) => doc
      None => {
        let doc = self.new_document(
          change.disk.text(),
          MoonBit,
          Some(change.disk),
        )
        self.documents[path] = doc
        doc
      }
    }
    let editor = doc.buffer
    let caret = change.caret
    let op = @engine.EditOp::from_diff(
      Replace,
      editor.text(),
      editor.selection_range(),
      change.after,
      (caret, caret),
    ).unwrap()
    editor.clear_secondary_selections() |> ignore
    self.driver.set_edit_state(editor.buffer(), {
      ..@engine.TextEditState::new(text=change.after),
      anchor: caret,
      focus: caret,
    })
    |> ignore
    editor.record(op)
    self.note_edit(path, doc)
  }
  self.driver.reveal_selection(session.editor.buffer()) |> ignore
  self.touch()
  session.notify(
    "Renamed in \{plan.files.length()} buffers · save each file to keep changes",
  )
}

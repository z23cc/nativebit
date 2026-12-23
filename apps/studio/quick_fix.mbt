///|
priv struct QuickFix {
  title : String
  start : Int32
  end : Int32
  replacement : String
  range : Json
}

///|
priv struct FixPreview {
  epoch : UInt64
  revision : Int32
  source : String
  fixes : Array[QuickFix]
}

///|
fn safe_fix_text(text : String) -> Bool {
  for c in text {
    if c < ' ' || c == '\u007f' || c == '\u2028' || c == '\u2029' {
      return false
    }
  }
  true
}

///|
/// Accept the complete action or skip it. In particular an edit accompanied
/// by a command is not equivalent to applying just the text changes.
fn quick_fixes(
  uri : String,
  source : String,
  answer : Json,
  scalars~ : Bool = false,
) -> Array[QuickFix] {
  let fixes = []
  guard answer is Array(actions) else { return [] }
  let starts = if scalars { lsp_line_starts(source) } else { [] }
  for action in actions {
    guard action
      is {
        "kind": "quickfix",
        "title": String(title),
        "edit": Object(edit),
        ..
      } &&
      !(action is { "command": _, .. }) &&
      !(action is { "disabled": _, .. }) &&
      !title.trim().is_empty() &&
      title.length() <= 128 &&
      safe_fix_text(title) &&
      edit.length() == 1 &&
      edit.get("changes") is Some(Object(changes)) &&
      changes.length() == 1 &&
      changes.get(uri) is Some(Array(edits)) &&
      edits is [Object(fields)] &&
      fields.length() == 2 &&
      fields.get("range") is Some(wire) &&
      editor_range(source, starts, wire, scalars) is Some(range) &&
      fields.get("newText") is Some(String(replacement)) &&
      replacement.length() <= 128 &&
      safe_fix_text(replacement) &&
      navigation_span(range) is Some(((line, _), (last, _))) &&
      line == last &&
      definition_range(source, range) is Some((start, end)) &&
      end - start <= 128 &&
      source[start:end] != replacement[:] else {
      continue
    }
    fixes.push(QuickFix::{ title, start, end, replacement, range, })
    if fixes.length() == 16 {
      break
    }
  }
  fixes
}

///|
fn LanguageSession::fix_params(
  self : LanguageSession,
  offset : Int32,
) -> Map[String, Json] {
  // Capture the convention at request time. Notifications can replace the
  // batch before the server sends its response.
  let scalars = self.problems.scalar_columns(self.problems.current)
  self.problems.fix_scalars = scalars
  let pos = lsp_position(self.source, offset, scalars~)
  let mut range : Json = { "start": pos, "end": pos }
  let diagnostics = []
  for pair in lsp_issues(self.source, self.problems.current, scalars) {
    let (issue, raw, _) = pair
    if issue.start <= offset &&
      offset < issue.end &&
      raw is { "range": span, .. } {
      if diagnostics.is_empty() {
        range = span
      }
      diagnostics.push(raw)
    }
  }
  {
    "textDocument": { "uri": Json::string(self.uri) },
    "range": range,
    "context": { "diagnostics": Json::array(diagnostics) },
  }
}

///|
fn Studio::show_fixes(
  self : Studio,
  session : LanguageSession,
  origin : Document,
  answer : Json,
) -> Unit {
  let fixes = quick_fixes(
    session.uri,
    session.source,
    answer,
    scalars=session.problems.fix_scalars,
  )
  guard !fixes.is_empty() else {
    return session.notify("No supported quick fix here")
  }
  guard self.fix_current(origin) else {
    return session.notify("File changed · reload before fixing")
  }
  session.problems.preview.set(
    Some({
      epoch: session.workspace.epoch,
      revision: session.revision.get(),
      source: session.source,
      fixes,
    }),
  )
  self.touch()
}

///|
fn Studio::fix_current(self : Studio, doc : Document) -> Bool {
  guard doc.file is Some(file) && !doc.conflict && !doc.buffer.is_composing() else {
    return false
  }
  let disk = @files.DocumentFile::open(self.root, self.path) catch {
    _ => return false
  }
  file.same_file(disk) && file.version() == disk.version()
}

///|
fn Studio::apply_fix(
  self : Studio,
  session : LanguageSession,
  preview : FixPreview,
  fix : QuickFix,
) -> Unit {
  guard self.language is Some(active) &&
    physical_equal(session, active) &&
    session.problems.preview.peek() is Some(current) &&
    physical_equal(current, preview) &&
    self.documents.get(self.path) is Some(doc) &&
    physical_equal(doc.buffer, session.editor) &&
    !self.driver.graph().is_write_gate_closed() else {
    return
  }
  session.problems.preview.set(None)
  let editor = doc.buffer
  let before = preview.source
  guard session.workspace.epoch == preview.epoch &&
    session.current() &&
    editor.text() == before &&
    session.revision.get() == preview.revision &&
    self.fix_current(doc) else {
    return session.notify("File changed · no fix applied")
  }
  let text = before[:fix.start].to_owned() +
    fix.replacement +
    before[fix.end:].to_owned()
  let caret = fix.start + fix.replacement.length()
  let op = @engine.EditOp::from_diff(
    Replace,
    before,
    editor.selection_range(),
    text,
    (caret, caret),
  ).unwrap()
  guard self.driver.set_edit_state(editor.buffer(), {
    ..@engine.TextEditState::new(text~),
    anchor: caret,
    focus: caret,
  }) else {
    return session.notify("Could not apply fix")
  }
  editor.record(op)
  self.note_edit(self.path, doc)
  self.driver.reveal_selection(editor.buffer()) |> ignore
  self.touch()
  session.notify("Fix applied · save to keep changes")
}

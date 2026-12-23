///|
priv enum NavigationAction {
  Definition
  References
  ProjectSymbols
  Problems
  Fix
  Rename
  Signature
  History(Bool)
  Dismiss
}

///|
priv struct NavigationPoint {
  path : String
  key : UInt64
  source : String
  selection : (Int32, Int32)
}

///|
priv struct SymbolQuery {
  rpc_name : String
  revision : Int32
  offset : Int32
  mut id : Int32?
  mut answer : Json?
}

///|
fn LanguageSession::cancel_symbol(self : LanguageSession) -> Unit {
  if self.query is Some(q) &&
    q.id is Some(id) &&
    q.answer is None &&
    self.workspace.client is Some(client) {
    rpc(client, {
      "jsonrpc": "2.0",
      "method": "$/cancelRequest",
      "params": { "id": Json::number(id.to_double()) },
    })
    |> ignore
  }
  self.query = None
  self.notice.set(None)
}

///|
fn LanguageSession::notify(self : LanguageSession, message : String) -> Unit {
  self.notice.set(Some((self.revision.get(), message)))
}

///|
fn LanguageSession::message(self : LanguageSession) -> String? {
  guard self.notice.get() is Some((version, text)) &&
    self.revision.get() == version else {
    return None
  }
  Some(text)
}

///|
fn Studio::owns_editor(self : Studio, key : UInt64) -> Bool {
  self.mounted is Some((mounted, field)) &&
  key == mounted &&
  field.is_alive() &&
  self.driver.scene().focused_id() == field.id() &&
  !self.overlay_open() &&
  self.documents.get(self.path) is Some(doc) &&
  doc.key == key &&
  !doc.buffer.is_composing()
}

///|
fn Studio::navigate(self : Studio, action : NavigationAction) -> Unit {
  guard self.language is Some(session) &&
    self.documents.get(self.path) is Some(doc) &&
    self.owns_editor(doc.key) &&
    physical_equal(session.editor, doc.buffer) else {
    return
  }
  session.cancel_symbol()
  guard !(action is Dismiss) && doc.buffer.selections().length() == 1 else {
    return
  }
  session.assist.cancel_completion() |> ignore
  if action is History(forward) {
    self.visit_history(session, forward)
    return
  }
  if session.inbox.offline {
    guard self.language_drafts else {
      return session.notify("Language service unavailable")
    }
    session.retry()
  }
  session.sync_drafts()
  if action is Problems {
    return session.open_problems()
  }
  if action is Rename {
    return self.begin_rename(session, doc)
  }
  if action is ProjectSymbols {
    session.symbols.open()
    return
  }
  if action is References && !self.reference_source_current(doc) {
    return session.notify("Save or reload this file before finding references")
  }
  let (start, _) = doc.buffer.selection_range()
  session.query = Some({
    rpc_name: if action is Fix {
      "textDocument/codeAction"
    } else if action is Definition {
      "textDocument/definition"
    } else if action is References {
      "textDocument/references"
    } else {
      "textDocument/hover"
    },
    revision: session.revision.get(),
    offset: start,
    id: None,
    answer: None,
  })
  session.notify(
    if action is Fix {
      "Checking for fixes…"
    } else {
      "Looking up symbol…"
    },
  )
}

///|
fn Studio::remember(self : Studio, stack : Array[NavigationPoint]) -> Unit {
  let doc = self.documents[self.path]
  if stack.length() >= 16 {
    stack.remove(0) |> ignore
  }
  stack.push({
    path: self.path,
    key: doc.key,
    source: doc.buffer.text(),
    selection: doc.buffer.selection_range(),
  })
}

///|
fn Studio::visit_history(
  self : Studio,
  session : LanguageSession,
  forward : Bool,
) -> Unit {
  let stack = if forward { self.forward } else { self.back }
  while stack.pop() is Some(point) {
    // Never apply old offsets to a reopened or modified buffer.
    guard self.documents.get(point.path) is Some(doc) &&
      doc.key == point.key &&
      doc.buffer.text() == point.source &&
      !doc.buffer.is_composing() else {
      continue
    }
    if point.path == self.path &&
      doc.buffer.selection_range() == point.selection {
      continue
    }
    self.remember(if forward { self.back } else { self.forward })
    doc.buffer.set_selections([point.selection]) |> ignore
    self.show_document(point.path)
    self.request_editor_focus()
    return
  }
  session.notify(
    if forward {
      "No next location"
    } else {
      "No previous location"
    },
  )
}

///|
fn Studio::show_symbol(
  self : Studio,
  session : LanguageSession,
  query : SymbolQuery,
  answer : Json,
) -> Unit {
  guard self.language is Some(current) &&
    physical_equal(current, session) &&
    session.query is Some(q) &&
    physical_equal(q, query) &&
    session.current() else {
    return
  }
  session.cancel_symbol()
  if query.rpc_name == "textDocument/rename" {
    return self.receive_rename(session, answer)
  }
  if query.rpc_name == "workspace/symbol" {
    session.symbols.publish(session.root, session.workspace.serial, answer)
    return
  }
  guard session.revision.get() == query.revision &&
    self.documents.get(self.path) is Some(origin) &&
    self.owns_editor(origin.key) else {
    return
  }
  if query.rpc_name == "textDocument/codeAction" {
    return self.show_fixes(session, origin, answer)
  }
  if query.rpc_name == "textDocument/hover" {
    return session.notify(
      symbol_info(answer).unwrap_or("No symbol information"),
    )
  }
  if query.rpc_name == "textDocument/references" {
    return self.show_references(session, origin, query, answer)
  }
  guard definition_location(session.root, answer) is Some((path, range)) else {
    return session.notify("No unique definition in this project")
  }
  self.jump_to_symbol(session, path, range, DefinitionAt(query.offset))
}

///|
priv enum JumpTarget {
  DefinitionAt(Int32)
  ReferenceAt(Int32)
  Declaration(String)
  ProblemAt(Problem)
}

///|
fn Studio::jump_to_symbol(
  self : Studio,
  session : LanguageSession,
  path : String,
  range : Json,
  destination : JumpTarget,
) -> Unit {
  let existing = self.documents.get(path)
  let stale = match destination {
    ProblemAt(_) => "Problem changed · check again"
    ReferenceAt(_) => "Reference changed · search again"
    DefinitionAt(_) => "Definition changed · check the target"
    Declaration(_) => "Symbol changed · search again"
  }
  guard session.current() else { return session.notify(stale) }
  let draft = session.workspace.drafts.get(path)
  let use_draft = draft is Some(_) &&
    (destination is DefinitionAt(_) || destination is ProblemAt(_))
  let doc = match existing {
    Some(doc) => {
      if path != self.path || destination is Declaration(_) || use_draft {
        if (doc.dirty() && !use_draft) ||
          doc.buffer.is_composing() ||
          doc.conflict {
          return session.notify("Save the target before jumping")
        }
        let disk = @files.DocumentFile::open(self.root, path) catch {
          _ => return session.notify(stale)
        }
        guard doc.file is Some(opened) &&
          opened.same_file(disk) &&
          opened.version() == disk.version() else {
          return session.notify(stale)
        }
      }
      doc
    }
    None => {
      guard self.documents.length() < 17 else {
        return session.notify("Close a buffer first · 16 files open")
      }
      let file = @files.DocumentFile::open(self.root, path) catch {
        _ => return session.notify(stale)
      }
      guard !self.shadows_disk(path, file) else { return session.notify(stale) }
      self.new_document(file.text(), MoonBit, Some(file))
    }
  }
  let target = doc.buffer.text()
  let span = if destination is DefinitionAt(_) &&
    session.workspace.implicit_encoding {
    match editor_range(target, lsp_line_starts(target), range, true) {
      Some(converted) => definition_range(target, converted)
      None => None
    }
  } else {
    definition_range(target, range)
  }
  let resolved = match (span, destination) {
    (_, ProblemAt(problem)) => {
      let valid = match (problem.file, doc.file) {
        (None, _) =>
          use_draft || (path == self.path && target == session.source)
        (Some(snapshot), Some(file)) =>
          snapshot.same_file(file) &&
          snapshot.version() == file.version() &&
          target == snapshot.text()
        _ => false
      }
      if valid {
        Some((problem.issue.start, problem.issue.end))
      } else {
        None
      }
    }
    (None, _) => None
    (Some(span), Declaration(name)) => declaration_name(target, span, name)
    (Some(span), DefinitionAt(_)) if path == self.path => Some(span)
    (Some(span), DefinitionAt(offset) | ReferenceAt(offset)) =>
      if matches_reference(session.editor.text(), offset, target, span) {
        Some(span)
      } else {
        None
      }
  }
  guard resolved is Some(selection) else {
    if existing is None {
      doc.text.close()
    }
    return session.notify(stale)
  }
  if path == self.path && doc.buffer.selection_range() == selection {
    return
  }
  self.remember(self.back)
  self.forward.clear()
  doc.buffer.set_selections([selection]) |> ignore
  self.documents[path] = doc
  self.show_document(path)
  self.request_editor_focus()
  self.touch()
}

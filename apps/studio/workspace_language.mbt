///|
/// Reopening the same path and undoing to the same text must not revive an
/// operation issued against an older document or revision.
priv struct LanguageDraft {
  key : UInt64
  revision : UInt64
  file : @files.DocumentFile
  source : String
}

///|
fn LanguageDraft::matches(self : LanguageDraft, doc : Document) -> Bool {
  doc.key == self.key &&
  doc.committed_version() == self.revision &&
  doc.file is Some(file) &&
  physical_equal(file, self.file) &&
  doc.buffer.text() == self.source
}

///|
fn Document::draft_file(self : Document, path : String) -> @files.DocumentFile? {
  if self.detached.is_empty() && path.has_suffix(".mbt") {
    self.file
  } else {
    None
  }
}

///|
/// One transport per immutable input set. RC3 diagnostics can arrive without
/// a version, so a new input set must never drain the old client's queue.
priv struct WorkspaceLanguage {
  documents : Map[String, Document]?
  drafts : Map[String, LanguageDraft]
  diagnostics : Map[String, Json]
  mut epoch : UInt64
  triggers : Array[String]
  barriers : Set[Int32]
  mut implicit_encoding : Bool
  mut due : UInt64
  mut deadline : UInt64
  mut client : @lsp.Client?
  mut initialized : Bool
  mut checking : Bool
  mut index_ready : Bool
  mut serial : Int32
}

///|
fn WorkspaceLanguage::new(
  documents? : Map[String, Document],
) -> WorkspaceLanguage {
  {
    documents,
    drafts: {},
    diagnostics: {},
    epoch: 0UL,
    triggers: [],
    barriers: Set([]),
    implicit_encoding: false,
    due: 1UL,
    deadline: 0UL,
    client: None,
    initialized: false,
    checking: true,
    index_ready: false,
    serial: 1,
  }
}

///|
fn WorkspaceLanguage::matches(self : WorkspaceLanguage) -> Bool {
  guard self.documents is Some(docs) else { return true }
  let mut count = 0
  for path, doc in docs {
    if doc.draft_file(path) is Some(_) {
      guard self.drafts.get(path) is Some(snapshot) && snapshot.matches(doc) else {
        return false
      }
      count += 1
    }
  }
  self.drafts.length() == count
}

///|
fn WorkspaceLanguage::disconnect(self : WorkspaceLanguage) -> Unit {
  if self.client is Some(client) {
    client.close()
  }
  self.epoch += 1UL
  self.client = None
  self.diagnostics.clear()
  self.initialized = false
  self.triggers.clear()
  self.barriers.clear()
  self.deadline = 0UL
  self.checking = true
}

///|
fn WorkspaceLanguage::capture(self : WorkspaceLanguage) -> Unit {
  self.drafts.clear()
  guard self.documents is Some(docs) else { return }
  for path, doc in docs {
    if doc.draft_file(path) is Some(file) {
      self.drafts[path] = {
        key: doc.key,
        revision: doc.committed_version(),
        file,
        source: doc.buffer.text(),
      }
    }
  }
}

///|
fn LanguageSession::current(self : LanguageSession) -> Bool {
  self.editor.text() == self.source && self.workspace.matches()
}

///|
fn LanguageSession::sync_drafts(self : LanguageSession) -> Unit {
  guard !self.current() else { return }
  let ws = self.workspace
  if self.query is Some(q) && q.id is Some(_) {
    self.cancel_symbol()
    self.notify("Project changed · try again")
  }
  if self.sent is Some(_) || self.inbox.pending is None {
    self.assist.cancel_completion() |> ignore
  }
  self.reset()
  ws.capture()
  self.source = self.editor.text()
  ws.due = @host.host_now_ns() + 350000000UL
  self.status.set("Checking…")
  if self.assist.request_diagnostics() is Some(req) {
    self.assist.publish_diagnostics(req, []) |> ignore
  }
  let panel = self.problems
  if panel.model.peek().open {
    panel.snapshots.clear()
    panel.rows.set([])
    panel.pending = true
    panel.status.set("Checking project…")
  }
}

///|
fn LanguageSession::remember_batch(
  self : LanguageSession,
  path : String,
  items : Array[Json],
) -> Unit {
  let ws = self.workspace
  if path == self.path || ws.drafts.contains(path) {
    ws.diagnostics[path] = Json::array(items)
  }
  if self.problems.model.peek().open && path != self.path {
    self.problems.collect(path, items)
  }
  if ws.checking || path == self.path {
    self.publish()
  }
}

///|
fn LanguageSession::retry(self : LanguageSession) -> Unit {
  self.inbox.offline = false
  self.workspace.due = 0UL
  self.workspace.index_ready = false
  self.status.set("Checking…")
}

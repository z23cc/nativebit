///|
priv struct LanguageInbox {
  mut pending : @widgets.CompletionRequest?
  mut offline : Bool
}

///|
/// Editor-bound interaction state. Switching buffers releases the UI and
/// its outstanding requests, but the window can keep its checked snapshot.
priv struct LanguageSession {
  workspace : WorkspaceLanguage
  path : String
  editor : @widgets.CodeEditor
  assist : @widgets.EditorAssist
  inbox : LanguageInbox
  executable : String
  root : String
  uri : String
  status : @signal.Signal[String]
  mut publish_after_ime : Bool
  mut source : String
  revision : @signal.Memo[Int32]
  notice : @signal.Signal[(Int32, String)?]
  problems : ProblemsPanel
  rename : RenameDialog
  symbols : SymbolPicker
  references : @signal.Signal[@widgets.CommandPaletteModel]
  mut results : ReferenceResults?
  mut query : SymbolQuery?
  mut sent : @widgets.CompletionRequest?
}

///|
fn LanguageSession::new(
  scope : @signal.Scope,
  editor : @widgets.CodeEditor,
  executable : String,
  root : String,
  path : String,
  workspace~ : WorkspaceLanguage = WorkspaceLanguage::new(),
) -> LanguageSession {
  let inbox : LanguageInbox = { pending: None, offline: false, }
  let status = scope.signal("Checking…")
  let assist = @widgets.EditorAssist::new(
    scope,
    editor,
    provider=req => {
      guard !inbox.offline else { return false }
      inbox.pending = Some(req)
      true
    },
    provider_status=() => status.get(),
  )
  let mut generation = 0
  let revision = scope.memo(() => {
    editor.selections() |> ignore
    generation += 1
    generation
  })
  let session : LanguageSession = {
    revision,
    notice: scope.signal(None),
    problems: ProblemsPanel::new(scope),
    rename: RenameDialog::new(scope),
    symbols: SymbolPicker::new(scope),
    references: scope.signal(@widgets.CommandPaletteModel::closed()),
    results: None,
    query: None,
    editor,
    assist,
    inbox,
    executable,
    root,
    uri: lsp_uri(root.trim_end(chars="/").to_owned() + "/" + path),
    status,
    publish_after_ime: false,
    source: editor.text(),
    workspace,
    path,
    sent: None,
  }
  if workspace.documents is None {
    scope.on_cleanup(() => session.close())
  } else {
    scope.on_cleanup(() => {
      if session.query is Some(q) && q.id is Some(id) {
        session.cancel_request(id)
      }
      if session.sent is Some(_) {
        session.cancel_request(workspace.serial)
      }
      session.query = None
      session.sent = None
    })
    if !workspace.matches() {
      session.reset()
      workspace.capture()
      workspace.due = 0UL
    } else if workspace.client is Some(_) {
      session.problems.implicit_encoding = workspace.implicit_encoding
      session.publish()
    }
  }
  session
}

///|
fn LanguageSession::cancel_request(self : LanguageSession, id : Int32) -> Unit {
  if self.workspace.client is Some(client) {
    rpc(client, {
      "jsonrpc": "2.0",
      "method": "$/cancelRequest",
      "params": { "id": Json::number(id.to_double()) },
    })
    |> ignore
  }
}

///|
fn LanguageSession::reset(self : LanguageSession) -> Unit {
  self.publish_after_ime = false
  self.workspace.disconnect()
  self.problems.current = Json::null()
  self.problems.batches.clear()
  self.sent = None
}

///|
fn LanguageSession::close(self : LanguageSession) -> Unit {
  self.reset()
  self.inbox.offline = true
  self.inbox.pending = None
}

///|
fn LanguageSession::fallback(self : LanguageSession, reason : String) -> Unit {
  let pending = match self.inbox.pending {
    Some(req) => Some(req)
    None => self.sent
  }
  self.cancel_symbol()
  if self.rename.phase.peek() is Pending(_) {
    self.rename.phase.set(Prompt("Language service unavailable"))
  }
  self.symbols.status.set("Language service unavailable")
  self.problems.status.set("Language service unavailable")
  self.close()
  self.status.set("Language service unavailable (\{reason}) · local only")
  self.assist.diagnose() |> ignore
  if pending is Some(req) {
    self.assist.complete_local(req) |> ignore
  }
}

///|
fn LanguageSession::active(self : LanguageSession) -> Bool {
  guard !self.inbox.offline else { return false }
  if self.workspace.client is Some(client) &&
    (!client.alive() || client.ready()) {
    return true
  }
  !self.editor.is_composing() &&
  (
    self.workspace.checking ||
    self.publish_after_ime ||
    self.query is Some(_) ||
    self.inbox.pending is Some(_) ||
    self.sent is Some(_) ||
    !self.current()
  )
}

///|
fn LanguageSession::publish(self : LanguageSession) -> Unit {
  let ws = self.workspace
  guard !ws.triggers.is_empty() &&
    ws.barriers.is_empty() &&
    ws.triggers.iter().all(path => ws.diagnostics.contains(path)) else {
    return
  }
  self.workspace.checking = false
  // IME cancellation may leave the committed text unchanged. The cached
  // batch must still reach the editor on the first non-composing frame.
  self.publish_after_ime = self.editor.is_composing()
  if self.publish_after_ime {
    return
  }
  guard ws.diagnostics.get(self.path) is Some(batch) else {
    self.status.set("MoonBit · awaiting diagnostics")
    return
  }
  guard self.assist.request_diagnostics() is Some(req) &&
    req.source == self.source else {
    return
  }
  self.problems.current = batch
  if self.problems.model.peek().open {
    self.problems.pending = true
  }
  self.assist.publish_diagnostics(
    req,
    lsp_diagnostics(
      req.source,
      batch,
      scalars=self.problems.scalar_columns(batch),
    ),
  )
  |> ignore
  self.status.set("MoonBit · checked")
}

///|
fn rpc(client : @lsp.Client, body : Json) -> Bool {
  client.send(body.stringify())
}

///|
fn LanguageSession::start(self : LanguageSession) -> Bool {
  guard @lsp.Client::start(self.executable, self.root) is Some(client) else {
    return false
  }
  self.workspace.client = Some(client)
  let uri = Json::string(lsp_uri(self.root))
  rpc(client, {
    "jsonrpc": "2.0",
    "id": 1,
    "method": "initialize",
    "params": {
      "processId": null,
      "rootUri": uri,
      "workspaceFolders": [{ "uri": uri, "name": "Studio" }],
      "capabilities": {
        "general": { "positionEncodings": ["utf-16"] },
        "textDocument": {
          "completion": { "completionItem": { "snippetSupport": false } },
        },
      },
    },
  })
}

///|
fn LanguageSession::open(
  self : LanguageSession,
  client : @lsp.Client,
  barrier : Bool,
) -> Bool {
  self.workspace.initialized = true
  let ws = self.workspace
  guard rpc(client, {
    "jsonrpc": "2.0",
    "method": "initialized",
    "params": Json::empty_object(),
  }) else {
    return false
  }
  let paths = ws.drafts.keys().to_array()
  if ws.documents is None {
    paths.push(self.path)
  }
  paths.sort()
  // RC3 checks the package of didChange. Open every draft before checking
  // one representative per directory, preferring the active editor.
  ws.triggers.push(self.path)
  let end = self.path.rev_find("/").unwrap_or(0)
  let seen = Set([self.path[:end].to_owned()])
  for path in paths {
    let directory = path[:path.rev_find("/").unwrap_or(0)].to_owned()
    if seen.insert_and_check(directory) {
      ws.triggers.push(path)
    }
    let draft = if ws.documents is None {
      self.source
    } else {
      ws.drafts[path].source
    }
    guard rpc(client, {
      "jsonrpc": "2.0",
      "method": "textDocument/didOpen",
      "params": {
        "textDocument": {
          "languageId": "moonbit",
          "version": 1,
          "uri": Json::string(
            lsp_uri(self.root.trim_end(chars="/").to_owned() + "/" + path),
          ),
          "text": Json::string(draft),
        },
      },
    }) else {
      return false
    }
  }
  // IDs 0 through -(n-1) track package checks. Reserve -n to drain
  // initialization reports from disk before checking multiple packages.
  if barrier && ws.triggers.length() > 1 {
    return ws.fence(client, -ws.triggers.length(), self.uri)
  }
  self.check_packages(client, barrier)
}

///|
fn WorkspaceLanguage::fence(
  self : WorkspaceLanguage,
  client : @lsp.Client,
  number : Int32,
  uri : String,
) -> Bool {
  self.barriers.insert(number)
  rpc(client, {
    "jsonrpc": "2.0",
    "id": Json::number(number.to_double()),
    "method": "textDocument/documentSymbol",
    "params": { "textDocument": { "uri": Json::string(uri) } },
  })
}

///|
fn LanguageSession::check_packages(
  self : LanguageSession,
  client : @lsp.Client,
  barrier : Bool,
) -> Bool {
  let ws = self.workspace
  for i, path in ws.triggers {
    let uri = lsp_uri(self.root.trim_end(chars="/").to_owned() + "/" + path)
    let text = if ws.documents is None {
      self.source
    } else {
      ws.drafts[path].source
    }
    guard rpc(client, {
      "jsonrpc": "2.0",
      "method": "textDocument/didChange",
      "params": {
        "textDocument": { "version": 2, "uri": Json::string(uri) },
        "contentChanges": [{ "text": Json::string(text) }],
      },
    }) else {
      return false
    }
    if barrier && !ws.fence(client, -i, uri) {
      return false
    }
  }
  true
}

///|
fn LanguageSession::receive(
  self : LanguageSession,
  client : @lsp.Client,
  msg : Json,
) -> Bool {
  match msg {
    { "method": String(_), "id": id, .. } =>
      // No dynamic registrations or client-side methods are advertised.
      return rpc(client, {
        "jsonrpc": "2.0",
        "id": id,
        "error": { "code": -32601, "message": "Unsupported method" },
      })
    { "id": 1, "result": { "capabilities": caps, .. }, .. } if !self.workspace.initialized => {
      if caps is { "positionEncoding": String(encoding), .. } &&
        encoding != "utf-16" {
        return false
      }
      self.problems.implicit_encoding = !(caps is { "positionEncoding": _, .. })
      self.workspace.implicit_encoding = self.problems.implicit_encoding
      return self.open(
        client,
        caps is { "documentSymbolProvider": true | Object(_), .. },
      )
    }
    { "id": 1, .. } => return false
    { "id": Number(id, ..), .. } if id <= 0.0 &&
      id == id.to_int().to_double() &&
      self.workspace.barriers.contains(id.to_int()) => {
      guard msg is { "result": _, .. } else { return false }
      let ws = self.workspace
      ws.barriers.remove(id.to_int())
      if id.to_int() == -ws.triggers.length() {
        return self.check_packages(client, true)
      }
      self.publish()
    }
    { "method": "textDocument/publishDiagnostics", "params": params, .. } if self.workspace.initialized => {
      guard params is { "uri": String(uri), "diagnostics": Array(items), .. } else {
        return true
      }
      guard definition_path(self.root, uri) is Some(path) else { return true }
      let ws = self.workspace
      if ws.barriers.contains(-ws.triggers.length()) {
        return true
      }
      let version = if ws.triggers.contains(path) { 2.0 } else { 1.0 }
      if params is { "version": Number(v, ..), .. } && v != version {
        return true
      }
      self.remember_batch(path, items)
    }
    { "id": Number(id, ..), .. } if id == self.workspace.serial.to_double() => {
      if self.query is Some(q) && q.id == Some(self.workspace.serial) {
        if q.rpc_name == "textDocument/codeAction" && msg is { "error": _, .. } {
          self.cancel_symbol()
          self.notify("Quick fix failed · try again")
          return true
        }
        q.answer = Some(
          match msg {
            { "result": answer, .. } => {
              self.workspace.index_ready = true
              answer
            }
            _ => Json::null()
          },
        )
        return true
      }
      guard self.sent is Some(req) else { return true }
      self.sent = None
      if msg is { "result": result, .. } {
        self.workspace.index_ready = true
        let items = lsp_candidates(result, req.prefix)
        if !items.is_empty() {
          self.assist.publish_completions(req, items) |> ignore
          return true
        }
      }
      self.assist.complete_local(req) |> ignore
    }
    _ => ()
  }
  true
}

///|
// The first lookup can block in moon-lsp's all-target core check.
// Cancellation does not establish that the index is warm.
fn LanguageSession::send_lookup(
  self : LanguageSession,
  client : @lsp.Client,
  now : UInt64,
  rpc_name : String,
  offset : Int32,
) -> Bool {
  self.workspace.serial += 1
  self.workspace.deadline = now +
    (if self.workspace.index_ready {
      10_000_000_000UL
    } else {
      45_000_000_000UL
    })
  let params : Map[String, Json] = if rpc_name == "workspace/symbol" {
    { "query": Json::string(self.symbols.term) }
  } else if rpc_name == "textDocument/codeAction" {
    self.fix_params(offset)
  } else {
    {
      "textDocument": { "uri": Json::string(self.uri) },
      "position": lsp_position(
        self.source,
        offset,
        scalars=rpc_name == "textDocument/definition" &&
          self.workspace.implicit_encoding,
      ),
    }
  }
  if rpc_name == "textDocument/rename" &&
    self.rename.phase.peek() is Pending(lookup) {
    params["newName"] = Json::string(lookup.name)
  }
  if rpc_name == "textDocument/references" {
    params["context"] = { "includeDeclaration": true }
  }
  rpc(client, {
    "jsonrpc": "2.0",
    "id": Json::number(self.workspace.serial.to_double()),
    "method": Json::string(rpc_name),
    "params": Json::object(params),
  })
}

///|
fn LanguageSession::pump(self : LanguageSession) -> Unit {
  guard self.active() else { return }
  if self.workspace.client is Some(client) && !client.alive() {
    return self.fallback("server exited")
  }
  if self.editor.is_composing() {
    if self.workspace.client is Some(client) && client.poll() is Some(body) {
      let msg = @json.parse(body[:]) catch {
        _ => return self.fallback("invalid JSON")
      }
      guard self.receive(client, msg) else {
        return self.fallback("protocol error")
      }
    }
    return
  }
  let now = @host.host_now_ns()
  self.sync_drafts()
  if self.publish_after_ime {
    self.publish()
  }
  let text = self.source
  if self.sent is Some(req) && !self.assist.completion_pending(req) {
    self.sent = None
    self.cancel_request(self.workspace.serial)
  }
  if self.inbox.pending is Some(req) {
    if req.source == text && self.assist.completion_pending(req) {
      self.workspace.due = now
    } else {
      self.inbox.pending = None
    }
  }
  if self.query is Some(q) {
    if self.revision.get() != q.revision || self.inbox.pending is Some(_) {
      self.cancel_symbol()
      if q.rpc_name == "textDocument/rename" {
        self.rename.phase.set(Prompt("Selection changed. Preview again."))
      }
    } else {
      self.workspace.due = now
    }
  }
  if now < self.workspace.due {
    return
  }
  if self.workspace.client is None {
    guard self.start() else { return self.fallback("launch failed") }
    self.workspace.deadline = now + 10000000000UL
  }
  guard self.workspace.client is Some(client) else { return }
  // initialize acknowledges the protocol, not the project index. A request
  // sent before the first check can return an empty list for a sibling symbol.
  if !self.workspace.checking &&
    self.inbox.pending is Some(req) &&
    self.sent is None {
    self.inbox.pending = None
    self.sent = Some(req)
    guard self.send_lookup(client, now, "textDocument/completion", req.end) else {
      return self.fallback("completion send failed")
    }
  } else if !self.workspace.checking &&
    self.query is Some(q) &&
    q.id is None &&
    (q.rpc_name != "workspace/symbol" || now >= self.symbols.due) {
    guard self.send_lookup(client, now, q.rpc_name, q.offset) else {
      return self.fallback("navigation send failed")
    }
    q.id = Some(self.workspace.serial)
  }
  if client.poll() is Some(body) {
    let msg = @json.parse(body[:]) catch {
      _ => return self.fallback("invalid JSON")
    }
    guard self.receive(client, msg) else {
      return self.fallback("protocol error")
    }
  }
  if !self.workspace.checking &&
    self.query is Some(q) &&
    q.id is Some(_) &&
    q.answer is None &&
    now >= self.workspace.deadline {
    self.cancel_symbol()
    if q.rpc_name == "textDocument/rename" {
      self.rename.phase.set(Prompt("Request timed out. Preview again."))
    } else if q.rpc_name == "workspace/symbol" {
      self.symbols.status.set("Search timed out · change the query to retry")
    } else {
      self.notify(
        if q.rpc_name == "textDocument/codeAction" {
          "Quick fix timed out · try again"
        } else {
          "Symbol request timed out"
        },
      )
    }
  }
  if !self.workspace.checking && self.problems.collecting() && !client.ready() {
    self.finish_problems()
    return
  }
  if !client.alive() ||
    (
      (self.workspace.checking || self.sent is Some(_)) &&
      now >= self.workspace.deadline
    ) {
    self.fallback(
      if !client.alive() {
        "transport closed"
      } else if self.workspace.checking {
        "check timed out"
      } else {
        "completion timed out"
      },
    )
  }
}

///|
fn Studio::editor_assist(
  self : Studio,
  sc : @signal.Scope,
  doc : Document,
) -> @widgets.EditorAssist {
  guard self.language_server is Some(exe) &&
    self.path.has_suffix(".mbt") &&
    self.work is Some(work) else {
    let assist = @widgets.EditorAssist::new(sc, doc.buffer)
    assist.diagnose() |> ignore
    return assist
  }
  let root = if self.root == "." {
    @env.current_dir().unwrap_or("")
  } else {
    self.root
  }
  let shared = self.language_drafts
  if shared && doc.draft_file(self.path) is None {
    let assist = @widgets.EditorAssist::new(sc, doc.buffer)
    assist.diagnose() |> ignore
    return assist
  }
  let ws = if shared {
    if self.workspace_language is Some(existing) {
      existing
    } else {
      let created = WorkspaceLanguage::new(documents=self.documents)
      self.workspace_language = Some(created)
      self.owner.on_cleanup(() => created.disconnect())
      created
    }
  } else {
    WorkspaceLanguage::new()
  }
  let session = LanguageSession::new(
    sc,
    doc.buffer,
    exe,
    root,
    self.path,
    workspace=ws,
  )
  self.language = Some(session)
  sc.on_cleanup(() => {
    if self.language is Some(active) && physical_equal(active, session) {
      self.language = None
    }
  })
  if !root.has_prefix("/") || !self.install_language(work) {
    session.fallback("no project session")
  }
  session.assist
}

///|
fn Studio::install_language(
  self : Studio,
  work : @signal_work.FrameWork,
) -> Bool {
  if self.language_installed {
    return true
  }
  self.language_installed = work.on_frame(
    self.owner,
    () => {
      match self.language {
        Some(active) => active.active()
        None => self.workspace_language is Some(ws) && ws.client is Some(_)
      }
    },
    () => {
      if !self.owner.graph().is_write_gate_closed() {
        guard self.language is Some(session) &&
          self.documents.get(self.path) is Some(doc) &&
          physical_equal(session.editor, doc.buffer) else {
          if self.workspace_language is Some(ws) {
            ws.disconnect()
            ws.drafts.clear()
          }
          return
        }
        // Autofocus transfers (Find and modal layers) can bypass on_blur.
        if (session.inbox.pending is Some(_) || session.sent is Some(_)) &&
          !(self.mounted is Some((key, field)) &&
          key == doc.key &&
          self.driver.scene().focused_id() == field.id()) {
          session.assist.cancel_completion() |> ignore
        }
        if session.query is Some(pending) &&
          pending.rpc_name != "workspace/symbol" &&
          pending.rpc_name != "textDocument/rename" &&
          !self.owns_editor(doc.key) {
          session.cancel_symbol()
        }
        session.pump()
        if session.query is Some(q) && q.answer is Some(answer) {
          self.window.invoke(() => self.show_symbol(session, q, answer))
          |> ignore
        }
      }
    },
    while_hidden=true,
  )
  self.language_installed
}

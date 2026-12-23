///|
priv struct LanguageInbox {
  mut pending : @widgets.CompletionRequest?
  mut offline : Bool
}

///|
/// moon-lsp publishes diagnostics without a document version. A process sees
/// exactly one immutable source, so even a late notification has a known owner.
priv struct LanguageSession {
  editor : @widgets.CodeEditor
  assist : @widgets.EditorAssist
  inbox : LanguageInbox
  executable : String
  root : String
  uri : String
  status : @signal.Signal[String]
  mut source : String
  mut due : UInt64
  mut deadline : UInt64
  mut client : @lsp.Client?
  mut initialized : Bool
  mut barrier : Bool
  mut latest : Json?
  mut checking : Bool
  revision : @signal.Memo[Int32]
  notice : @signal.Signal[(Int32, String)?]
  problems : ProblemsPanel
  rename : RenameDialog
  symbols : SymbolPicker
  references : @signal.Signal[@widgets.CommandPaletteModel]
  mut results : ReferenceResults?
  mut query : SymbolQuery?
  mut index_ready : Bool
  mut serial : Int32
  mut sent : @widgets.CompletionRequest?
}

///|
fn LanguageSession::new(
  scope : @signal.Scope,
  editor : @widgets.CodeEditor,
  executable : String,
  root : String,
  path : String,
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
    source: editor.text(),
    due: 1UL,
    deadline: 0UL,
    client: None,
    initialized: false,
    barrier: false,
    latest: None,
    checking: true,
    index_ready: false,
    serial: 1,
    sent: None,
  }
  scope.on_cleanup(() => session.close())
  session
}

///|
fn LanguageSession::reset(self : LanguageSession) -> Unit {
  if self.client is Some(client) {
    client.close()
  }
  self.client = None
  self.initialized = false
  self.barrier = false
  self.latest = None
  self.problems.current = Json::null()
  self.problems.batches.clear()
  self.sent = None
  self.deadline = 0UL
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
  if self.client is Some(client) && !client.alive() {
    return true
  }
  !self.editor.is_composing() &&
  (
    self.checking ||
    self.query is Some(_) ||
    self.inbox.pending is Some(_) ||
    self.sent is Some(_) ||
    self.source != self.editor.text() ||
    (self.client is Some(client) && client.ready())
  )
}

///|
fn LanguageSession::publish(self : LanguageSession) -> Unit {
  guard !self.barrier &&
    self.latest is Some(batch) &&
    self.assist.request_diagnostics() is Some(req) &&
    req.source == self.source else {
    return
  }
  self.latest = None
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
  self.checking = false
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
  self.client = Some(client)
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
fn LanguageSession::open(self : LanguageSession, client : @lsp.Client) -> Bool {
  self.initialized = true
  let uri = Json::string(self.uri)
  let text = Json::string(self.source)
  // didOpen alone does not reliably trigger a project check in moon-lsp.
  rpc(client, {
    "jsonrpc": "2.0",
    "method": "initialized",
    "params": Json::empty_object(),
  }) &&
  rpc(client, {
    "jsonrpc": "2.0",
    "method": "textDocument/didOpen",
    "params": {
      "textDocument": {
        "languageId": "moonbit",
        "version": 1,
        "uri": uri,
        "text": text,
      },
    },
  }) &&
  rpc(client, {
    "jsonrpc": "2.0",
    "method": "textDocument/didChange",
    "params": {
      "textDocument": { "version": 2, "uri": uri },
      "contentChanges": [{ "text": text }],
    },
  }) &&
  // moon-lsp can publish disk diagnostics during initialization. Its
  // documentSymbol response follows the preceding draft check on stdio.
  (
    !self.barrier ||
    rpc(client, {
      "jsonrpc": "2.0",
      "id": 0,
      "method": "textDocument/documentSymbol",
      "params": { "textDocument": { "uri": uri } },
    })
  )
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
    { "id": 1, "result": { "capabilities": caps, .. }, .. } if !self.initialized => {
      if caps is { "positionEncoding": String(encoding), .. } &&
        encoding != "utf-16" {
        return false
      }
      self.problems.implicit_encoding = !(caps is { "positionEncoding": _, .. })
      self.barrier = caps is { "documentSymbolProvider": true | Object(_), .. }
      return self.open(client)
    }
    { "id": 1, .. } => return false
    { "id": 0, .. } if self.barrier => {
      guard msg is { "result": _, .. } else { return false }
      self.barrier = false
      self.publish()
    }
    { "method": "textDocument/publishDiagnostics", "params": params, .. } if self.initialized => {
      guard params is { "uri": String(uri), "diagnostics": Array(items), .. } else {
        return true
      }
      if uri != self.uri {
        if self.problems.model.peek().open &&
          definition_path(self.root, uri) is Some(path) {
          self.problems.collect(path, items)
        }
        return true
      }
      if params is { "version": Number(v, ..), .. } && v != 2.0 {
        return true
      }
      self.latest = Some(Json::array(items))
      self.publish()
    }
    { "id": Number(id, ..), .. } if id == self.serial.to_double() => {
      if self.query is Some(q) && q.id == Some(self.serial) {
        if q.rpc_name == "textDocument/codeAction" && msg is { "error": _, .. } {
          self.cancel_symbol()
          self.notify("Quick fix failed · try again")
          return true
        }
        q.answer = Some(
          match msg {
            { "result": answer, .. } => {
              self.index_ready = true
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
        self.index_ready = true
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
  self.serial += 1
  self.deadline = now +
    (if self.index_ready { 10_000_000_000UL } else { 45_000_000_000UL })
  let params : Map[String, Json] = if rpc_name == "workspace/symbol" {
    { "query": Json::string(self.symbols.term) }
  } else if rpc_name == "textDocument/codeAction" {
    self.fix_params(offset)
  } else {
    {
      "textDocument": { "uri": Json::string(self.uri) },
      "position": lsp_position(self.source, offset),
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
    "id": Json::number(self.serial.to_double()),
    "method": Json::string(rpc_name),
    "params": Json::object(params),
  })
}

///|
fn LanguageSession::pump(self : LanguageSession) -> Unit {
  guard self.active() else { return }
  if self.client is Some(client) && !client.alive() {
    return self.fallback("server exited")
  }
  let now = @host.host_now_ns()
  let text = self.editor.text()
  if self.source != text {
    self.reset()
    self.source = text
    self.checking = true
    self.status.set("Checking…")
    self.due = now + 350000000UL
  }
  if self.sent is Some(req) && !self.assist.completion_pending(req) {
    self.sent = None
    if self.client is Some(client) {
      rpc(client, {
        "jsonrpc": "2.0",
        "method": "$/cancelRequest",
        "params": { "id": Json::number(self.serial.to_double()) },
      })
      |> ignore
    }
  }
  if self.inbox.pending is Some(req) {
    if req.source == text && self.assist.completion_pending(req) {
      self.due = now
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
      self.due = now
    }
  }
  if now < self.due {
    return
  }
  if self.client is None {
    guard self.start() else { return self.fallback("launch failed") }
    self.deadline = now + 10000000000UL
  }
  guard self.client is Some(client) else { return }
  // initialize acknowledges the protocol, not the project index. A request
  // sent before the first check can return an empty list for a sibling symbol.
  if !self.checking && self.inbox.pending is Some(req) && self.sent is None {
    self.inbox.pending = None
    self.sent = Some(req)
    guard self.send_lookup(client, now, "textDocument/completion", req.end) else {
      return self.fallback("completion send failed")
    }
  } else if !self.checking &&
    self.query is Some(q) &&
    q.id is None &&
    (q.rpc_name != "workspace/symbol" || now >= self.symbols.due) {
    guard self.send_lookup(client, now, q.rpc_name, q.offset) else {
      return self.fallback("navigation send failed")
    }
    q.id = Some(self.serial)
  }
  if client.poll() is Some(body) {
    let msg = @json.parse(body[:]) catch {
      _ => return self.fallback("invalid JSON")
    }
    guard self.receive(client, msg) else {
      return self.fallback("protocol error")
    }
  }
  if !self.checking &&
    self.query is Some(q) &&
    q.id is Some(_) &&
    q.answer is None &&
    now >= self.deadline {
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
  if !self.checking && self.problems.collecting() && !client.ready() {
    self.finish_problems()
    return
  }
  if !client.alive() ||
    ((self.checking || self.sent is Some(_)) && now >= self.deadline) {
    self.fallback(
      if !client.alive() {
        "transport closed"
      } else if self.checking {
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
  let session = LanguageSession::new(sc, doc.buffer, exe, root, self.path)
  self.language = Some(session)
  sc.on_cleanup(() => {
    if self.language is Some(active) && physical_equal(active, session) {
      self.language = None
    }
  })
  if !root.has_prefix("/") ||
    !work.on_frame(
      sc,
      () => session.active(),
      () => {
        if !sc.graph().is_write_gate_closed() {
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
    ) {
    session.fallback("no project session")
  }
  session.assist
}

///|
priv struct Problem {
  path : String
  file : @files.DocumentFile?
  issue : @widgets.EditorDiagnostic
  range : Json
  item : @widgets.CommandItem
}

///|
priv struct ProblemsPanel {
  model : @signal.Signal[@widgets.CommandPaletteModel]
  rows : @signal.Signal[Array[Problem]]
  status : @signal.Signal[String]
  preview : @signal.Signal[FixPreview?]
  mut implicit_encoding : Bool
  mut fix_scalars : Bool
  mut current : Json
  batches : Map[String, Json]
  snapshots : Map[String, @files.DocumentFile]
  mut pending : Bool
  mut limited : Bool
  mut published_epoch : UInt64
  mut revision : Int32
  mut serial : UInt32
}

///|
fn ProblemsPanel::new(sc : @signal.Scope) -> ProblemsPanel {
  {
    model: sc.signal(@widgets.CommandPaletteModel::closed()),
    rows: sc.signal([]),
    status: sc.signal(""),
    preview: sc.signal(None),
    implicit_encoding: false,
    fix_scalars: false,
    current: Json::null(),
    batches: Map([]),
    snapshots: Map([]),
    pending: false,
    limited: false,
    published_epoch: 0UL,
    revision: 0,
    serial: 0U,
  }
}

///|
/// RC3 omits positionEncoding and counts Unicode scalars in both MoonBit
/// compiler diagnostics and the associated quick fixes. Keep explicit UTF-16
/// peers and unrelated providers on the standard path.
fn ProblemsPanel::scalar_columns(self : ProblemsPanel, batch : Json) -> Bool {
  self.implicit_encoding &&
  batch is Array(items) &&
  items.any(item => item is { "source": "moon" | "moonc", .. })
}

///|
fn ProblemsPanel::collecting(self : ProblemsPanel) -> Bool {
  self.pending && self.model.peek().open
}

///|
fn ProblemsPanel::collect(
  self : ProblemsPanel,
  path : String,
  items : Array[Json],
) -> Unit {
  self.pending = true
  if items.is_empty() {
    self.batches.remove(path)
  } else if self.batches.length() < 64 || self.batches.contains(path) {
    self.batches[path] = Json::array(items)
  } else {
    self.limited = true
  }
}

///|
fn LanguageSession::check_project(self : LanguageSession) -> Unit {
  self.reset()
  self.workspace.index_ready = false
  self.workspace.checking = true
  self.workspace.due = 0UL
  self.status.set("Checking…")
}

///|
fn LanguageSession::open_problems(self : LanguageSession) -> Unit {
  let panel = self.problems
  panel.pending = true
  panel.limited = false
  panel.revision = self.revision.get()
  panel.snapshots.clear()
  panel.rows.set([])
  panel.status.set("Checking project…")
  panel.model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
  self.check_project()
}

///|
fn ProblemsPanel::append(
  self : ProblemsPanel,
  rows : Array[Problem],
  path : String,
  file : @files.DocumentFile?,
  source : String,
  batch : Json,
) -> Unit {
  let issues = lsp_issues(source, batch, self.scalar_columns(batch))
  if batch is Array(items) && items.length() > issues.length() {
    self.limited = true
  }
  for pair in issues {
    let (issue, raw, range) = pair
    guard range is { "start": pos, .. } &&
      navigation_position(pos) is Some((line, col)) else {
      continue
    }
    let level = match issue.severity {
      Error => "Error"
      Warning => "Warning"
      Info => "Info"
    }
    let code = match raw {
      { "code": String(c), .. } if c.length() <= 20 => " " + c
      _ => ""
    }
    let text = hover_line(issue.message).unwrap_or("")
    self.serial += 1U
    let item = @widgets.CommandItem::new(
      self.serial,
      "\{level}\{code}  \{path}:\{line+1}:\{col+1}  \{text}",
    )
    rows.push({ path, file, issue, range, item, })
  }
}

///|
fn problem_rank(problem : Problem) -> (Int32, String, Int32, Int32) {
  let rank = match problem.issue.severity {
    Error => 0
    Warning => 1
    Info => 2
  }
  (rank, problem.path, problem.issue.start, problem.issue.end)
}

///|
/// A sibling notification has no reliable file version. Discover the paths,
/// then use only results produced after taking their disk snapshots.
fn LanguageSession::finish_problems(self : LanguageSession) -> Unit {
  let panel = self.problems
  let mut discovered = false
  for path, _ in panel.batches {
    if self.workspace.drafts.contains(path) || panel.snapshots.contains(path) {
      continue
    }
    if panel.snapshots.length() >= 64 {
      panel.limited = true
      break
    }
    let disk = @files.DocumentFile::open(self.root, path) catch {
      _ => {
        panel.limited = true
        continue
      }
    }
    panel.snapshots[path] = disk
    discovered = true
  }
  if discovered {
    panel.rows.set([])
    panel.status.set("Verifying project files…")
    self.check_project()
    return
  }
  panel.pending = false
  let rows = []
  if definition_path(self.root, self.uri) is Some(path) {
    panel.append(rows, path, None, self.source, panel.current)
  }
  for path, batch in panel.batches {
    if self.workspace.drafts.get(path) is Some(draft) {
      panel.append(rows, path, None, draft.source, batch)
      continue
    }
    guard panel.snapshots.get(path) is Some(snapshot) else {
      panel.limited = true
      continue
    }
    let disk = @files.DocumentFile::open(self.root, path) catch {
      _ => {
        panel.limited = true
        continue
      }
    }
    guard snapshot.same_file(disk) && snapshot.version() == disk.version() else {
      panel.limited = true
      continue
    }
    panel.append(rows, path, Some(snapshot), snapshot.text(), batch)
  }
  // Keep the verified snapshots and per-file batches until the picker closes.
  // Empty publications retract only the file named in the notification.
  rows.sort_by_key(problem_rank)
  if rows.length() > 512 {
    panel.limited = true
    rows.truncate(512)
  }
  if panel.limited {
    self.notify(
      "Partial results · files changed or diagnostics exceeded limits",
    )
  }
  panel.status.set(
    if !rows.is_empty() {
      "No matching problems"
    } else if panel.limited {
      "Incomplete check · reopen to refresh"
    } else {
      "No reported problems"
    },
  )
  panel.published_epoch = self.workspace.epoch
  panel.rows.set(rows)
}

///|
fn Studio::pick_problem(
  self : Studio,
  session : LanguageSession,
  id : UInt32,
) -> Unit {
  let panel = session.problems
  let rows = panel.rows.peek()
  guard self.language is Some(current) &&
    physical_equal(session, current) &&
    !self.overlay_open() &&
    !self.exit_ready &&
    self.documents.get(self.path) is Some(origin) &&
    physical_equal(session.editor, origin.buffer) &&
    rows.search_by(row => row.item.id == id) is Some(index) else {
    return
  }
  let row = rows[index]
  guard session.workspace.epoch == panel.published_epoch &&
    session.revision.get() == panel.revision &&
    session.current() &&
    !session.editor.is_composing() else {
    return session.notify("Source changed · check again")
  }
  self.jump_to_symbol(session, row.path, row.range, ProblemAt(row))
}

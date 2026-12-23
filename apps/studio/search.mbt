///|
priv enum SearchSource {
  Buffer(UInt64, String)
  Disk(String)
}

///|
priv struct Location {
  path : String
  source : SearchSource
  hit : @widgets.SearchHit
}

///|
priv struct Search {
  mut open : Bool
  /// The query field's buffer; it outlives the dialog, which shows the last query again.
  edit : @signal.TextBuffer
  mut query : String
  mut generation : UInt64
  mut due : UInt64
  scan : @signal_work.ScopedSlot[@files.ProjectScan]
  results : Array[Location]
  mut row : Int32
  mut status : String
  mut notice : String
}

///|
fn Search::new(owner : @signal.Scope) -> Search {
  let search : Search = {
    open: false,
    edit: @signal.TextBuffer::new(owner, filter=line_filter()),
    query: "",
    generation: 0UL,
    due: 0UL,
    scan: @signal_work.ScopedSlot::new(owner, scan => scan.dispose()),
    results: [],
    row: 0,
    status: "",
    notice: "",
  }
  owner.on_cleanup(() => search.stop())
  search
}

///|
fn Search::active(self : Search) -> Bool {
  self.due != 0UL || self.scan.get(self.generation.to_int()) is Some(_)
}

///|
fn Search::cancel(self : Search) -> Unit {
  self.due = 0UL
  self.scan.clear()
}

///|
fn Search::stop(self : Search) -> Unit {
  self.cancel()
  self.open = false
  self.results.clear()
}

///|
fn Search::restart(self : Search, query : String) -> Unit {
  self.cancel()
  self.generation += 1UL
  self.results.clear()
  self.row = 0
  self.notice = ""
  self.query = query
  if query.is_empty() {
    self.status = "Type to search open buffers and project files"
  } else if query.length() > 256 ||
    query.contains("\n") ||
    query.contains("\r") ||
    query.contains("\u0000") {
    self.status = "Use one line of up to 256 UTF-16 units without NUL"
  } else {
    self.status = "Searching…"
    self.due = @host.host_now_ns() + 160000000UL
  }
}

///|
fn Search::add(
  self : Search,
  path : String,
  source : SearchSource,
  text : String,
) -> Unit {
  for hit in @widgets.search_text(text, self.query, 201 - self.results.length()) {
    if self.results.length() == 200 {
      self.cancel()
      self.status = "Result limit reached · refine your search"
      return
    }
    self.results.push({ path, source, hit, })
  }
}

///|
fn Studio::shadows_disk(
  self : Studio,
  path : String,
  file : @files.DocumentFile,
) -> Bool {
  if self.documents.contains(path) {
    return true
  }
  for _, doc in self.documents {
    if doc.file is Some(opened) && opened.same_file(file) {
      return true
    }
  }
  false
}

///|
fn Studio::pump_search(self : Studio) -> Bool {
  guard !self.owner.is_disposed() else { return false }
  let q = self.search
  if q.due != 0UL {
    guard @host.host_now_ns() >= q.due else { return false }
    q.due = 0UL
    // Open buffers shadow disk even when only the on-disk copy matches.
    for path in self.paths() {
      if path == "" {
        continue
      }
      let doc = self.documents[path]
      let text = doc.buffer.text()
      q.add(path, Buffer(doc.key, text), text)
      if q.results.length() == 200 {
        q.status = "Result limit reached · refine your search"
        return true
      }
    }
    q.scan.start(q.generation.to_int(), () => {
      Some(@files.ProjectScan::start(self.root, q.query)) catch {
        _ => None
      }
    })
    if !q.active() {
      q.status = "Project scan unavailable"
    }
    return true
  }
  guard q.scan.get(q.generation.to_int()) is Some(scan) else { return false }
  let before = q.results.length()
  for _ in 0..<8 {
    match scan.poll() {
      Waiting => break
      Found(path, file) =>
        if !self.shadows_disk(path, file) {
          q.add(path, Disk(file.version()), file.text())
          if !q.active() {
            return true
          }
        }
      Finished(scanned~, skipped~, truncated~) => {
        q.cancel()
        q.status = "\{scanned} files scanned · \{skipped} skipped" +
          (if truncated { " · Scan limit reached" } else { "" })
        return true
      }
      Failed => {
        q.cancel()
        q.status = "Project scan failed · check the root"
        return true
      }
    }
  }
  before != q.results.length()
}

///|
fn Studio::jump_to_result(
  self : Studio,
  generation : UInt64,
  row : Int32,
) -> Unit {
  let q = self.search
  guard q.open &&
    !q.edit.is_composing() &&
    generation == q.generation &&
    q.results.get(row) is Some(location) else {
    return
  }
  let path = location.path
  let stale = "Result changed · refresh the search"
  let doc = match location.source {
    Buffer(key, text) => {
      guard self.documents.get(path) is Some(doc) &&
        doc.key == key &&
        doc.buffer.text() == text else {
        q.notice = stale
        return
      }
      doc
    }
    Disk(version) => {
      guard self.documents.length() < 17 else {
        q.notice = "Close a buffer first · 16 files open"
        return
      }
      let doc = self.open_document(path) catch {
        _ => {
          q.notice = stale
          return
        }
      }
      guard doc.file is Some(file) &&
        !self.shadows_disk(path, file) &&
        file.version() == version else {
        doc.text.close()
        q.notice = stale
        return
      }
      doc
    }
  }
  guard doc.buffer.reveal_range(location.hit.start, q.query) else {
    if location.source is Disk(_) {
      doc.text.close()
    }
    q.notice = "Finish composition or refresh the search"
    return
  }
  q.stop()
  self.documents[path] = doc
  self.show_document(path)
  self.request_editor_focus()
}

///|
/// AX activation can arrive before the old field commits its marked text.
fn Studio::can_search(self : Studio) -> Bool {
  self.pending_close is None &&
  !(self.language is Some(session) && session.location_picker_open()) &&
  !self.picker.peek().open &&
  !self.commands.peek().open &&
  !self.recovery.exit_warning &&
  !self.command.is_composing() &&
  !(self.documents.get(self.path) is Some(doc) && doc.buffer.is_composing())
}

///|
/// The query field changed: a new committed query searches again, a composition waits.
fn Studio::search_typed(self : Studio) -> Unit {
  let q = self.search
  if q.open && !q.edit.is_composing() && q.edit.text() != q.query {
    q.restart(q.edit.text())
  }
}

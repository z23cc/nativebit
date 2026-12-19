///|
priv struct Recovery {
  mut store : @files.DraftStore?
  mut warning : String
  mut due : UInt64
  mut exit_warning : Bool
}

///|
fn Recovery::new() -> Recovery {
  { store: None, warning: "", due: 0UL, exit_warning: false, }
}

///|
fn Recovery::dispose(self : Recovery) -> Unit {
  if self.store is Some(store) {
    store.dispose()
  }
  self.store = None
  self.due = 0UL
}

///|
#derive(ToJson, FromJson)
priv struct Draft {
  path : String
  baseline : String
  text : String
}

///|
#derive(ToJson, FromJson)
priv struct Checkpoint {
  version : Int32
  active : String
  drafts : Array[Draft]
}

///|
fn valid_path(path : String) -> Bool {
  if path == "" {
    return true
  }
  if path.contains("\u0000") || @utf8.encode(path).length() >= 1024 {
    return false
  }
  for part in path.split("/") {
    if part == "" ||
      part == "." ||
      part == ".." ||
      @utf8.encode(part.to_owned()).length() > 255 {
      return false
    }
  }
  true
}

///|
fn Studio::restore_drafts(self : Studio, text : String) -> Unit raise {
  let json = @json.parse(text, reject_duplicate_keys=true)
  let saved : Checkpoint = @json.from_json(json)
  guard saved.version == 1 &&
    saved.drafts.length() <= 17 &&
    @json.ToJson::to_json(saved) == json else {
    fail("Invalid draft snapshot")
  }
  let opened : Map[String, Document] = Map([])
  // Drafts that fail validation leave no editor behind.
  let discard = () => {
    for _, doc in opened {
      doc.scope.dispose()
    }
  }
  for draft in saved.drafts {
    let path = draft.path
    guard valid_path(path) &&
      !opened.contains(path) &&
      (path == "") == (draft.baseline == "") &&
      draft.baseline.length() <= 256 &&
      @utf8.encode(draft.text).length() <= 1048576 else {
      discard()
      fail("Invalid draft entry")
    }
    let language = language_of(path)
    if path == "" {
      opened[path] = self.new_document(
        draft.text,
        language,
        None,
        initial=welcome,
      )
    } else {
      let current = Some(@files.DocumentFile::open(self.root, path)) catch {
        _ => None
      }
      if current is Some(file) && file.version() == draft.baseline {
        opened[path] = self.new_document(draft.text, language, Some(file))
      } else {
        // Never rebase a recovered edit on an unreviewed external replacement.
        let doc = self.new_document(
          draft.text,
          language,
          None,
          detached=draft.baseline,
        )
        doc.conflict = true
        doc.error = "Disk changed · recovered copy"
        opened[path] = doc
      }
    }
  }
  guard opened.length() <= 16 || opened.contains("") else {
    discard()
    fail("Too many drafts")
  }
  guard opened.is_empty() || opened.contains(saved.active) else {
    discard()
    fail("Invalid active draft")
  }
  for path, doc in opened {
    doc.recovered = true
    if self.documents.get(path) is Some(previous) {
      self.release(previous)
    }
    self.documents[path] = doc
  }
  if !opened.is_empty() {
    self.show_document(saved.active)
  }
}

///|
fn Studio::enable_recovery(self : Studio, path : String) -> Unit {
  let r = self.recovery
  let store = @files.DraftStore::open(self.root, path) catch {
    Busy => {
      r.warning = "Recovery in use by another session"
      return
    }
    _ => {
      r.warning = "Recovery unavailable · check draft path"
      return
    }
  }
  try {
    if store.load() is Some(snapshot) {
      self.restore_drafts(snapshot)
    }
    r.store = Some(store)
  } catch {
    _ => {
      store.dispose()
      r.warning = "Invalid recovery data · original preserved"
    }
  }
}

///|
fn Recovery::schedule(self : Recovery) -> Unit {
  if self.store is Some(_) && self.due == 0UL {
    self.due = @host.host_now_ns() + 300000000UL
  }
}

///|
fn Studio::flush_recovery(self : Studio) -> Bool {
  let r = self.recovery
  r.due = 0UL
  guard r.store is Some(store) else { return r.warning == "" }
  let drafts : Array[Draft] = []
  let mut active = ""
  for path, doc in self.documents {
    if !doc.dirty() {
      continue
    }
    let text = doc.buffer.text()
    if text.length() > 1048576 || @utf8.encode(text).length() > 1048576 {
      r.warning = "Draft exceeds 1 MiB · recovery paused"
      return false
    }
    if drafts.is_empty() || path == self.path {
      active = path
    }
    let baseline = match doc.file {
      Some(file) => file.version()
      None => doc.detached
    }
    drafts.push({ path, baseline, text, })
  }
  let snapshot : Checkpoint = { version: 1, active, drafts, }
  store.save(@json.ToJson::to_json(snapshot).stringify()) catch {
    _ => {
      r.warning = "Recovery write failed · save files manually"
      return false
    }
  }
  r.warning = ""
  true
}

///|
/// A checkpoint that came due while a frame waits in flight, as for a hidden window that gets no
/// resend: the background step cannot run until the gate reopens, but writing the draft needs no
/// Signal write. The warning it may change is shown by the next background step.
fn Studio::checkpoint_held(self : Studio) -> Unit {
  guard self.driver.graph().is_write_gate_closed() else { return }
  let due = self.recovery.due
  guard due != 0UL && @host.host_now_ns() >= due else { return }
  ignore(self.flush_recovery())
  self.checkpoint_unseen = true
}

///|
fn Studio::allocate_key(self : Studio) -> UInt64 {
  let key = self.next_key
  self.next_key += 1UL
  key
}

///|
fn Document::save(self : Document) -> Bool {
  guard self.file is Some(file) && !self.buffer.is_composing() else {
    return false
  }
  if !self.dirty() {
    return true
  }
  let next = file.save(self.buffer.text()) catch {
    err => {
      self.conflict = err is Conflict
      self.error = document_error(err)
      return false
    }
  }
  self.file = Some(next)
  self.recovered = false
  self.buffer.checkpoint()
  self.conflict = false
  self.error = ""
  true
}

///|
fn Studio::paths(self : Studio) -> Array[String] {
  let paths = self.documents
    .keys()
    .filter(p => p != "" || self.documents[p].dirty())
    .to_array()
  paths.sort()
  paths
}

///|
fn Studio::buffer_items(self : Studio) -> Array[@widgets.CommandItem] {
  self
  .paths()
  .map(path => {
    let doc = self.documents[path]
    @widgets.CommandItem::new(
      doc.key.to_uint(),
      if path == "" {
        "Welcome (scratch)"
      } else {
        path
      },
      shortcut_label=if doc.dirty() { "Unsaved" } else { "" },
    )
  })
}

///|
fn Studio::cancel_close(self : Studio) -> Unit {
  self.pending_close = None
  self.recovery.exit_warning = false
  self.closing_window = false
  self.review_next = false
}

///|
fn Studio::request_close(self : Studio, path : String) -> Unit {
  let doc = self.documents[path]
  if doc.buffer.is_composing() {
    self.cancel_close()
    self.show_document(path)
    doc.error = "Finish composition before closing"
  } else if doc.dirty() {
    self.show_document(path)
    self.pending_close = Some(path)
  } else {
    self.retire(path)
  }
}

///|
fn Studio::review_window(self : Studio) -> Unit {
  self.closing_window = true
  let current = self.path
  if self.documents.get(current) is Some(doc) &&
    (doc.dirty() || doc.buffer.is_composing()) {
    self.request_close(current)
    return
  }
  for path, doc in self.documents {
    if doc.dirty() || doc.buffer.is_composing() {
      self.request_close(path)
      return
    }
  }
  // Undoing to clean and immediately quitting must retire the last checkpoint.
  let r = self.recovery
  if r.store is Some(_) &&
    (r.due != 0UL || r.warning != "") &&
    !self.flush_recovery() {
    r.exit_warning = true
    return
  }
  r.exit_warning = false
  self.exit_ready = true
}

///|
fn Studio::scratch(self : Studio) -> Document {
  self.new_document(welcome, MoonBit, None)
}

///|
fn Studio::retire(self : Studio, path : String) -> Unit {
  if self.documents.get(path) is Some(doc) {
    self.documents.remove(path)
    self.release(doc)
  }
  if self.documents.get("") is None {
    self.documents[""] = self.scratch()
  }
  self.show_document(self.paths().get(0).unwrap_or(""))
}

///|
/// Disposes a closed or replaced document. A mounted editor still shows its buffer, so its scope
/// waits until the editor unmounts.
fn Studio::release(self : Studio, doc : Document) -> Unit {
  if self.mounted is Some((key, _)) && key == doc.key {
    self.retired.push(doc)
  } else {
    doc.scope.dispose()
  }
}

///|
/// The editor showing `field` was unmounted: closed documents it no longer shows go now.
fn Studio::unmounted(self : Studio, field : @signal.NodeHandle) -> Unit {
  if self.mounted is Some((_, current)) && current.id() == field.id() {
    self.mounted = None
  }
  let live = match self.mounted {
    Some((key, _)) => key
    None => 0UL
  }
  let kept = self.retired.filter(doc => doc.key == live)
  for doc in self.retired {
    if doc.key != live {
      doc.scope.dispose()
    }
  }
  self.retired.clear()
  self.retired.append(kept)
}

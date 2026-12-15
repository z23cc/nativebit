///|
priv struct Studio {
  root : String
  tree : @filetree.Tree
  mut rows : Array[@filetree.Row]
  mut list : @base.VirtualListModel
  documents : Map[String, Document]
  mut path : String
  mut dock : @dock.DockState
  mut width : Int32
  mut height : Int32
  shell : Shell
  mut command : @base.TextInputModel
  notice : String
  mut file_notice : String
}

///|
priv enum Msg {
  Dock(@dock.DockEvent)
  Resize(Int32, Int32)
  Files(@base.VirtualListEvent, String?)
  Refresh
  Edit(String, @editor.Msg)
  Save(String)
  Reload(String)
  ConfirmReload(String)
  CancelReload(String)
  NextBuffer
  Input(@base.TextInputEvent)
  TerminalChanged
  FilesChanged
}

///|
fn Studio::reload_rows(self : Studio) -> Unit {
  let active = self.rows.get(self.list.active).map(r => r.path)
  let selected = self.tree.selected()
  self.rows = self.tree.rows()
  let index = fn(path : String?) {
    self.rows.search_by(r => Some(r.path) == path).unwrap_or(-1)
  }
  self.list = { ..self.list, active: index(active), selected: index(selected), }
}

///|
fn Studio::activate(self : Studio, path : String) -> Unit {
  guard self.rows.search_by(r => r.path == path) is Some(index) else { return }
  let row = self.rows[index]
  ignore(self.tree.select(path))
  self.file_notice = ""
  if row.kind == Directory {
    if path == "" {
      ignore(self.tree.refresh(""))
    } else if !self.tree.toggle(path) {
      self.file_notice = "Folder limit reached"
    }
    self.reload_rows()
    return
  }
  guard row.kind == File else {
    self.file_notice = "Only regular files can be opened"
    return
  }
  if self.documents.get(path) is None {
    guard self.documents.length() < 17 else {
      self.file_notice = "16 buffers open"
      return
    }
    let doc = open_document(
      self.root,
      path,
      10000UL + self.documents.length().to_uint64(),
    ) catch {
      err => {
        self.file_notice = document_error(err)
        return
      }
    }
    self.documents[path] = doc
  }
  self.show_document(path)
}

///|
fn Studio::show_document(self : Studio, path : String) -> Unit {
  if self.documents.get(self.path) is Some(previous) {
    previous.confirm_reload = false
  }
  self.path = path
  self.dock = @dock.DockState::new(
    self.dock.layout().select("Editor") catch {
      _ => return
    },
  )
}

///|
fn update(s : Studio, msg : Msg) -> Studio {
  match msg {
    Resize(w, h) => {
      s.width = w
      s.height = h
    }
    Dock(event) => s.dock = s.dock.update(event)
    Files(event, path) => {
      // A list event may have been queued before a watch changed row order.
      let event = match (event, path) {
        (Activate(_), Some(name)) | (SetActive(_), Some(name)) => {
          guard s.rows.search_by(r => r.path == name) is Some(i) else {
            return s
          }
          if event is Activate(_) {
            @base.VirtualListEvent::Activate(i)
          } else {
            @base.VirtualListEvent::SetActive(i)
          }
        }
        _ => event
      }
      let (list, outcome) = @base.virtual_list_update(
        s.list,
        event,
        s.rows.length(),
      )
      s.list = list
      if outcome is Activated(_) && path is Some(name) {
        s.activate(name)
      }
    }
    Refresh => {
      s.file_notice = ""
      for row in s.rows {
        if row.folder is Some(_) {
          ignore(s.tree.refresh(row.path))
        }
      }
      s.reload_rows()
    }
    Edit(path, event) =>
      if s.documents.get(path) is Some(doc) {
        doc.confirm_reload = false
        doc.buffer = @editor.update(doc.buffer, event)
        if !doc.conflict {
          doc.error = ""
        }
      }
    NextBuffer => {
      let paths = s.documents.keys().filter(p => p != "").to_array()
      paths.sort()
      if !paths.is_empty() {
        let index = paths.search_by(p => p == s.path).unwrap_or(-1)
        let next = paths[(index + 1) % paths.length()]
        ignore(s.tree.select(next))
        s.reload_rows()
        s.show_document(next)
      }
    }
    Save(path) | Reload(path) | ConfirmReload(path) | CancelReload(path) => {
      guard path == s.path &&
        s.documents.get(path) is Some(doc) &&
        doc.file is Some(file) else {
        return s
      }
      let confirmed = doc.confirm_reload
      doc.confirm_reload = false
      guard !doc.buffer.is_composing() else { return s }
      match msg {
        Save(_) =>
          if doc.dirty() && !confirmed {
            doc.file = Some(
              file.save(doc.buffer.text()) catch {
                err => {
                  doc.conflict = err is Conflict
                  doc.error = document_error(err)
                  return s
                }
              },
            )
            doc.buffer = doc.buffer.checkpoint()
            doc.conflict = false
            doc.error = ""
          }
        Reload(_) | ConfirmReload(_) => {
          if msg is ConfirmReload(_) && !confirmed {
            return s
          }
          if msg is Reload(_) && doc.dirty() {
            doc.confirm_reload = true
            return s
          }
          // Use a fresh editor subtree so old input and scroll state do not survive a reload.
          let replacement = open_document(s.root, path, doc.key + 32UL) catch {
            err => {
              doc.error = document_error(err)
              return s
            }
          }
          s.documents[path] = replacement
        }
        _ => ()
      }
    }
    Input(event) => {
      let (input, result) = @base.text_input_update(s.command, event)
      s.command = input
      if result is Submitted(line) && s.shell.enqueue(line) {
        s.command = @base.TextInputModel::new()
      }
    }
    TerminalChanged => ()
    FilesChanged => s.reload_rows()
  }
  s
}

///|
priv struct Studio {
  root : String
  native_toolbar : Bool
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
  recovery : Recovery
  search : Search
  mut next_key : UInt64
  mut pending_close : String?
  mut closing_window : Bool
  mut exit_ready : Bool
  mut review_next : Bool
  mut focus_editor : Bool
  mut find_open : Bool
  mut picker : @base.CommandPaletteModel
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
  CloseWindow
  RetryRecovery
  LeaveRecovery
  CancelExit
  CloseBuffer(String)
  SaveAndClose(String)
  CancelClose(String)
  DiscardAndClose(String)
  ReviewNext(String)
  Picker(@base.CommandPaletteEvent)
  FromEditor(UInt64, Msg)
  PreviousBuffer
  NextBuffer
  ToggleFind
  OpenSearch
  SearchEdit(@engine.TextEditState)
  SearchPick(UInt64, Int32)
  SearchMove(UInt64, Int32)
  SearchScroll(UInt64, Int32)
  SearchRefresh
  SearchDismiss
  SearchChanged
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
  guard self.can_search() else { return }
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
    let doc = open_document(self.root, path, self.allocate_key()) catch {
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
  if self.path != path && self.documents[path].dirty() {
    self.recovery.schedule()
  }
  self.focus_editor = false
  if self.path != path {
    self.find_open = false
  }
  self.path = path
  ignore(self.tree.select(path))
  self.reload_rows()
  self.dock = @dock.DockState::new(
    self.dock.layout().select("Editor") catch {
      _ => return
    },
  )
}

///|
fn update(s : Studio, msg : Msg) -> Studio {
  if s.exit_ready {
    return s
  }
  if s.recovery.exit_warning {
    match msg {
      RetryRecovery => s.review_window()
      LeaveRecovery => s.exit_ready = true
      CancelExit => s.cancel_close()
      Resize(w, h) => {
        s.width = w
        s.height = h
      }
      FilesChanged => s.reload_rows()
      _ => ()
    }
    return s
  }
  let q = s.search
  if q.open {
    match msg {
      SearchEdit(edit) => {
        q.edit = edit
        if !edit.has_marked() && edit.committed_text() != q.query {
          q.restart(edit.committed_text())
        }
      }
      SearchRefresh => if !q.edit.has_marked() { q.restart(q.query) }
      SearchDismiss => q.stop()
      SearchMove(g, row) =>
        if q.generation == g && q.results.get(row) is Some(_) {
          q.row = row
        }
      SearchScroll(g, bucket) => if q.generation == g { q.bucket = bucket }
      SearchPick(g, row) => s.jump_to_result(g, row)
      CloseWindow => {
        q.stop()
        s.review_window()
      }
      Resize(w, h) => {
        s.width = w
        s.height = h
      }
      FilesChanged => s.reload_rows()
      _ => ()
    }
    return s
  }
  match msg {
    OpenSearch =>
      if s.can_search() {
        // Re-arm editor autofocus for a new jump, even within the same buffer.
        s.focus_editor = false
        q.open = true
        q.edit = @engine.TextEditState::new(text=q.query)
        q.restart(q.query)
      }
    SearchEdit(_)
    | SearchMove(_, _)
    | SearchPick(_, _)
    | SearchScroll(_, _)
    | SearchRefresh
    | SearchDismiss
    | SearchChanged => ()
    CancelExit | LeaveRecovery | RetryRecovery => ()
    FromEditor(key, event) =>
      if s.documents.get(s.path) is Some(doc) && doc.key == key {
        return update(s, event)
      }
    CloseWindow =>
      if s.pending_close is None {
        s.picker = @base.CommandPaletteModel::closed()
        s.review_window()
      }
    CloseBuffer(path) =>
      if s.pending_close is None && path == s.path && path != "" {
        s.request_close(path)
      }
    CancelClose(path) => if s.pending_close == Some(path) { s.cancel_close() }
    ReviewNext(path) =>
      if s.pending_close == Some(path) {
        s.review_next = false
      }
    SaveAndClose(path) | DiscardAndClose(path) =>
      if !s.review_next && s.pending_close == Some(path) && path == s.path {
        let doc = s.documents[path]
        if msg is SaveAndClose(_) && !doc.save() {
          return s
        }
        let quitting = s.closing_window
        s.cancel_close()
        s.retire(path)
        ignore(s.flush_recovery())
        if quitting {
          s.review_window()
          s.review_next = s.pending_close is Some(_)
        }
      }
    Picker(event) =>
      if s.picker.open || (event is Open && s.can_search()) {
        if event is Open {
          s.focus_editor = false
        }
        let (picker, outcome) = @base.command_palette_update(
          s.picker,
          event,
          s.buffer_items(),
        )
        s.picker = picker
        if outcome is Run(id) {
          for path, doc in s.documents {
            if doc.key.to_uint() == id {
              s.show_document(path)
              s.focus_editor = true
              break
            }
          }
        }
      }
    Resize(w, h) => {
      s.width = w
      s.height = h
    }
    Dock(event) => {
      s.focus_editor = false
      s.dock = s.dock.update(event)
    }
    Files(event, path) => {
      if s.pending_close is Some(_) || s.picker.open {
        return s
      }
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
        if s.pending_close == Some(path) {
          s.cancel_close()
        }
        doc.confirm_reload = false
        let before = doc.buffer.text()
        doc.buffer = @editor.update(doc.buffer, event)
        if doc.buffer.text() != before {
          s.recovery.schedule()
        }
        if !doc.conflict {
          doc.error = ""
        }
      }
    ToggleFind =>
      if s.native_toolbar &&
        s.can_search() &&
        !s.documents[s.path].confirm_reload {
        s.find_open = !s.find_open
        s.focus_editor = !s.find_open
      }
    NextBuffer | PreviousBuffer => {
      if !s.can_search() {
        return s
      }
      let paths = s.paths()
      if !paths.is_empty() {
        let index = paths.search_by(p => p == s.path).unwrap_or(-1)
        let n = paths.length()
        let next = if msg is PreviousBuffer {
          paths[(index.max(0) + n - 1) % n]
        } else {
          paths[(index + 1) % n]
        }
        s.show_document(next)
        s.focus_editor = true
      }
    }
    Save(path) | Reload(path) | ConfirmReload(path) | CancelReload(path) => {
      guard path == s.path &&
        path != "" &&
        s.pending_close is None &&
        s.documents.get(path) is Some(doc) else {
        return s
      }
      let confirmed = doc.confirm_reload
      doc.confirm_reload = false
      guard !doc.buffer.is_composing() else { return s }
      match msg {
        Save(_) => if !confirmed && doc.save() { ignore(s.flush_recovery()) }
        Reload(_) | ConfirmReload(_) => {
          if msg is ConfirmReload(_) && !confirmed {
            return s
          }
          if msg is Reload(_) && doc.dirty() {
            doc.confirm_reload = true
            return s
          }
          // Use a fresh editor subtree so old input and scroll state do not survive a reload.
          let replacement = open_document(s.root, path, s.allocate_key()) catch {
            err => {
              doc.error = document_error(err)
              return s
            }
          }
          s.documents[path] = replacement
          ignore(s.flush_recovery())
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

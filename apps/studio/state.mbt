///|
/// The Studio's state. `update` is the only place it changes; it bumps `rev`, which every view
/// binding reads before the plain fields it shows.
priv struct Studio {
  driver : @signal.SceneDriver
  window : @signal_work.WindowContext
  owner : @signal.Scope
  rev : @signal.Signal[Int32]
  root : String
  native_toolbar : Bool
  mut language_installed : Bool
  mut language_drafts : Bool
  mut workspace_language : WorkspaceLanguage?
  mut language_server : String?
  mut language : LanguageSession?
  back : Array[NavigationPoint]
  forward : Array[NavigationPoint]
  tree : @filetree.Tree
  mut rows : Array[@filetree.Row]
  /// The file list's cursor and chosen row, shared with the list widget.
  active : @signal.Signal[Int32]
  selected : @signal.Signal[Int32]
  documents : Map[String, Document]
  mut path : String
  dock : @signal.Signal[@dock.DockState]
  mut width : Int32
  mut height : Int32
  shell : Shell
  command : @signal.TextBuffer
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
  /// The frame work of the mounted window: background polling and post-layout reveals.
  mut work : @signal_work.FrameWork?
  /// A checkpoint written while the write gate was closed, not shown yet.
  mut checkpoint_unseen : Bool
  commands : @signal.Signal[@widgets.CommandPaletteModel]
  picker : @signal.Signal[@widgets.CommandPaletteModel]
  /// The document whose editor is mounted, and its document field.
  mut mounted : (UInt64, @signal.NodeHandle)?
  /// Stable row keys of the file list, by path, for the rows it shows now.
  row_ids : Map[String, UInt64]
  /// The next row key; keys are never reused, so a new path never takes an old row's key.
  mut next_row_id : UInt64
}

///|
fn line_filter() -> @signal.InputFilterSpec {
  // The shell command and the search query keep tabs and are never cut short behind the user's
  // back; a single line still takes no line break.
  { max_utf16_len: 0x7FFF_FFFF, allow: Any, drop_rejected: true, }
}

///|
fn Studio::new(
  driver : @signal.SceneDriver,
  root : String,
  tree : @filetree.Tree,
  shell : Shell,
  layout : @dock.DockLayout,
  width : Int32,
  height : Int32,
  native_toolbar~ : Bool,
  notice~ : String,
) -> Studio {
  let owner = driver.root_scope()
  {
    driver,
    window: @signal_work.WindowContext::new(driver),
    owner,
    rev: owner.signal(0),
    root,
    native_toolbar,
    language_installed: false,
    language_drafts: false,
    workspace_language: None,
    language_server: None,
    language: None,
    back: [],
    forward: [],
    tree,
    rows: tree.rows(),
    active: owner.signal(-1),
    selected: owner.signal(-1),
    documents: {},
    path: "",
    dock: owner.signal(@dock.DockState::new(layout)),
    width,
    height,
    shell,
    command: @signal.TextBuffer::new(owner, filter=line_filter()),
    notice,
    file_notice: "",
    next_key: 10000UL,
    recovery: Recovery::new(),
    search: Search::new(owner),
    pending_close: None,
    closing_window: false,
    exit_ready: false,
    review_next: false,
    focus_editor: false,
    find_open: false,
    work: None,
    checkpoint_unseen: false,
    commands: owner.signal(@widgets.CommandPaletteModel::closed()),
    picker: owner.signal(@widgets.CommandPaletteModel::closed()),
    mounted: None,
    row_ids: {},
    next_row_id: 1UL,
  }
}

///|
/// Wakes every view binding.
fn Studio::touch(self : Studio) -> Unit {
  self.rev.update(n => n + 1)
}

///|
/// Subscribes the calling binding to every change.
fn Studio::watch(self : Studio) -> Unit {
  self.rev.get() |> ignore
}

///|
/// Applies `msg` as application input.
fn Studio::send(self : Studio, msg : Msg) -> Unit {
  self.window.invoke(() => update(self, msg) |> ignore) |> ignore
}

///|
priv enum ListEvent {
  Activate(Int32)
}

///|
priv enum Msg {
  Navigate(NavigationAction)
  Files(ListEvent, String?)
  Refresh
  Edit(String, EditorCmd)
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
  OpenCommands(Array[@widgets.CommandItem])
  ShowPanel(String)
  OpenPicker
  PickBuffer(UInt32)
  FromEditor(UInt64, Msg)
  PreviousBuffer
  NextBuffer
  ToggleFind
  OpenSearch
  SearchEdit(@engine.TextEditState)
  SearchPick(UInt64, Int32)
  SearchMove(UInt64, Int32)
  SearchRefresh
  SearchDismiss
  SearchChanged
  Submit(String)
  TerminalChanged
  FilesChanged
}

///|
fn Studio::row_id(self : Studio, path : String) -> UInt64 {
  match self.row_ids.get(path) {
    Some(id) => id
    None => {
      let id = self.next_row_id
      self.next_row_id += 1UL
      self.row_ids[path] = id
      id
    }
  }
}

///|
fn Studio::reload_rows(self : Studio) -> Unit {
  let active = self.rows.get(self.active.peek()).map(r => r.path)
  let selected = self.tree.selected()
  self.rows = self.tree.rows()
  let live : Set[String] = Set(self.rows.map(row => row.path))
  let gone = self.row_ids.keys().filter(path => !live.contains(path)).collect()
  for path in gone {
    self.row_ids.remove(path)
  }
  let index = fn(path : String?) {
    self.rows.search_by(r => Some(r.path) == path).unwrap_or(-1)
  }
  self.active.set_if_changed(index(active)) |> ignore
  self.selected.set_if_changed(index(selected)) |> ignore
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
    let doc = self.open_document(path) catch {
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
  let layout = self.dock.peek().layout().select("Editor") catch { _ => return }
  self.dock.set(@dock.DockState::new(layout))
}

///|
/// Moves keyboard focus to the active document once its editor is mounted, after the input that
/// asked has settled: a closing dialog hands focus back to its opener first.
fn Studio::request_editor_focus(self : Studio) -> Unit {
  self.focus_editor = true
  // Outside an input there is nothing to settle; mounting the editor applies the request.
  if self.driver.graph().is_busy() {
    self.driver.push_app_input(self.owner, () => self.apply_editor_focus())
    |> ignore
  }
}

///|
fn Studio::apply_editor_focus(self : Studio) -> Unit {
  guard self.focus_editor &&
    self.mounted is Some((key, field)) &&
    self.documents.get(self.path) is Some(doc) &&
    doc.key == key &&
    field.is_alive() else {
    return
  }
  self.focus_editor = false
  self.driver.focus_id(field.id()) |> ignore
}

///|
fn update(s : Studio, msg : Msg) -> Studio {
  s.touch()
  if s.exit_ready {
    return s
  }
  if s.recovery.exit_warning {
    match msg {
      RetryRecovery => s.review_window()
      LeaveRecovery => s.exit_ready = true
      CancelExit => s.cancel_close()
      FilesChanged => s.reload_rows()
      _ => ()
    }
    return s
  }
  if s.language is Some(session) && session.location_picker_open() {
    match msg {
      CloseWindow => {
        session.close_rename()
        session.problems.model.set(@widgets.CommandPaletteModel::closed())
        session.problems.preview.set(None)
        session.references.set(@widgets.CommandPaletteModel::closed())
        session.symbols.model.set(@widgets.CommandPaletteModel::closed())
        s.review_window()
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
        if edit != q.edit.state() {
          s.driver.set_edit_state(q.edit, edit) |> ignore
        }
        s.search_typed()
      }
      SearchRefresh => if !q.edit.is_composing() { q.restart(q.query) }
      SearchDismiss => q.stop()
      SearchMove(g, row) =>
        if q.generation == g && q.results.get(row) is Some(_) {
          q.row = row
        }
      SearchPick(g, row) => s.jump_to_result(g, row)
      CloseWindow => {
        q.stop()
        s.review_window()
      }
      FilesChanged => s.reload_rows()
      _ => ()
    }
    return s
  }
  match msg {
    OpenSearch =>
      if s.can_search() {
        // Re-arm editor focus for a new jump, even within the same buffer.
        s.focus_editor = false
        q.open = true
        s.driver.reload_text(q.edit, q.query) |> ignore
        q.restart(q.query)
      }
    SearchEdit(_)
    | SearchMove(_, _)
    | SearchPick(_, _)
    | SearchRefresh
    | SearchDismiss
    | SearchChanged => ()
    CancelExit | LeaveRecovery | RetryRecovery => ()
    Navigate(action) => s.navigate(action)
    FromEditor(key, event) =>
      if s.documents.get(s.path) is Some(doc) && doc.key == key {
        return update(s, event)
      }
    CloseWindow =>
      if s.pending_close is None {
        s.commands.set_if_changed(@widgets.CommandPaletteModel::closed())
        |> ignore
        s.picker.set_if_changed(@widgets.CommandPaletteModel::closed())
        |> ignore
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
    OpenCommands(items) =>
      if s.can_search() {
        s.focus_editor = false
        let (model, _) = @widgets.command_palette_update(
          s.commands.peek(),
          Open,
          items,
          "",
        )
        s.commands.set(model)
      }
    ShowPanel(id) =>
      if s.can_search() {
        s.dock.update(state => state.update(Select(id)))
        if id == "Editor" {
          s.request_editor_focus()
        }
      }
    OpenPicker =>
      if !s.picker.peek().open && s.can_search() {
        s.focus_editor = false
        let (picker, _) = @widgets.command_palette_update(
          s.picker.peek(),
          Open,
          s.buffer_items(),
          "",
        )
        s.picker.set(picker)
      }
    PickBuffer(id) =>
      if s.pending_close is None && !s.recovery.exit_warning {
        for path, doc in s.documents {
          if doc.key.to_uint() == id {
            s.show_document(path)
            s.request_editor_focus()
            break
          }
        }
      }
    Files(event, path) => {
      if s.pending_close is Some(_) ||
        s.picker.peek().open ||
        s.commands.peek().open {
        return s
      }
      // A list event may have been queued before a watch changed row order.
      let index = match (event, path) {
        (Activate(_), Some(name)) => {
          guard s.rows.search_by(r => r.path == name) is Some(i) else {
            return s
          }
          i
        }
        (Activate(i), None) => i
      }
      guard index >= 0 && index < s.rows.length() else { return s }
      s.active.set_if_changed(index) |> ignore
      s.selected.set_if_changed(index) |> ignore
      if path is Some(name) {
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
    Edit(path, cmd) =>
      if s.documents.get(path) is Some(doc) {
        s.apply_editor(doc, cmd)
        s.edited(path, doc)
      }
    ToggleFind =>
      if s.native_toolbar &&
        s.can_search() &&
        !s.documents[s.path].confirm_reload {
        s.find_open = !s.find_open
        if s.find_open {
          s.focus_editor = false
        } else {
          s.request_editor_focus()
        }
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
        s.request_editor_focus()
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
          // A fresh editor, so old input, history and scroll state do not survive a reload.
          let replacement = s.open_document(path) catch {
            err => {
              doc.error = document_error(err)
              return s
            }
          }
          s.documents[path] = replacement
          doc.text.close()
          ignore(s.flush_recovery())
        }
        _ => ()
      }
    }
    Submit(line) =>
      if !s.command.is_composing() && s.shell.enqueue(line) {
        s.driver.reload_text(s.command, "") |> ignore
      }
    TerminalChanged => ()
    FilesChanged => s.reload_rows()
  }
  s
}

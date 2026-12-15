///|
fn defaults() -> @workspace.WorkspaceSnapshot raise {
  let layout = @dock.DockLayout::new(
    Split(
      "columns",
      Horizontal,
      0.22,
      Tabs("sidebar", ["Files"], Some("Files")),
      Split(
        "rows",
        Vertical,
        0.64,
        Tabs("document", ["Editor"], Some("Editor")),
        Tabs("console", ["Terminal", "Activity"], Some("Terminal")),
      ),
    ),
  )
  @workspace.WorkspaceSnapshot::new(
    layout,
    @workspace.WindowGeometry::new(width_pt=1160, height_pt=780),
  )
}

///|
let welcome : String =
  #|///|
  #|/// Open a file, edit it, then click Save or press ⌘S.
  #|/// Close a buffer with ⌘W. Browse open files with ⌘P.
  #|/// Find text across the project with ⇧⌘F.
  #|fn main {
  #|  println("Hello, NativeBit!")
  #|}
  #|

///|
fn studio_toolbar() -> @host.Toolbar[Studio, Msg] {
  let button = fn(
    label : String,
    symbol : String,
    action : (Studio) -> Msg?,
  ) -> @host.ToolbarItem[Studio, Msg] {
    {
      label,
      symbol,
      action: s => {
        if s.exit_ready ||
          s.search.open ||
          !s.can_search() ||
          s.documents[s.path].confirm_reload {
          None
        } else {
          action(s)
        }
      },
    }
  }
  let editor = fn(
    label : String,
    symbol : String,
    action : (String, Document) -> Msg?,
  ) {
    button(label, symbol, s => {
      guard s.dock.content_bounds("Editor", s.bounds()) is Some(_) else {
        return None
      }
      action(s.path, s.documents[s.path])
    })
  }
  let cycle = fn(s : Studio, msg : Msg) {
    let paths = s.paths()
    if paths.length() > 1 || (paths.length() == 1 && paths[0] != s.path) {
      Some(msg)
    } else {
      None
    }
  }
  @host.Toolbar::grouped(
    [
      [
        editor("Undo", "arrow.uturn.backward", (path, doc) => {
          if doc.buffer.can_undo() {
            Some(Edit(path, Undo))
          } else {
            None
          }
        }),
        editor("Redo", "arrow.uturn.forward", (path, doc) => {
          if doc.buffer.can_redo() {
            Some(Edit(path, Redo))
          } else {
            None
          }
        }),
        editor("Toggle find and replace", "text.magnifyingglass", (_, _) => {
          Some(ToggleFind)
        }),
      ],
      [
        editor("Save", "square.and.arrow.down", (path, doc) => {
          if path != "" && doc.file is Some(_) && doc.dirty() {
            Some(Save(path))
          } else {
            None
          }
        }),
        editor("Reload from disk", "arrow.counterclockwise", (path, _) => {
          if path != "" {
            Some(Reload(path))
          } else {
            None
          }
        }),
        editor("Close buffer", "xmark.rectangle", (path, _) => {
          if path != "" {
            Some(CloseBuffer(path))
          } else {
            None
          }
        }),
      ],
      [
        button("Refresh files", "arrow.clockwise", _ => Some(Refresh)),
        button("Search project", "magnifyingglass", _ => Some(OpenSearch)),
      ],
    ],
    navigation=[
      button("Open buffers", "rectangle.stack", s => {
        if s.paths().is_empty() {
          None
        } else {
          Some(Picker(Open))
        }
      }),
      button("Previous buffer", "chevron.left", s => cycle(s, PreviousBuffer)),
      button("Next buffer", "chevron.right", s => cycle(s, NextBuffer)),
    ],
    dark=true,
  )
}

///|
fn run(smoke : Bool) -> Unit raise {
  let root = @env.get_env_var("NATIVEBIT_STUDIO_ROOT").unwrap_or(".")
  let store = match @env.get_env_var("NATIVEBIT_STUDIO_LAYOUT") {
    Some(path) => Some(@workspace_store.WorkspaceStore::new(path))
    None => None
  }
  let initial = defaults()
  let (snapshot, restored, can_save) = match store {
    None => (initial, false, false)
    Some(file) =>
      match file.restore(initial) {
        Restored(saved) => (saved, true, true)
        Defaults(_, reason) => (initial, false, reason is None)
      }
  }
  let size = snapshot.geometry()
  let service = @files.Service::new(root)
  defer service.dispose()
  let shell = Shell::new()
  defer shell.stream.dispose()
  let state : Studio = {
    root,
    native_toolbar: @env.args().get(1) != Some("--nb-snapshot"),
    shell,
    tree: @filetree.Tree::new(),
    rows: [],
    list: @base.VirtualListModel::new(),
    documents: {
      "": Document::new(
        9000UL,
        @editor.State::new(welcome, language=MoonBit),
        None,
      ),
    },
    path: "",
    dock: @dock.DockState::new(snapshot.layout()),
    width: size.width_pt,
    height: size.height_pt,
    command: @base.TextInputModel::new(),
    file_notice: "",
    next_key: 10000UL,
    recovery: Recovery::new(),
    search: Search::new(),
    pending_close: None,
    closing_window: false,
    exit_ready: false,
    review_next: false,
    focus_editor: false,
    find_open: false,
    picker: @base.CommandPaletteModel::closed(),
    notice: if !can_save && store is Some(_) {
      "Layout unreadable · original preserved"
    } else {
      "Scratch buffer · copy edits before closing"
    },
  }
  ignore(service.pump(state.tree))
  state.rows = state.tree.rows()
  let app : @element.App[Studio, Msg] = {
    update,
    view,
    on_host: signal => {
      match signal {
        ViewportChanged(w, h, scale) if scale > 0.0 =>
          Some(
            Resize(
              (Float::from_int(w) / scale).to_int(),
              (Float::from_int(h) / scale).to_int(),
            ),
          )
        _ => None
      }
    },
  }
  if !state.native_toolbar {
    @host.run(
      app,
      state,
      title="NativeBit Studio",
      width=state.width,
      height=state.height,
      nbax_v4=true,
    )
    return
  }
  defer state.recovery.dispose()
  defer state.search.stop()
  if !smoke && @env.get_env_var("NATIVEBIT_STUDIO_DRAFTS") is Some(drafts) {
    state.enable_recovery(drafts)
  }
  let source : @element.WindowSource[Studio, Msg] = @element.WindowSource::new(
    s => {
      let files_changed = service.pump(s.tree)
      let search_changed = s.pump_search()
      let due = s.recovery.due
      let checkpoint = due != 0UL && @host.host_now_ns() >= due
      if checkpoint {
        ignore(s.flush_recovery())
      }
      let dirty = shell.poll(s.dock.content_bounds("Terminal", s.bounds())) catch {
        err => {
          shell.status = @debug.to_string(err)
          shell.writable = false
          shell.stream.dispose()
          true
        }
      }
      if files_changed {
        Message(FilesChanged)
      } else if search_changed {
        Message(SearchChanged)
      } else if dirty || checkpoint {
        Message(TerminalChanged)
      } else {
        Waiting
      }
    },
    active=() => {
      state.search.active() ||
      state.recovery.due != 0UL ||
      service.active() ||
      shell.stream.active() ||
      smoke
    },
  )
  let deadline = @host.host_now_ns() + 10000000000UL
  let mut phase = 0
  @host.run_windows(
    app,
    manager => {
      ignore(
        manager.open(
          state,
          title="NativeBit Studio",
          width=state.width,
          height=state.height,
          source~,
        ),
      )
    },
    nbax_v4=true,
    toolbar=studio_toolbar(),
    on_close=_ => Some(CloseWindow),
    on_turn=manager => {
      if state.exit_ready && manager.ids().get(0) is Some(closing) {
        ignore(manager.close(closing))
        return
      }
      guard smoke && manager.ids().get(0) is Some(id) else { return }
      assert_true(@host.host_now_ns() < deadline)
      if phase == 0 &&
        state.rows.search_by(r => r.path == "demo.mbt") is Some(i) {
        assert_true(manager.post(id, Files(Activate(i), Some("demo.mbt"))))
        assert_eq(state.path, "demo.mbt")
        assert_true(manager.post(id, Edit(state.path, SetQuery("main"))))
        assert_true(
          manager.post(id, Edit(state.path, SetReplacement("example"))),
        )
        assert_true(manager.post(id, Edit(state.path, ReplaceAll)))
        assert_true(
          state.documents[state.path].buffer.text().contains("example"),
        )
        let other = state.rows
          .search_by(r => r.path == "untouched.txt")
          .unwrap()
        assert_true(
          manager.post(id, Files(Activate(other), Some("untouched.txt"))),
        )
        assert_eq(state.path, "untouched.txt")
        assert_true(manager.post(id, Edit("demo.mbt", Undo)))
        assert_true(
          state.documents[state.path].buffer.text().contains("Unrelated file"),
        )
        assert_true(manager.post(id, Files(Activate(i), Some("demo.mbt"))))
        assert_true(state.documents[state.path].buffer.text().contains("main"))
        assert_true(manager.post(id, Edit(state.path, Redo)))
        assert_true(
          state.documents[state.path].buffer.text().contains("example"),
        )
        let command = "printf 'STUDIO_%s\\n' READY"
        assert_true(
          manager.post(
            id,
            Input(Edit(@engine.TextEditState::new(text=command))),
          ),
        )
        assert_eq(state.command.edit.committed_text(), command)
        assert_true(manager.post(id, Input(Submit(command))))
        assert_eq(state.command.edit.committed_text(), "")
        phase = 1
      } else if phase == 1 && shell.screen.transcript().contains("STUDIO_READY") {
        phase = 2
      } else if phase == 2 {
        assert_true(manager.close(id))
        phase = 3
      }
    },
  )
  if smoke {
    assert_eq(phase, 3)
  }
  if can_save &&
    store is Some(file) &&
    !(file.restore(initial) is Defaults(_, Some(_))) {
    let geometry = @workspace.WindowGeometry::new(
      width_pt=state.width,
      height_pt=state.height,
    )
    file.save(@workspace.WorkspaceSnapshot::new(state.dock.layout(), geometry))
  }
  if smoke {
    println("STUDIO_PASS restored=" + restored.to_string())
  }
}

///|
fn main {
  run(@env.args().contains("--smoke")) catch {
    err => {
      println(@debug.to_string(err))
      @env.exit(1)
    }
  }
}

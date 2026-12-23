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
let contract_version : String = "nativebit-studio@1"

///|
fn studio_toolbar(s : Studio) -> @host.SignalToolbar {
  let button = fn(
    label : String,
    symbol : String,
    action : () -> Msg?,
  ) -> @host.SignalToolbarItem {
    let current = () => {
      if s.exit_ready ||
        s.search.open ||
        !s.can_search() ||
        s.documents[s.path].confirm_reload {
        None
      } else {
        action()
      }
    }
    {
      label,
      symbol,
      enabled: () => current() is Some(_),
      on_click: () => if current() is Some(msg) { s.send(msg) },
    }
  }
  let editor = fn(
    label : String,
    symbol : String,
    action : (String, Document) -> Msg?,
  ) {
    button(label, symbol, () => {
      guard s.dock.peek().content_bounds("Editor", s.bounds()) is Some(_) else {
        return None
      }
      action(s.path, s.documents[s.path])
    })
  }
  let cycle = fn(msg : Msg) {
    let paths = s.paths()
    if paths.length() > 1 || (paths.length() == 1 && paths[0] != s.path) {
      Some(msg)
    } else {
      None
    }
  }
  @host.SignalToolbar::grouped(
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
        button("Refresh files", "arrow.clockwise", () => Some(Refresh)),
        button("Search project", "magnifyingglass", () => Some(OpenSearch)),
      ],
    ],
    navigation=[
      button("Open buffers", "rectangle.stack", () => {
        if s.paths().is_empty() {
          None
        } else {
          Some(OpenPicker)
        }
      }),
      button("Previous buffer", "chevron.left", () => cycle(PreviousBuffer)),
      button("Next buffer", "chevron.right", () => cycle(NextBuffer)),
    ],
    dark=true,
  )
}

///|
/// The Studio as a static bundle: mounting builds the view in the host's root, and each flush
/// takes the window size.
priv struct StudioApp {
  studio : Studio
  host : @runtime_abi.RuntimeHost
  /// The window step that polls files, search, recovery and the shell; off for snapshots and
  /// tests, which drive those themselves.
  background : (() -> Bool, () -> Unit)?
}

///|
fn StudioApp::load(
  studio : Studio,
  background? : (() -> Bool, () -> Unit),
) -> StudioApp raise {
  let host = @runtime_abi.RuntimeHost::new(
    studio.driver,
    // The dialogs and the picker stack above the page.
    @runtime_abi.HostConfig::new(contract_version~, platform="macos", mount_root=(
      d,
      owner,
      key,
      layout,
    ) => d.mount_layered_root_in(owner, key, layout~)),
  )
  let app = { studio, host, background, }
  let rc = host.load_static(app)
  guard rc == 0 else { fail("studio: load failed with \{rc}") }
  app
}

///|
impl @runtime_abi.BundlePort for StudioApp with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StudioApp with fn mount(self, _, _) {
  let driver = self.host.driver()
  guard driver.root() is Some(root) else { return -1 }
  let owner = root.scope()
  guard @signal_work.FrameWork::install(driver) is Some(work) else { return -1 }
  self.studio.work = Some(work)
  let ui = @widgets.Ui::new(driver, owner, palette=studio_palette())
  guard view(ui, self.studio, owner, root) else { return -1 }
  if self.background is Some((ready, step)) {
    // A hidden window still checkpoints drafts and keeps the shell flowing; it only draws nothing.
    guard work.on_frame(owner, ready, step, while_hidden=true) else {
      return -1
    }
  }
  0
}

///|
impl @runtime_abi.BundlePort for StudioApp with fn dispatch(_, _, _, _) {
  0
}

///|
/// The window size is persisted with the layout.
impl @runtime_abi.BundlePort for StudioApp with fn flush(self) {
  let s = self.studio
  let (w, h) = self.host.driver().viewport()
  let (w, h) = (w.to_int(), h.to_int())
  if w > 0 && h > 0 && (w != s.width || h != s.height) {
    s.width = w
    s.height = h
    s.touch()
  }
  0
}

///|
impl @runtime_abi.BundlePort for StudioApp with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StudioApp with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for StudioApp with fn close(_) {
  0
}

///|
#derive(Debug)
priv suberror SmokeError {
  SmokeFailed(String)
}

///|
/// The scripted `--smoke` session, one step per host turn: edit demo.mbt, check that undo stays
/// with its own document across a switch, run a shell command, then quit without saving.
priv struct Smoke {
  mut phase : Int32
  mut failure : String?
  deadline : UInt64
}

///|
fn Smoke::check(self : Smoke, ok : Bool, what : String) -> Bool {
  if !ok && self.failure is None {
    self.failure = Some(what)
  }
  ok
}

///|
fn Smoke::turn(self : Smoke, s : Studio) -> Bool {
  if @host.host_now_ns() >= self.deadline {
    self.check(false, "timed out in phase \{self.phase}") |> ignore
    return true
  }
  // Program edits are refused while a frame is in flight; try again next turn.
  if s.driver.graph().is_write_gate_closed() {
    return false
  }
  if self.phase == 0 && s.rows.search_by(r => r.path == "demo.mbt") is Some(i) {
    s.send(Files(Activate(i), Some("demo.mbt")))
    guard self.check(s.path == "demo.mbt", "demo.mbt did not open") else {
      return true
    }
    s.send(Edit(s.path, SetQuery("main")))
    s.send(Edit(s.path, SetReplacement("example")))
    s.send(Edit(s.path, ReplaceAll))
    guard self.check(
      s.documents[s.path].buffer.text().contains("example"),
      "replace all did not apply",
    ) else {
      return true
    }
    guard s.rows.search_by(r => r.path == "untouched.txt") is Some(other) else {
      self.check(false, "untouched.txt is not listed") |> ignore
      return true
    }
    s.send(Files(Activate(other), Some("untouched.txt")))
    guard self.check(s.path == "untouched.txt", "untouched.txt did not open") else {
      return true
    }
    s.send(Edit("demo.mbt", Undo))
    guard self.check(
      s.documents[s.path].buffer.text().contains("Unrelated file"),
      "undo reached the wrong document",
    ) else {
      return true
    }
    s.send(Files(Activate(i), Some("demo.mbt")))
    guard self.check(
      s.documents[s.path].buffer.text().contains("main"),
      "delayed undo did not restore demo.mbt",
    ) else {
      return true
    }
    s.send(Edit(s.path, Redo))
    guard self.check(
      s.documents[s.path].buffer.text().contains("example"),
      "redo did not reapply the replacement",
    ) else {
      return true
    }
    let command = "printf 'STUDIO_%s\\n' READY"
    s.driver.reload_text(s.command, command) |> ignore
    guard self.check(s.command.text() == command, "shell command not typed") else {
      return true
    }
    s.send(Submit(command))
    guard self.check(s.command.text() == "", "shell command not submitted") else {
      return true
    }
    self.phase = 1
  } else if self.phase == 1 &&
    s.shell.screen.transcript().contains("STUDIO_READY") {
    self.phase = 2
  } else if self.phase == 2 {
    // demo.mbt is still dirty: the smoke run leaves without saving it.
    self.phase = 3
    return true
  }
  false
}

///|
/// The window step and its readiness: it polls files, search, the recovery checkpoint and the
/// shell, and runs while the window is hidden too.
fn Studio::background(
  self : Studio,
  service : @files.Service,
  smoke~ : Bool,
) -> (() -> Bool, () -> Unit) {
  let shell = self.shell
  let step = () => {
    let s = self
    let files_changed = service.pump(s.tree)
    let search_changed = s.pump_search()
    let due = s.recovery.due
    let flushed = due != 0UL && @host.host_now_ns() >= due
    if flushed {
      ignore(s.flush_recovery())
    }
    let checkpoint = flushed || s.checkpoint_unseen
    s.checkpoint_unseen = false
    let dirty = shell.poll(s.dock.peek().content_bounds("Terminal", s.bounds())) catch {
      err => {
        shell.status = @debug.to_string(err)
        shell.writable = false
        shell.stream.dispose()
        true
      }
    }
    if files_changed {
      s.send(FilesChanged)
    } else if search_changed {
      s.send(SearchChanged)
    } else if dirty || checkpoint {
      s.send(TerminalChanged)
    }
  }
  let ready = () => {
    self.search.active() ||
    self.recovery.due != 0UL ||
    self.checkpoint_unseen ||
    service.active() ||
    shell.stream.active() ||
    smoke
  }
  (ready, step)
}

///|
fn run(smoke : Bool) -> Unit raise {
  let snapshot = @env.args().get(1) == Some("--nb-snapshot")
  let root = @env.get_env_var("NATIVEBIT_STUDIO_ROOT").unwrap_or(".")
  let store = match @env.get_env_var("NATIVEBIT_STUDIO_LAYOUT") {
    Some(path) => Some(@workspace_store.WorkspaceStore::new(path))
    None => None
  }
  let initial = defaults()
  let (saved, restored, can_save) = match store {
    None => (initial, false, false)
    Some(file) =>
      match file.restore(initial) {
        Restored(saved) => (saved, true, true)
        Defaults(_, reason) => (initial, false, reason is None)
      }
  }
  let size = saved.geometry()
  let service = @files.Service::new(root)
  defer service.dispose()
  let shell = Shell::new()
  defer shell.stream.dispose()
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=Float::from_int(size.width_pt),
    viewport_h=Float::from_int(size.height_pt),
  )
  let tree = @filetree.Tree::new()
  let state = Studio::new(
    driver,
    root,
    tree,
    shell,
    saved.layout(),
    size.width_pt,
    size.height_pt,
    native_toolbar=!snapshot,
    notice=if !can_save && store is Some(_) {
      "Layout unreadable · original preserved"
    } else {
      "Scratch buffer · copy edits before closing"
    },
  )
  state.documents[""] = state.scratch()
  ignore(service.pump(tree))
  state.rows = tree.rows()
  if snapshot {
    // The first frame only: no window, no toolbar, no background work, nothing persisted.
    let app = StudioApp::load(state)
    @host.run_signal(
      app.host,
      title="NativeBit Studio",
      width=state.width,
      height=state.height,
    )
    return
  }
  defer state.recovery.dispose()
  defer state.search.stop()
  if !smoke {
    state.language_drafts = @env.get_env_var("NATIVEBIT_STUDIO_LSP_DRAFTS") ==
      Some("1")
    state.language_server = @env.get_env_var("NATIVEBIT_STUDIO_LSP")
  }
  if !smoke && @env.get_env_var("NATIVEBIT_STUDIO_DRAFTS") is Some(drafts) {
    state.enable_recovery(drafts)
  }
  let app = StudioApp::load(state, background=state.background(service, smoke~))
  let probe : Smoke = {
    phase: 0,
    failure: None,
    deadline: @host.host_now_ns() + 10000000000UL,
  }
  @host.run_signal(
    app.host,
    title="NativeBit Studio",
    width=state.width,
    height=state.height,
    toolbar=studio_toolbar(state),
    on_close=() => {
      state.send(CloseWindow)
      state.exit_ready
    },
    on_turn=mac => {
      state.checkpoint_held()
      if state.exit_ready || (smoke && probe.turn(state)) {
        mac.request_exit()
      }
    },
  )
  if smoke {
    if probe.failure is Some(what) {
      raise SmokeFailed(what)
    }
    guard probe.phase == 3 else {
      raise SmokeFailed("ended in phase \{probe.phase}")
    }
  }
  if can_save &&
    store is Some(file) &&
    !(file.restore(initial) is Defaults(_, Some(_))) {
    let geometry = @workspace.WindowGeometry::new(
      width_pt=state.width,
      height_pt=state.height,
    )
    file.save(
      @workspace.WorkspaceSnapshot::new(state.dock.peek().layout(), geometry),
    )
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

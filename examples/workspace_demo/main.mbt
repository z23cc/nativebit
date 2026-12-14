///|
priv struct State {
  dock : @dock.DockState
  geometry : @workspace.WindowGeometry
  store : @workspace_store.WorkspaceStore
  status : String
}

///|
priv enum Msg {
  Dock(@dock.DockEvent)
  Resize(Int32, Int32)
  Save
}

///|
fn default_snapshot() -> @workspace.WorkspaceSnapshot raise {
  let layout = @dock.DockLayout::new(
    Split(
      "main",
      Horizontal,
      0.6,
      Tabs("editor", ["readme", "notes"], Some("readme")),
      Tabs("tools", ["output"], Some("output")),
    ),
  )
  let geometry = @workspace.WindowGeometry::new(width_pt=900, height_pt=560)
  @workspace.WorkspaceSnapshot::new(layout, geometry)
}

///|
fn update(state : State, msg : Msg) -> State {
  match msg {
    Dock(event) => { ..state, dock: state.dock.update(event), }
    Resize(width, height) => {
      let geometry = @workspace.WindowGeometry::new(
        width_pt=width,
        height_pt=height,
      ) catch {
        _ => return state
      }
      { ..state, geometry, }
    }
    Save => {
      let snapshot = @workspace.WorkspaceSnapshot::new(
        state.dock.layout(),
        state.geometry,
      )
      let status = try {
        state.store.save(snapshot)
        "Workspace saved"
      } catch {
        err => "Save failed · \{@debug.to_string(err)}"
      }
      { ..state, status, }
    }
  }
}

///|
fn tab_label(id : String) -> String {
  match id {
    "readme" => "README"
    "notes" => "Notes"
    "output" => "Output"
    _ => id
  }
}

///|
fn tab_content(id : String, theme : @base.Theme) -> @element.Element[Msg] {
  let text = match id {
    "readme" => "Drag a tab between groups or resize the split."
    "notes" => "Tab content is rebuilt from its stable ID on launch."
    "output" => "Saved layouts restore tab order, selection and split size."
    _ => "Tab unavailable"
  }
  @element.div()
  .padding(20.0)
  .child(@element.text(text, size_pt=14.0, color=theme.text_primary))
}

///|
const TOOLBAR_HEIGHT : Float = 44.0

///|
fn view(state : State) -> @element.Element[Msg] {
  let theme = @base.Theme::light()
  let width = Float::from_int(state.geometry.width_pt)
  let height = Float::from_int(state.geometry.height_pt)
  let toolbar : @element.Element[Msg] = @element.div()
    .row()
    .w(Pct(100.0))
    .h(Pt(TOOLBAR_HEIGHT))
    .padding_xy(12.0, 0.0)
    .gap(12.0)
    .align_items(Center)
    .bg(theme.bg_surface)
    .child(@base.button("Save workspace", Save, theme, 1UL, primary=true))
    .child(@element.text(state.status, size_pt=13.0, color=theme.text_muted))
  let root = @element.div().w(Pct(100.0)).h(Pct(100.0)).child(toolbar)
  if height <= TOOLBAR_HEIGHT {
    return root
  }
  root.child(
    @dock.dock_view(
      state.dock,
      event => Dock(event),
      @nb.Rect::new(0.0, TOOLBAR_HEIGHT, width, height - TOOLBAR_HEIGHT),
      theme,
      2UL,
      tab_label,
      id => tab_content(id, theme),
    ),
  )
}

///|
fn on_host(signal : @engine.HostSignal) -> Msg? {
  match signal {
    ViewportChanged(width, height, scale) if scale > 0.0 =>
      Some(
        Resize(
          (Float::from_int(width) / scale).round().to_int(),
          (Float::from_int(height) / scale).round().to_int(),
        ),
      )
    _ => None
  }
}

///|
fn smoke(
  store : @workspace_store.WorkspaceStore,
  defaults : @workspace.WorkspaceSnapshot,
) -> Unit raise {
  let layout = defaults
    .layout()
    .move_tab("notes", "tools", 1)
    .resize("main", 0.4)
  let geometry = @workspace.WindowGeometry::new(width_pt=760, height_pt=460)
  store.save(@workspace.WorkspaceSnapshot::new(layout, geometry))
  match store.restore(defaults) {
    Restored(snapshot) => {
      assert_eq(snapshot.layout().to_json(), layout.to_json())
      assert_eq(snapshot.geometry(), geometry)
    }
    Defaults(_, error) =>
      fail("workspace smoke could not reload: \{@debug.to_string(error)}")
  }
  println("NATIVEBIT_WORKSPACE_PASS")
}

///|
fn run(path : String, smoke_mode : Bool) -> Unit raise {
  let defaults = default_snapshot()
  let store = @workspace_store.WorkspaceStore::new(path)
  if smoke_mode {
    smoke(store, defaults)
    return
  }
  let (snapshot, status) = match store.restore(defaults) {
    Restored(snapshot) => (snapshot, "Workspace restored")
    Defaults(snapshot, None) => (snapshot, "")
    Defaults(snapshot, Some(err)) =>
      (snapshot, "Using default layout · \{@debug.to_string(err)}")
  }
  let geometry = snapshot.geometry()
  let app : @element.App[State, Msg] = { update, view, on_host, }
  @host.run(
    app,
    { dock: @dock.DockState::new(snapshot.layout()), geometry, store, status, },
    title="Workspace",
    width=geometry.width_pt,
    height=geometry.height_pt,
    nbax_v3=true,
  )
}

///|
fn main {
  let args = @env.args()
  guard args.search("--workspace") is Some(flag) &&
    args.get(flag + 1) is Some(path) else {
    println(
      "Usage: workspace_demo --workspace /absolute/app-owned/workspace.json [--smoke]",
    )
    @env.exit(2)
    return
  }
  run(path, args.contains("--smoke")) catch {
    err => {
      println(@debug.to_string(err))
      @env.exit(1)
    }
  }
}

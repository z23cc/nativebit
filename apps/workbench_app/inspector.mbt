///|
pub let inspector_contract_version : String = "workbench-inspector@1"

///|
pub let wb_inspector_panel_key : UInt64 = wb_key("wb-inspector-panel")

///|
priv struct PanelState {
  snapshot : @signal.Signal[@engine.InspectorSnapshot?]
  dark : @signal.Signal[Bool]
  selected : @signal.Signal[Int32]
  /// The window's size in points, adopted at each frame.
  vp : @signal.Signal[(Float, Float)]
}

///|
/// The read-only Inspector panel of the workbench's auxiliary window: the tree, box and perf
/// pages of the snapshot its host shows. The panel shapes and lays out in its own window, so
/// reading it never touches the inspected window.
pub struct InspectorPanel {
  priv host : @runtime_abi.RuntimeHost
  priv mut snapshot : @engine.InspectorSnapshot?
  priv mut dark : Bool
  priv mut state : PanelState?
}

///|
/// A panel ready for a `width` × `height` point window, showing `snapshot` once mounted.
pub fn InspectorPanel::load(
  platform~ : String,
  width~ : Float = 420.0,
  height~ : Float = 620.0,
  dark~ : Bool = true,
  snapshot~ : @engine.InspectorSnapshot? = None,
) -> InspectorPanel raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=width,
      viewport_h=height,
    ),
    @runtime_abi.HostConfig::new(
      contract_version=inspector_contract_version,
      platform~,
    ),
  )
  let panel : InspectorPanel = { host, snapshot, dark, state: None, }
  let rc = host.load_static(panel)
  guard rc == 0 else { fail("inspector panel: load failed with \{rc}") }
  panel
}

///|
pub fn InspectorPanel::host(self : InspectorPanel) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn InspectorPanel::driver(self : InspectorPanel) -> @signal.SceneDriver {
  self.host.driver()
}

///|
/// Shows `snapshot` from the next frame on. Runs as app code at a turn boundary.
pub fn InspectorPanel::show(
  self : InspectorPanel,
  snapshot : @engine.InspectorSnapshot?,
) -> Unit {
  self.snapshot = snapshot
  guard self.state is Some(s) else { return }
  self.driver().invoke_app(() => s.snapshot.set(snapshot))
}

///|
/// Follows the inspected window's theme.
pub fn InspectorPanel::set_dark(self : InspectorPanel, dark : Bool) -> Unit {
  self.dark = dark
  guard self.state is Some(s) else { return }
  self.driver().invoke_app(() => s.dark.set_if_changed(dark) |> ignore)
}

///|
pub fn InspectorPanel::shown(
  self : InspectorPanel,
) -> @engine.InspectorSnapshot? {
  self.snapshot
}

///|
impl @runtime_abi.BundlePort for InspectorPanel with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorPanel with fn mount(self, _, _) {
  let d = self.host.driver()
  guard d.root() is Some(root) else { return -1 }
  let owner = root.scope()
  let palette = (dark : Bool) => {
    if dark {
      @widgets.Palette::dark()
    } else {
      @widgets.Palette::light()
    }
  }
  let ui = @widgets.Ui::new(d, owner, palette=palette(self.dark))
  let s : PanelState = {
    snapshot: owner.signal(self.snapshot),
    dark: owner.signal(self.dark),
    selected: owner.signal(0),
    vp: owner.signal(d.viewport()),
  }
  self.state = Some(s)
  owner.effect(() => ui.set_palette(palette(s.dark.get())))
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    overflow: Clip,
  })
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_surface, })
  })
  ui.inspector_panel(
    owner,
    root,
    wb_inspector_panel_key,
    () => s.snapshot.get(),
    selected=s.selected,
    height=() => s.vp.get().1.to_double(),
    // The panel's window never becomes key: it answers the mouse only, as Elm's did.
    focusable=false,
  )
  |> ignore
  0
}

///|
impl @runtime_abi.BundlePort for InspectorPanel with fn dispatch(_, _, _, _) {
  0
}

///|
/// Each frame adopts the window size the driver will lay out against.
impl @runtime_abi.BundlePort for InspectorPanel with fn flush(self) {
  if self.state is Some(s) {
    s.vp.set_if_changed(self.host.driver().viewport()) |> ignore
  }
  0
}

///|
impl @runtime_abi.BundlePort for InspectorPanel with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorPanel with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for InspectorPanel with fn close(_) {
  0
}

///|
/// The Inspector widget's tab keys, in page order (`packages/nativebit/widgets/inspector_panel.mbt`).
let inspector_tab_keys : FixedArray[UInt64] = [
  0x494E535054524545UL, 0x494E535050524F50UL, 0x494E535050455246UL,
]

///|
/// The shown page: `0` the tree, `1` box and props, `2` perf and audit, `-1` before the mount.
pub fn InspectorPanel::active_tab(self : InspectorPanel) -> Int32 {
  let d = self.driver()
  let scene = d.scene()
  let pages = [0x54524545UL, 0x50524F50UL, 0x50455246UL]
  for i, salt in pages {
    let id = scene.find_unique_by_key(
      @widgets.part_key(wb_inspector_panel_key, salt),
    )
    if id.is_present() && !d.is_hidden(id) {
      return i
    }
  }
  -1
}

///|
/// The laid-out rectangle of the tab of page `index`.
pub fn InspectorPanel::tab_rect(
  self : InspectorPanel,
  index : Int32,
) -> @nb.Rect? {
  guard index >= 0 && index < inspector_tab_keys.length() else { return None }
  let scene = self.driver().scene()
  scene.abs_rect(scene.find_unique_by_key(inspector_tab_keys[index]))
}

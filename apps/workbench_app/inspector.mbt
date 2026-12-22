///|
pub let inspector_contract_version : String = "workbench-inspector@1"

///|
pub let wb_inspector_panel_key : UInt64 = wb_key("wb-inspector-panel")

///|
priv struct PanelState {
  snapshot : @signal.Signal[@engine.InspectorSnapshot?]
  trace : @signal.Signal[Array[@signal.TraceEvent]]
  frames : @signal.Signal[Array[UInt32]]
  pinned : @signal.Signal[Bool]
  issues : @signal.Signal[Array[@engine.AuditIssue]]
  dark : @signal.Signal[Bool]
  selected : @signal.Signal[Int32]
}

///|
/// The read-only Inspector panel of the workbench's auxiliary window: the tree, box and perf
/// pages of the snapshot its host shows. The panel shapes and lays out in its own window, so
/// reading it never touches the inspected window.
pub struct InspectorPanel {
  priv source : @signal_inspector.SignalInspector?
  priv host : @runtime_abi.RuntimeHost
  priv mut trace : Array[@signal.TraceEvent]
  priv mut snapshot : @engine.InspectorSnapshot?
  priv mut dark : Bool
  priv mut state : PanelState?
}

///|
/// A panel ready for a `width` × `height` point window, showing `snapshot` once mounted.
pub fn InspectorPanel::load(
  platform~ : String,
  source? : @signal_inspector.SignalInspector,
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
  let panel : InspectorPanel = {
    host,
    source,
    trace: [],
    snapshot,
    dark,
    state: None,
  }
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
  self
  .driver()
  .invoke_app(() => {
    if self.source is Some(src) {
      s.frames.set(src.frames())
    }
    if !s.pinned.peek() {
      self.display(s, snapshot, false)
    }
  })
}

///|
/// Input dispatch can happen without an accepted redraw.
pub fn InspectorPanel::show_trace(
  self : InspectorPanel,
  events : Array[@signal.TraceEvent],
) -> Unit {
  self.trace = events.copy()
  guard self.state is Some(s) else { return }
  self.driver().invoke_app(() => s.trace.set(self.trace))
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
  match self.state {
    Some(s) => s.snapshot.peek()
    None => self.snapshot
  }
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
    trace: owner.signal(self.trace),
    frames: owner.signal(self.source.map(src => src.frames()).unwrap_or([])),
    pinned: owner.signal(false),
    issues: owner.signal(self.findings(self.snapshot)),
    dark: owner.signal(self.dark),
    selected: owner.signal(0),
  }
  self.state = Some(s)
  owner.effect(() => ui.set_palette(palette(s.dark.get())))
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    overflow: Clip,
    direction: Column,
  })
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_surface, })
  })
  if self.source is Some(src) {
    self.mount_controls(ui, owner, root, s, src)
  }
  ui.inspector_panel(
    owner,
    root,
    wb_inspector_panel_key,
    () => s.snapshot.get(),
    selected=s.selected,
    issues=() => s.issues.get(),
    trace=() => s.trace.get(),
    on_trace=event => {
      guard self.source is Some(src) else {
        return s.snapshot
          .get()
          .map(f => f.accepted_frame_id == event.accepted_frame)
          .unwrap_or(false)
      }
      guard src.frame(event.accepted_frame) is Some(frame) else { return false }
      self.display(s, Some(frame), true)
      true
    },
    pinned=() => s.pinned.get(),
    height=() => {
      (d.watch_viewport().1.to_double() -
      (if self.source is Some(_) { 40.0 } else { 0.0 })).max(0.0)
    },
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
impl @runtime_abi.BundlePort for InspectorPanel with fn flush(_) {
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
  0x494E535054524545UL, 0x494E535050524F50UL, 0x494E535050455246UL, 0x494E535054524143UL,
]

///|
/// The shown page: `0` the tree, `1` box and props, `2` perf and audit, `3` input trace, `-1` before the mount.
pub fn InspectorPanel::active_tab(self : InspectorPanel) -> Int32 {
  let d = self.driver()
  let scene = d.scene()
  let pages = [0x54524545UL, 0x50524F50UL, 0x50455246UL, 0x54524143UL]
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

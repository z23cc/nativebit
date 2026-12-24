///|
priv struct App {
  host : @runtime_abi.RuntimeHost
  ext : @signal.WorkbenchExt
  views : @signal.HostViews
}

///|
let entry : @web_signal.SignalWebExtEntry[App] = {
  let e : @web_signal.SignalWebExtEntry[App] = @web_signal.SignalWebExtEntry::new(
    a => a.host,
    a => a.ext,
  )
  e.bind_host_views(a => a.views)
  e
}

///|
fn load_app() -> App raise {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    d,
    @runtime_abi.HostConfig::new(contract_version="views@1", platform="web"),
  )
  let ext = @signal.WorkbenchExt::new(d)
  let views = ext.install_host_views(session=1UL, window=1UL).unwrap()
  let app = { host, ext, views, }
  guard host.load_static(app) == 0 else { fail("mount failed") }
  app
}

///|
impl @runtime_abi.BundlePort for App with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  let sc = root.scope().child()
  self.views.host_view(
    sc,
    root,
    12UL,
    @web_signal.web_view_factory(sc, "fields"),
    label="Stations",
    layout=@engine.LayoutStyle::default().with_w(Pt(320)).with_h(Pt(100)),
  )
  |> ignore
  // The panel covers the lower right of the fields, but its native
  // child is beside them. The fields must not shield that child.
  let panel = @signal.NodeHandle::box(sc, self.host.driver().scene(), 13UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(240)).with_h(Pt(48)),
    pad_l: 120,
  })
  panel.bind_control_flags(() => @engine.ctrl_pointer_barrier)
  root.append(panel) |> ignore
  self.host
  .driver()
  .on_press_outside(panel, () => {
    outside.val += 1
    false
  })
  |> ignore
  self.ext.bind_zoom(panel, () => (1, 240, -48))
  self.views.host_view(
    sc,
    panel,
    14UL,
    @web_signal.web_view_factory(sc, "neighbor"),
    label="Neighbor",
    layout=@engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(48)),
  )
  |> ignore
  0
}

///|
impl @runtime_abi.BundlePort for App with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn close(_) {
  0
}

///|
#export_name("nb_wb_init")
pub fn nb_wb_init(
  w : Float,
  h : Float,
  scale : Float,
  mods : Int32,
  caps : Int32,
) -> Int32 {
  entry.init(w, h, scale, mods, caps, load_app)
}

///|
#export_name("focused")
pub fn focused() -> Int32 {
  let a = entry.entry().app().unwrap()
  (a.host.driver().scene().focused_id() ==
  a.views.accepted().unwrap().placements[0].id.node).to_int()
}

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  entry.entry().protocol_version(index)
}

///|
#export_name("nb_wb_input_settled")
pub fn nb_wb_input_settled() -> Int32 {
  entry.entry().input_settled()
}

///|
#export_name("nb_wb_sync_input")
pub fn nb_wb_sync_input(now_ms : Double) -> Int32 {
  entry.entry().sync_input(now_ms)
}

///|
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  entry.step(now_ms, vw, vh, dpr)
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  entry.needs_frame()
}

///|
#export_name("nb_wb_dispose")
pub fn nb_wb_dispose() -> Int32 {
  entry.dispose()
}

///|
#export_name("nb_wb_push_window_focus")
pub fn nb_wb_push_window_focus(focused : Int32) -> Unit {
  entry.entry().push_window_focus(focused != 0)
}

///|
let presses : Ref[Int32] = Ref(0)

///|
#export_name("downs")
pub fn downs() -> Int32 {
  presses.val
}

///|
#export_name("nb_wb_push_pointer")
pub fn nb_wb_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Unit {
  if phase == 0 {
    presses.val += 1
  }
  entry.entry().push_pointer(x, y, phase, button, mods, seq)
}

///|
#export_name("nb_wb_push_key")
pub fn nb_wb_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  entry
  .entry()
  .push_key(vk, mods, phase, composing, unmod_text, insert_text, id_lo, id_hi)
}

///|
#export_name("nb_wb_push_ax_action")
pub fn nb_wb_push_ax_action(
  action_kind : Int32,
  ax_rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  entry.entry().push_ax_action(action_kind, ax_rev, id_lo, id_hi, value)
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  entry.entry().font_ready()
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  entry.stat(kind)
}

///|
let outside : Ref[Int32] = Ref(0)

///|
#export_name("observed")
pub fn observed() -> Int32 {
  outside.val
}

///|
#export_name("nb_wb_view_input")
pub fn nb_wb_view_input(
  instance : UInt64,
  kind : Int32,
  x : Float,
  y : Float,
) -> Unit {
  if entry.entry().app() is Some(a) {
    a.views.native_input(instance, kind, x, y)
  }
}

///|
/// A bundle whose first frame needs the sidecar: a rounded clip around a wider child.
struct ClipCard {
  host : @runtime_abi.RuntimeHost
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn mount(self, _, _) {
  let d = self.host.driver()
  guard d.root() is Some(root) else { return -1 }
  let card = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    0xCA2DUL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(30.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 60, 90),
      radius: @nb.Corners::all(8.0),
    },
  )
  let inner = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    0xCA2EUL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(20.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(200, 0, 0), },
  )
  guard root.append(card) &&
    card.append(inner) &&
    d.scene().set_control_flags(card.id(), @engine.ctrl_clip_rounded) else {
    return -1
  }
  0
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ClipCard with fn close(_) {
  0
}

///|
fn clip_card() -> @runtime_abi.RuntimeHost raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
  )
  let ext = @signal.WorkbenchExt::new(
    host.driver(),
    host_caps=@engine.host_cap_all,
  )
  guard ext.install() else { fail("ext install failed") }
  guard host.load_static(ClipCard::{ host, }) == 0 else { fail("load failed") }
  host
}

///|
/// A headless window that takes extended packets and counts them.
struct ExtWindow {
  inner : @signal_desktop.HeadlessWindow
  mut ext_submits : Int32
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn submit(self, bytes) {
  @signal_host.SignalWindowPort::submit(self.inner, bytes)
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn supports_ext(_) {
  true
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn submit_ext(
  self,
  _,
  _,
  _,
  _,
) {
  self.ext_submits += 1
  Accepted
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn sync_ime_model(
  self,
  a,
  b,
  c,
  d,
  e,
  f,
  g,
  h,
) {
  @signal_host.SignalWindowPort::sync_ime_model(
    self.inner,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
  )
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn sync_ime_geometry(
  self,
  a,
  b,
  c,
) {
  @signal_host.SignalWindowPort::sync_ime_geometry(self.inner, a, b, c)
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn discard_ime(self, s) {
  @signal_host.SignalWindowPort::discard_ime(self.inner, s)
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn write_clipboard(
  self,
  t,
) {
  @signal_host.SignalWindowPort::write_clipboard(self.inner, t)
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn read_clipboard(self) {
  @signal_host.SignalWindowPort::read_clipboard(self.inner)
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn ax_active(_) {
  false
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn ax_expire(_, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn publish_ax(_, _, _) {
  true
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn window_id(self) {
  @signal_host.SignalWindowPort::window_id(self.inner)
}

///|
impl @signal_host.SignalWindowPort for ExtWindow with fn now_ns(self) {
  @signal_host.SignalWindowPort::now_ns(self.inner)
}

///|
test "extended_packets sends the first frame's sidecar; without it the frame narrows" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let windows : Array[ExtWindow] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      let ops = backend.create(req)
      // A window that lends its app no surfaces takes extended packets on request only.
      req.host.driver().set_surface_host(None)
      let win = ExtWindow::{
        inner: backend.window(ops.window_id).unwrap(),
        ext_submits: 0,
      }
      windows.push(win)
      { ..ops, port: win, }
    },
    cancel_quit=_ => (),
  )
  group.turn(m => {
    m.open(clip_card, extended_packets=true) |> ignore
    m.open(clip_card) |> ignore
  })
  assert_eq(group.ids(), [1U, 2U])
  assert_eq(windows[0].ext_submits, 1)
  assert_eq(windows[0].inner.submits(), 0)
  // Without extended packets the first frame is refused before it reaches the window; a later
  // frame drops the rounded clip and goes out as a base packet.
  assert_eq(windows[1].ext_submits, 0)
  assert_eq(windows[1].inner.submits(), 0)
  group.step_all()
  assert_eq(windows[1].ext_submits, 0)
  assert_eq(windows[1].inner.submits(), 1)
}

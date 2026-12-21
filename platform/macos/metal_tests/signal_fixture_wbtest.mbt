///|
/// These tests mount Signal nodes directly under the runtime root.
priv struct MetalBundle {}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn mount(_, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for MetalBundle with fn close(_) {
  0
}

///|
priv struct MetalWindow {
  target : @macos_host.OffscreenTarget?
  outbound : &@host.HostOutboundPort
  clipboard : &@host.ClipboardPort
  mut now : UInt64
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn submit(self, bytes) {
  match self.target {
    Some(target) => target.submit_packet(bytes)
    None => Accepted
  }
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn supports_ext(self) {
  self.target is Some(_)
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn submit_ext(
  self,
  bytes,
  sidecar,
  _,
  _,
) {
  self.target.unwrap().submit_packet_ext(bytes, sidecar)
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  start,
  len,
  marked,
  marked_len,
) {
  self.outbound.sync_ime_model(
    active, session, seq, text, start, len, marked, marked_len,
  )
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  self.outbound.sync_ime_geometry(session, caret, rect, true)
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn discard_ime(
  self,
  session,
) {
  self.outbound.discard_ime(session)
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn read_clipboard(self) {
  self.clipboard.get_text()
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn write_clipboard(
  self,
  text,
) {
  ignore(self.clipboard.set_text(text))
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn ax_active(_) {
  false
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn ax_expire(_, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn publish_ax(_, _, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for MetalWindow with fn now_ns(self) {
  self.now
}

///|
priv struct MetalFixture {
  driver : @signal.SceneDriver
  root : @signal.NodeHandle
  host : @signal_host.SignalHost
  window : MetalWindow
}

///|
fn MetalFixture::new(
  width_pt : Float,
  height_pt : Float,
  scale : Float,
  target? : @macos_host.OffscreenTarget,
  outbound~ : &@host.HostOutboundPort = @host.NoopHostOutbound::new(),
  clipboard~ : &@host.ClipboardPort = @host.NoopClipboard::new(),
) -> MetalFixture raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=width_pt,
    viewport_h=height_pt,
  )
  driver.set_primary_mod(@engine.mod_meta)
  let runtime = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="metal@1", platform="macos"),
  )
  assert_eq(runtime.load_static(MetalBundle::{ }), 0)
  assert_eq(runtime.mount(), 0)
  let window : MetalWindow = { target, outbound, clipboard, now: 0UL, }
  let host = @signal_host.SignalHost::new(
    runtime,
    window,
    width_pt~,
    height_pt~,
    scale~,
  )
  { driver, root: driver.root().unwrap(), window, host, }
}

///|
fn[T : @engine.TextLayoutPort] MetalFixture::frame(
  self : MetalFixture,
  events : Array[@engine.HostEvent],
  now : UInt64,
  shaper : T,
) -> Unit raise {
  self.window.now = now
  self.host.handle_events(events)
  let report = self.host.step_report(shaper)
  assert_eq(report.error, 0)
  assert_eq(report.submitted, Some(Accepted))
}

///|
fn[T : @engine.TextLayoutPort] MetalFixture::close(
  self : MetalFixture,
  shaper : T,
) -> Unit raise {
  self.driver.scene().release_all_shapes(shaper)
  assert_eq(self.host.shutdown(), 0)
}

///|
fn padded(layout : @engine.LayoutStyle, pad : Float) -> @engine.LayoutStyle {
  { ..layout, pad_l: pad, pad_r: pad, pad_t: pad, pad_b: pad, }
}

///|
fn solid(bg : @nb.Color) -> @engine.PaintStyle {
  { ..@engine.PaintStyle::default(), bg, }
}

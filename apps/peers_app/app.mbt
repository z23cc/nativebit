///|
pub let contract_version : String = "peers@1"

///|
let style_page : Int32 = 1

///|
let style_caption : Int32 = 2

///|
let style_count : Int32 = 3

///|
let style_button : Int32 = 4

///|
let style_button_label : Int32 = 5

///|
pub let key_count : UInt64 = 0x71_0002UL

///|
pub let key_button : UInt64 = 0x71_0004UL

///|
/// One counter window: a script-free bundle that drives the `RuntimeHost` handle API the way a
/// bundle does. The left counter is light, the right one dark; its button sends what it counted
/// to the other window.
pub struct PeerApp {
  priv host : @runtime_abi.RuntimeHost
  left : Bool
  priv mut received : Int32
  priv mut pending : Int32
  /// The handle of the received count's text, `0` before the mount.
  priv mut count : Int32
}

///|
fn page_styles(left : Bool) -> Array[(Int32, @runtime_abi.StyleSpec)] {
  let (bg, primary, muted) = if left {
    (
      @nb.Color::rgb(0xF7, 0xF7, 0xF8),
      @nb.Color::rgb(0x1A, 0x1A, 0x1A),
      @nb.Color::rgb(0x6B, 0x6B, 0x70),
    )
  } else {
    (
      @nb.Color::rgb(0x1C, 0x1C, 0x1E),
      @nb.Color::rgb(0xF2, 0xF2, 0xF7),
      @nb.Color::rgb(0x98, 0x98, 0x9F),
    )
  }
  let text = @engine.TextStyle::default()
  [
    (
      style_page,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
          direction: Column,
          align_items: Center,
          justify_content: Center,
          gap: 12.0,
        },
        paint: Some({ ..@engine.PaintStyle::default(), bg, }),
        text,
      },
    ),
    (
      style_caption,
      {
        layout: @engine.LayoutStyle::default(),
        paint: None,
        text: { ..text, font_size_pt: 12.0, color: muted, wrap: false, },
      },
    ),
    (
      style_count,
      {
        layout: @engine.LayoutStyle::default(),
        paint: None,
        text: { ..text, font_size_pt: 52.0, color: primary, wrap: false, },
      },
    ),
    (
      style_button,
      {
        layout: {
          ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(32.0)),
          align_items: Center,
          justify_content: Center,
        },
        paint: Some({
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(0x2F, 0x6F, 0xEB),
          radius: @nb.Corners::all(6.0),
        }),
        text,
      },
    ),
    (
      style_button_label,
      {
        layout: @engine.LayoutStyle::default(),
        paint: None,
        text: { ..text, color: @nb.Color::rgb(0xFF, 0xFF, 0xFF), wrap: false, },
      },
    ),
  ]
}

///|
/// A loaded counter, ready for a window: the first step mounts it. `platform` only labels the
/// host config.
pub fn PeerApp::new(left~ : Bool, platform~ : String) -> PeerApp raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version~, platform~),
  )
  guard host.register_styles(page_styles(left)) else {
    fail("peers: styles refused")
  }
  let app : PeerApp = { host, left, received: 0, pending: 0, count: 0, }
  let rc = host.load_static(app)
  guard rc == 0 else { fail("peers: load failed with \{rc}") }
  app
}

///|
pub fn PeerApp::host(self : PeerApp) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn PeerApp::received(self : PeerApp) -> Int32 {
  self.received
}

///|
/// Sends not yet delivered to the other window.
pub fn PeerApp::pending(self : PeerApp) -> Int32 {
  self.pending
}

///|
/// What the window shows as its received count, `None` before the mount.
pub fn PeerApp::shown_count(self : PeerApp) -> String? {
  let scene = self.host.driver().scene()
  let id = scene.find_by_key(key_count)
  guard id.is_present() else { return None }
  scene.text_of(id).map(t => t.0)
}

///|
/// Presses the send button, as a click does.
pub fn PeerApp::send(self : PeerApp) -> Unit {
  self.host.driver().invoke_app(() => self.pending = self.pending + 1)
}

///|
/// Adds `n` to the received count. Runs as app code of this window, at a turn boundary.
fn PeerApp::receive(self : PeerApp, n : Int32) -> Unit {
  self.host
  .driver()
  .invoke_app(() => {
    self.received = self.received + n
    if self.count > 0 {
      self.host.nb_rt_set_text(self.count, self.received.to_string()) |> ignore
    }
  })
}

///|
fn PeerApp::sent(self : PeerApp) -> Unit {
  self.host.driver().invoke_app(() => self.pending = 0)
}

///|
fn key_lo(key : UInt64) -> Int32 {
  (key & 0xFFFF_FFFFUL).to_int()
}

///|
fn key_hi(key : UInt64) -> Int32 {
  (key >> 32).to_int()
}

///|
/// Stops at the first handle call that fails and returns its code.
fn PeerApp::build(self : PeerApp, scope : Int32, root : Int32) -> Int32 {
  let h = self.host
  let page = h.nb_rt_create_box(scope, root, 0x71_0001, 0, style_page)
  guard page > 0 else { return page }
  let caption = h.nb_rt_create_text(
    scope, page, 0x71_0011, 0, "RECEIVED", style_caption,
  )
  guard caption > 0 else { return caption }
  let count = h.nb_rt_create_text(
    scope,
    page,
    key_lo(key_count),
    key_hi(key_count),
    self.received.to_string(),
    style_count,
  )
  guard count > 0 else { return count }
  self.count = count
  let button = h.nb_rt_create_box(
    scope,
    page,
    key_lo(key_button),
    key_hi(key_button),
    style_button,
  )
  guard button > 0 else { return button }
  let label = if self.left { "Send +1 to B" } else { "Send +1 to A" }
  let text = h.nb_rt_create_text(
    scope, button, 0x71_0014, 0, label, style_button_label,
  )
  guard text > 0 else { return text }
  h.nb_rt_register_action(scope, button, "send")
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn mount(self, scope, root) {
  let rc = self.build(scope, root)
  if rc < 0 {
    rc
  } else {
    0
  }
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn dispatch(self, action, _, _) {
  if action == "send" {
    self.pending = self.pending + 1
  }
  0
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PeerApp with fn close(_) {
  0
}

///|
/// Counter windows that send to each other. Each window keeps its own graph; a send crosses to
/// the other window only in `route`, at a turn boundary.
struct Peers {
  apps : Map[UInt32, PeerApp]
  platform : String
}

///|
pub fn Peers::new(platform~ : String = "desktop") -> Peers {
  { apps: {}, platform, }
}

///|
/// The counter in an open window.
pub fn Peers::app(self : Peers, id : UInt32) -> PeerApp? {
  self.apps.get(id)
}

///|
/// Opens a counter window; it forgets the counter once the window is gone, then calls
/// `on_close_done`.
pub fn Peers::open(
  self : Peers,
  manager : @signal_desktop.SignalWindowManager,
  left : Bool,
  on_close_done? : () -> Unit,
) -> UInt32 raise {
  let app = PeerApp::new(left~, platform=self.platform)
  let opened = Ref(0U)
  let id = manager.open(
    () => app.host(),
    title=if left { "Counter A" } else { "Counter B" },
    width=if left { 500 } else { 320 },
    height=if left { 320 } else { 240 },
    on_close_done=() => {
      self.apps.remove(opened.val)
      if on_close_done is Some(f) {
        f()
      }
    },
  )
  opened.val = id
  self.apps[id] = app
  id
}

///|
/// Presses the send button of an open window; `false` when it is not open.
pub fn Peers::send(
  self : Peers,
  manager : @signal_desktop.SignalWindowManager,
  id : UInt32,
) -> Bool {
  guard manager.ids().contains(id) && self.apps.get(id) is Some(app) else {
    return false
  }
  app.send()
  true
}

///|
/// Delivers each window's sends to the newest other window, opening one when it is alone.
pub fn Peers::route(
  self : Peers,
  manager : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  for id in manager.ids() {
    guard self.apps.get(id) is Some(app) && app.pending > 0 else { continue }
    let other = match manager.ids().filter(other => other != id).last() {
      Some(peer) => peer
      None => self.open(manager, !app.left)
    }
    if self.apps.get(other) is Some(peer) {
      peer.receive(app.pending)
      app.sent()
    }
  }
}

///|
/// Opens counters A and B. With `smoke` it also sends across, closes A, sends from B alone so
/// a counter C opens, then closes every window, which ends the run.
pub fn Peers::start(
  self : Peers,
  manager : @signal_desktop.SignalWindowManager,
  smoke~ : Bool,
) -> Unit raise {
  let a = self.open(manager, true)
  let b = self.open(manager, false)
  guard smoke else { return }
  assert_true(self.send(manager, a))
  self.route(manager)
  assert_eq(self.apps.get(b).map(p => p.received), Some(1))
  assert_true(manager.close(a))
  assert_true(self.send(manager, b))
  self.route(manager)
  let c = manager.ids().last().unwrap()
  assert_true(c != a && c != b)
  assert_eq(self.apps.get(c).map(p => p.received), Some(1))
  assert_false(self.send(manager, a))
  assert_true(manager.close(b))
  assert_true(manager.close(c))
}

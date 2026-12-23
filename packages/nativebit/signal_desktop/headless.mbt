///|
/// A window with no screen, for headless runs of a group: it answers submits with `answer`
/// and records what the group asked of it.
pub struct HeadlessWindow {
  id : UInt32
  title : String
  role : WindowRole
  domain : WindowDomain
  priv log : Array[String]
  priv mut answer : @engine.SubmitResult
  priv mut submits : Int32
  priv mut ext_submits : Int32
  priv mut demand : Bool
  priv mut shown : Bool
  priv mut destroyed : Bool
  priv mut clipboard : String
  priv mut now : UInt64
}

///|
/// How the window answers the next submits.
pub fn HeadlessWindow::set_answer(
  self : HeadlessWindow,
  answer : @engine.SubmitResult,
) -> Unit {
  self.answer = answer
}

///|
/// Every packet the window was handed, extended ones included.
pub fn HeadlessWindow::submits(self : HeadlessWindow) -> Int32 {
  self.submits
}

///|
/// Packets that came with a sidecar: surfaces, icons, rounded clips.
pub fn HeadlessWindow::ext_submits(self : HeadlessWindow) -> Int32 {
  self.ext_submits
}

///|
pub fn HeadlessWindow::frame_demand(self : HeadlessWindow) -> Bool {
  self.demand
}

///|
pub fn HeadlessWindow::shown(self : HeadlessWindow) -> Bool {
  self.shown
}

///|
pub fn HeadlessWindow::destroyed(self : HeadlessWindow) -> Bool {
  self.destroyed
}

///|
fn HeadlessWindow::note(self : HeadlessWindow, what : String) -> Unit {
  self.log.push("\{self.id}:\{what}")
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn submit(
  self,
  _,
) {
  self.submits = self.submits + 1
  self.answer
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn supports_ext(
  _,
) {
  true
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn submit_ext(
  self,
  _,
  _,
  _,
  _,
) {
  self.submits = self.submits + 1
  self.ext_submits = self.ext_submits + 1
  self.answer
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn sync_ime_model(
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  ()
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn sync_ime_geometry(
  _,
  _,
  _,
  _,
) {
  ()
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn discard_ime(
  _,
  _,
) {
  ()
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn write_clipboard(
  self,
  text,
) {
  self.clipboard = text
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn read_clipboard(
  self,
) {
  self.clipboard
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn ax_active(_) {
  false
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn ax_expire(
  _,
  _,
) {
  false
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn publish_ax(
  _,
  _,
  _,
) {
  true
}

///|
/// A clock that moves 1 ms on every read.
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn now_ns(self) {
  self.now = self.now + 1_000_000UL
  self.now
}

///|
pub impl @signal_host.SignalWindowPort for HeadlessWindow with fn window_id(
  self,
) {
  self.id
}

///|
/// Headless native windows for a group, with one dialog port and one set of picture ports shared
/// like a native context's: request ids and surfaces are unique across windows. Window ids count
/// up from `1`.
struct HeadlessWindows {
  windows : Array[HeadlessWindow]
  log : Array[String]
  shaper : @engine.DeterministicMetricsShaper
  dialogs : @host.DeterministicDialogPort
  pixels : @engine.MockPixelPort
  images : @engine.MockImagePort
  icons : @engine.DeterministicIconPort
  mut next_id : UInt32
  mut fail_next : Bool
}

///|
pub fn HeadlessWindows::new() -> HeadlessWindows {
  {
    windows: [],
    log: [],
    shaper: @engine.DeterministicMetricsShaper::new(),
    dialogs: @host.DeterministicDialogPort::new(),
    pixels: @engine.MockPixelPort::new(),
    images: @engine.MockImagePort::new(),
    icons: @engine.DeterministicIconPort::new(),
    next_id: 0U,
    fail_next: false,
  }
}

///|
/// Why a headless window was not created.
pub(all) suberror HeadlessCreateError {
  CreateRefused
}

///|
/// The next `create` raises `CreateRefused`.
pub fn HeadlessWindows::fail_next_create(self : HeadlessWindows) -> Unit {
  self.fail_next = true
}

///|
/// Native calls in order, as `"<id>:<call>"`: `open`, `show`, `step`, `demand:<bool>`,
/// `release`, `destroy`.
pub fn HeadlessWindows::log(self : HeadlessWindows) -> Array[String] {
  self.log
}

///|
pub fn HeadlessWindows::dialogs(
  self : HeadlessWindows,
) -> @host.DeterministicDialogPort {
  self.dialogs
}

///|
/// The surfaces every window draws from.
pub fn HeadlessWindows::pixels(self : HeadlessWindows) -> @engine.MockPixelPort {
  self.pixels
}

///|
pub fn HeadlessWindows::images(self : HeadlessWindows) -> @engine.MockImagePort {
  self.images
}

///|
pub fn HeadlessWindows::icons(
  self : HeadlessWindows,
) -> @engine.DeterministicIconPort {
  self.icons
}

///|
pub fn HeadlessWindows::window(
  self : HeadlessWindows,
  id : UInt32,
) -> HeadlessWindow? {
  for w in self.windows {
    if w.id == id {
      return Some(w)
    }
  }
  None
}

///|
/// The factory a group takes (`SignalWindowGroup::new`). Steps are unpaced: every step after a
/// refused submit tries again.
pub fn HeadlessWindows::create(
  self : HeadlessWindows,
  req : WindowRequest,
) -> NativeWindowOps raise HeadlessCreateError {
  if self.fail_next {
    self.fail_next = false
    raise CreateRefused
  }
  self.next_id = self.next_id + 1U
  let win : HeadlessWindow = {
    id: self.next_id,
    title: req.title,
    role: req.role,
    domain: req.domain,
    log: self.log,
    answer: Accepted,
    submits: 0,
    ext_submits: 0,
    demand: false,
    shown: false,
    destroyed: false,
    clipboard: "",
    now: 0UL,
  }
  self.windows.push(win)
  win.note("open")
  req.host
  .driver()
  .set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        self.pixels,
        icons=self.icons,
        images=self.images,
      ),
    ),
  )
  let shaper = self.shaper
  let width = Float::from_int(req.width)
  let height = Float::from_int(req.height)
  {
    window_id: win.id,
    port: win,
    dialogs: self.dialogs,
    show: () => {
      win.shown = true
      win.note("show")
    },
    metrics: () => (width, height, 1.0),
    step: sig => {
      win.note("step")
      sig.step_paced(shaper, generation=0U, frame_ns=0UL)
    },
    set_frame_demand: demand => {
      win.demand = demand
      win.note("demand:\{demand}")
    },
    release_shapes: scene => {
      scene.release_all_shapes(shaper)
      win.note("release")
    },
    destroy: () => {
      win.destroyed = true
      win.note("destroy")
    },
    toolbar_action: None,
    sync_chrome: () => (),
  }
}

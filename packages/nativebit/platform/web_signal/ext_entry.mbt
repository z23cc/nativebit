///|
/// A `SignalWebEntry` whose app draws through a `@signal.WorkbenchExt`: frames
/// go to the page with their sidecar, shown surfaces are polled before each
/// step, icons resolve through the page's atlas, and the debug counters the
/// Elm `WebDriver` reported for extended frames are kept. Everything here is
/// reached only from this type, so entries without an extension link none of it.
struct SignalWebExtEntry[A] {
  entry : SignalWebEntry[A]
  ext_of : (A) -> @signal.WorkbenchExt
  icons : @web.WebIconPort
  surfaces : @web.WebSurfacePort
  mut stage_views : ((A) -> Unit)?
  mut base_bytes : Int32
  mut ext_bytes : Int32
  mut shell_caps : Int32
  mut primary_mod : Int32
}

///|
/// `host` names the app's `RuntimeHost` and `ext` its installed extension.
pub fn[A] SignalWebExtEntry::new(
  host : (A) -> @runtime_abi.RuntimeHost,
  ext : (A) -> @signal.WorkbenchExt,
) -> SignalWebExtEntry[A] {
  let self : SignalWebExtEntry[A] = {
    entry: SignalWebEntry::new(host),
    ext_of: ext,
    icons: @web.WebIconPort::new(),
    surfaces: @web.WebSurfacePort::new(),
    stage_views: None,
    base_bytes: 0,
    ext_bytes: 0,
    shell_caps: 0,
    primary_mod: 0,
  }
  self.entry.on_session = web => {
    web.flush = Some((web, vw, vh, scale) => {
      web.host.flush_ext(
        web.shaper,
        submit=bytes => self.submit(web, bytes),
        viewport_w=vw,
        viewport_h=vh,
        scale~,
        clear_color=web.clear_color,
      )
    })
  }
  self
}

///|
/// The plain entry, for the calls this type does not change.
pub fn[A] SignalWebExtEntry::entry(
  self : SignalWebExtEntry[A],
) -> SignalWebEntry[A] {
  self.entry
}

///|
/// Sends the staged extended packet when the frame has a sidecar, the base
/// packet otherwise. A `NeedIconRefresh` re-reads the page's atlas before the
/// extension resolves its icons again in the same frame.
fn[A] SignalWebExtEntry::submit(
  self : SignalWebExtEntry[A],
  web : SignalWebDriver,
  bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  let (base, sidecar) = match web.driver().staged_ext_packet() {
    Some({ sidecar: Some(sidecar), base, .. }) => (base, sidecar)
    _ => (bytes, [])
  }
  if self.stage_views is Some(stage) && self.entry.app() is Some(app) {
    stage(app)
  }
  let res = @web.submit_frame(base, sidecar)
  match res {
    Accepted => {
      self.base_bytes = base.length()
      self.ext_bytes = sidecar.length()
    }
    NeedIconRefresh => self.icons.refresh()
    _ => ()
  }
  res
}

///|
/// `SignalWebEntry::init`, with the app's extension taking the page's
/// capabilities and icon atlas before its first frame.
pub fn[A] SignalWebExtEntry::init(
  self : SignalWebExtEntry[A],
  vw : Float,
  vh : Float,
  dpr : Float,
  primary_mod : Int32,
  shell_caps : Int32,
  load : () -> A raise,
) -> Int32 {
  self.entry.init(vw, vh, dpr, primary_mod, shell_caps, () => {
    let app = load()
    // From here the replacement goes ahead: a refused, re-entered or failed
    // `init` returned before, with the current session and its counters intact.
    self.base_bytes = 0
    self.ext_bytes = 0
    self.shell_caps = shell_caps
    self.primary_mod = primary_mod
    // The session this one replaces gives its icons back first.
    if self.entry.app() is Some(old) {
      (self.ext_of)(old).release_icons()
    }
    let ext = (self.ext_of)(app)
    ext.set_host_caps(@web.web_host_caps)
    ext.set_icon_port(Some(self.icons))
    app
  })
}

///|
/// The page changed a surface: a shown one is repainted on the next step.
pub fn[A] SignalWebExtEntry::surface_dirty(self : SignalWebExtEntry[A]) -> Unit {
  self.poll_surfaces()
}

///|
fn[A] SignalWebExtEntry::poll_surfaces(self : SignalWebExtEntry[A]) -> Unit {
  if self.entry.app() is Some(app) {
    (self.ext_of)(app).poll_surfaces(self.surfaces) |> ignore
  }
}

///|
/// The step code of a session whose window refused a packet it cannot be made
/// to take (`WorkbenchExt::render_aborted`): the page disposes the session and
/// reports it, as for any negative Signal step code.
pub const EXT_STEP_RENDER_ABORTED : Int32 = -7

///|
/// `SignalWebEntry::step` between two surface polls: before it, and again once
/// a frame that was in flight settled, since a poll skips the revisions that
/// move while one is (`WorkbenchExt::poll_surfaces`). Answers
/// `EXT_STEP_RENDER_ABORTED` once rendering aborted, `-1` when re-entered.
pub fn[A] SignalWebExtEntry::step(
  self : SignalWebExtEntry[A],
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  guard !self.entry.busy() else { return -1 }
  guard self.entry.web is Some(web) && self.entry.app() is Some(app) else {
    return self.entry.step(now_ms, vw, vh, dpr)
  }
  let ext = (self.ext_of)(app)
  let d = web.driver()
  ext.poll_surfaces(self.surfaces) |> ignore
  let was_in_flight = d.phase() is InFlight
  let rc = self.entry.step(now_ms, vw, vh, dpr)
  let repoll = was_in_flight && ext_settled_poll(ext, d, self.surfaces)
  ext_step_code(rc, ext, d, repoll)
}

///|
/// Polls `port` for a driver whose in-flight frame just settled; `true` when a
/// shown surface moved, which owes the page another step.
fn[S : @engine.SurfacePort] ext_settled_poll(
  ext : @signal.WorkbenchExt,
  driver : @signal.SceneDriver,
  port : S,
) -> Bool {
  !(driver.phase() is InFlight) && ext.poll_surfaces(port)
}

///|
/// The code an extended step answers for the plain step's `rc`: its error,
/// `EXT_STEP_RENDER_ABORTED` once the window aborted rendering, `1` while the
/// extension owes frames or a settled poll found a moved surface.
fn ext_step_code(
  rc : Int32,
  ext : @signal.WorkbenchExt,
  driver : @signal.SceneDriver,
  repoll : Bool,
) -> Int32 {
  guard rc >= 0 else { return rc }
  if ext.render_aborted() {
    EXT_STEP_RENDER_ABORTED
  } else if rc == 0 && (repoll || driver.ext_needs_frame()) {
    1
  } else {
    rc
  }
}

///|
/// Whether the extension still owes frames (springs, transforms, surfaces).
fn[A] SignalWebExtEntry::ext_needs_frame(self : SignalWebExtEntry[A]) -> Bool {
  self.entry.web is Some(web) && web.driver().ext_needs_frame()
}

///|
/// `SignalWebEntry::needs_frame` plus the frames the extension owes.
pub fn[A] SignalWebExtEntry::needs_frame(self : SignalWebExtEntry[A]) -> Int32 {
  (self.entry.needs_frame() == 1 || self.ext_needs_frame()).to_int()
}

///|
/// `SignalWebEntry::stat` plus the Elm entry's `4` AX nodes, `9`/`10` base
/// and sidecar bytes of the last accepted frame, `13` shell caps and `14`
/// primary modifier.
pub fn[A] SignalWebExtEntry::stat(
  self : SignalWebExtEntry[A],
  kind : Int32,
) -> Int32 {
  guard self.entry.web is Some(web) else { return 0 }
  match kind {
    4 =>
      match web.driver().encode_ax_packet_v7(self.entry.ax_rev) {
        Some(p) if p.length() >= @host.nbax_header_bytes =>
          p[16].to_int() |
          (p[17].to_int() << 8) |
          (p[18].to_int() << 16) |
          (p[19].to_int() << 24)
        _ => 0
      }
    9 => self.base_bytes
    10 => self.ext_bytes
    13 => self.shell_caps
    14 => self.primary_mod
    _ => self.entry.stat(kind)
  }
}

///|
/// Tears the extension down with the session (its icons, surfaces and frozen
/// packets) before the plain entry closes it. `-1` from inside a step.
pub fn[A] SignalWebExtEntry::dispose(self : SignalWebExtEntry[A]) -> Int32 {
  guard !self.entry.busy() else { return -1 }
  if self.entry.web is Some(web) {
    ext_session_teardown(web.driver())
  }
  self.entry.dispose()
}

///|
/// Ends a dying session's extension: its held input is dropped, a frame in
/// flight is retired without replaying input, and the emptied slot runs the
/// extension's `teardown`, so nothing of the session runs or submits again.
fn ext_session_teardown(driver : @signal.SceneDriver) -> Unit {
  driver.discard_pending_input() |> ignore
  driver.retire_in_flight(replay_input=false) |> ignore
  driver.set_frame_ext(None) |> ignore
}

///|
/// The text of the session's last clipboard write.
pub fn[A] SignalWebExtEntry::last_clipboard(
  self : SignalWebExtEntry[A],
) -> String {
  match self.entry.web {
    Some(web) => web.last_clipboard
    None => ""
  }
}

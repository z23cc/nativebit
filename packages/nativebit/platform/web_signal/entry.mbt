///|
fn host_monotonic_ms() -> Double = "host" "monotonic_ms"

///|
/// A Signal app behind the `nb_wb_*` entry ABI in `platform/web/WEB_ABI.md` §3.
/// The host requires `nb_wb_input_settled` and NBAX v7. Each accepted frame
/// publishes its accessibility tree.
struct SignalWebEntry[A] {
  host_of : (A) -> @runtime_abi.RuntimeHost
  mut app : A?
  mut web : SignalWebDriver?
  mut in_init : Bool
  mut ax_rev : UInt32
  mut ax_bytes : Int32
  /// The scale the in-flight or last staged frame draws at, so a size or
  /// DPR change a `Retry` resend could not take is owed one more step.
  mut staged_scale : Float
  /// Runs on each new session's driver before its first frame (`ext_entry.mbt`).
  mut on_session : (SignalWebDriver) -> Unit
}

///|
/// `host` names the `RuntimeHost` of an app `init` loads.
pub fn[A] SignalWebEntry::new(
  host : (A) -> @runtime_abi.RuntimeHost,
) -> SignalWebEntry[A] {
  {
    host_of: host,
    app: None,
    web: None,
    in_init: false,
    ax_rev: 0U,
    ax_bytes: 0,
    staged_scale: 0.0,
    on_session: _ => (),
  }
}

///|
/// The app of the current session, `None` before `init` and after `dispose`.
pub fn[A] SignalWebEntry::app(self : SignalWebEntry[A]) -> A? {
  self.app
}

///|
fn[A] SignalWebEntry::busy(self : SignalWebEntry[A]) -> Bool {
  self.in_init || (self.web is Some(web) && web.in_step)
}

///|
/// NBAX (index 4) uses v6. All other protocols use v1.
pub fn[A] SignalWebEntry::protocol_version(
  self : SignalWebEntry[A],
  index : Int32,
) -> Int32 {
  ignore(self)
  if index == 4 {
    @host.nbax_version_v7.to_int()
  } else {
    @web.protocol_version(index)
  }
}

///|
/// Loads a fresh app, mounts it and submits its first frame, replacing any
/// previous session. Returns the first frame's submit code (`0` Accepted),
/// `4` without touching the current session when `shell_caps` lack the NBAX
/// v2–v6 chain, `-1` when re-entered, `-5` when `load` raises and the mount's
/// error code when the bundle does not mount. A refused or failed `load`
/// leaves the current session in place; a successful replacement first
/// publishes an inactive IME model, so the page drops the old session and
/// any composition it still holds before the new field can be named.
pub fn[A] SignalWebEntry::init(
  self : SignalWebEntry[A],
  vw : Float,
  vh : Float,
  dpr : Float,
  primary_mod : Int32,
  shell_caps : Int32,
  load : () -> A raise,
) -> Int32 {
  let refused = self.check_init(shell_caps)
  guard refused == 0 else { return refused }
  self.in_init = true
  let app = load() catch {
    _ => {
      self.in_init = false
      return -5
    }
  }
  self.release()
  let web = SignalWebDriver::new((self.host_of)(app), ax_encoder=d => {
    self.encode_ax(d)
  })
  web.set_primary_mod(primary_mod.reinterpret_as_uint())
  // An app's copy commands write through the page's `command_copy`.
  web.enable_command_clipboard()
  web.clock = Some(host_monotonic_ms)
  (self.on_session)(web)
  let host = web.host()
  if host.state() is Loaded {
    let rc = host.mount()
    if rc != 0 {
      host.close() |> ignore
      self.in_init = false
      return rc
    }
  }
  self.app = Some(app)
  self.web = Some(web)
  self.staged_scale = @web.dpr_or_one(dpr)
  self.in_init = false
  web.invalidate_ime()
  let rc = web.step(vw, vh, dpr)
  if rc < 0 {
    rc
  } else {
    web.last_submit
  }
}

///|
/// What `init` answers before it touches the session: `0` to go on, `-1`
/// when re-entered, `4` when `shell_caps` lack the NBAX v2–v6 chain.
fn[A] SignalWebEntry::check_init(
  self : SignalWebEntry[A],
  shell_caps : Int32,
) -> Int32 {
  guard !self.busy() else { return -1 }
  @host.check_nbax_v7(shell_caps.reinterpret_as_uint()) catch {
    _ => return 4
  }
  0
}

///|
fn[A] SignalWebEntry::encode_ax(
  self : SignalWebEntry[A],
  driver : @signal.SceneDriver,
) -> @host.AxEncodedPacket? {
  guard driver.encode_ax_publish_packet_v7(self.ax_rev + 1U) is Some(packet) else {
    return None
  }
  // The page takes every packet it is handed: its ids are the ones an AX
  // request may name from now on.
  driver.ax_published()
  self.ax_rev = packet.rev
  self.ax_bytes = packet.bytes.length()
  Some(packet)
}

///|
fn[A] SignalWebEntry::release(self : SignalWebEntry[A]) -> Unit {
  // Detach before destroying: a push re-entered from the dying session's
  // teardown must find no session to land on.
  let web = self.web
  self.web = None
  self.app = None
  self.ax_rev = 0U
  self.ax_bytes = 0
  self.staged_scale = 0.0
  if web is Some(web) {
    web.dispose() |> ignore
  }
}

///|
pub fn[A] SignalWebEntry::sync_input(
  self : SignalWebEntry[A],
  now_ms : Double,
) -> Int32 {
  ignore(now_ms)
  match self.web {
    Some(web) => web.sync_input()
    None => 0
  }
}

///|
/// One frame step: `-1` when re-entered, a negative ABI code when the bundle
/// refuses it, otherwise `1` while another frame is owed and `0` when idle.
pub fn[A] SignalWebEntry::step(
  self : SignalWebEntry[A],
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  guard !self.in_init else { return -1 }
  guard self.web is Some(web) else { return 0 }
  if !web.in_step {
    web.driver().set_frame_time_ns(@web.frame_time(now_ms))
  }
  // A frame in flight is resent as staged, so a size or scale change this
  // step carries cannot land until it settles. The viewport the driver
  // staged at is the one it still reports; anything newer is owed a step.
  let in_flight = web.driver().phase() is InFlight
  let (staged_w, staged_h) = web.driver().viewport()
  let scale = @web.dpr_or_one(dpr)
  let rc = web.step(vw, vh, dpr)
  guard rc >= 0 else { return rc }
  web.sync_cursor()
  if in_flight {
    if vw != staged_w || vh != staged_h || scale != self.staged_scale {
      return 1
    }
  } else {
    self.staged_scale = scale
  }
  rc
}

///|
/// Milliseconds until the driver's next deadline (negative: none).
pub fn[A] SignalWebEntry::wait_ms(
  self : SignalWebEntry[A],
  now_ms : UInt64,
) -> Int32 {
  match self.web {
    Some(web) => web.wait_ms(now_ms)
    None => -1
  }
}

///|
pub fn[A] SignalWebEntry::needs_frame(self : SignalWebEntry[A]) -> Int32 {
  match self.web {
    Some(web) => web.needs_frame().to_int()
    None => 0
  }
}

///|
/// `1` once the last frame settled, so the page may drop focus it deferred;
/// `0` while a `Retry` holds it in flight.
pub fn[A] SignalWebEntry::input_settled(self : SignalWebEntry[A]) -> Int32 {
  match self.web {
    Some(web) => (!(web.driver().phase() is InFlight)).to_int()
    None => 1
  }
}

///|
/// Closes the session. `-1` from inside a step; repeated calls are no-ops.
pub fn[A] SignalWebEntry::dispose(self : SignalWebEntry[A]) -> Int32 {
  guard !self.busy() else { return -1 }
  self.release()
  0
}

///|
/// Runs the commands an input callback queued while the browser event is still being handled,
/// so a clipboard write keeps its user activation; the desktop `SignalHost` does the same after
/// each batch. Streams still wait for the next frame, and nothing runs while a frame is in flight.
fn[A] SignalWebEntry::input_boundary(self : SignalWebEntry[A]) -> Unit {
  if self.web is Some(web) && !web.in_step {
    web.driver().flush_commands() |> ignore
  }
}

///|
/// The page's `nb_wb_finish_copy`: completes a clipboard write this session started, once.
pub fn[A] SignalWebEntry::finish_copy(
  self : SignalWebEntry[A],
  lo : Int32,
  hi : Int32,
  code : Int32,
  generation : Int32,
) -> Unit {
  if self.web is Some(web) {
    web.finish_host_copy(lo, hi, code, generation)
  }
}

///|
pub fn[A] SignalWebEntry::push_window_focus(
  self : SignalWebEntry[A],
  focused : Bool,
) -> Unit {
  if self.web is Some(web) {
    web.host().driver().push_window_focus(focused)
  }
}

///|
pub fn[A] SignalWebEntry::push_pointer(
  self : SignalWebEntry[A],
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Unit {
  if self.web is Some(web) {
    web.route_pointer(x, y, phase, button, mods, seq, true)
  }
  self.input_boundary()
}

///|
pub fn[A] SignalWebEntry::push_scroll(
  self : SignalWebEntry[A],
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Unit {
  self.try_scroll(x, y, dx, dy, precise, phase, momentum, mods) |> ignore
}

///|
/// Return 1 when the scene consumed the wheel, 0 to let the page scroll.
pub fn[A] SignalWebEntry::try_scroll(
  self : SignalWebEntry[A],
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Int32 {
  let moved = if self.web is Some(web) {
    web.try_scroll(
      x,
      y,
      dx,
      dy,
      precise,
      phase,
      momentum,
      host_monotonic_ms(),
      mods~,
    )
  } else {
    false
  }
  moved.to_int()
}

///|
/// Returns the tier that took the key (see `SignalWebDriver::push_key`). `id_lo` and `id_hi`
/// name the node of the NBAX v7 packet the key is for, `0, 0` for the focused one.
pub fn[A] SignalWebEntry::push_key(
  self : SignalWebEntry[A],
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  let target = if (id_lo | id_hi) == 0 {
    None
  } else {
    Some(@engine.StableId::{ idx: id_lo, gen: id_hi.reinterpret_as_uint(), })
  }
  let tier = match self.web {
    Some(web) =>
      web.push_key_to(
        vk, mods, phase, composing, unmod_text, insert_text, target,
      )
    None => 7
  }
  self.input_boundary()
  tier
}

///|
pub fn[A] SignalWebEntry::push_ime_marked(
  self : SignalWebEntry[A],
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  if self.web is Some(web) {
    web.push_ime_marked(
      text, sel_start, sel_len, clause_start, clause_len, clause_style,
    )
  }
}

///|
pub fn[A] SignalWebEntry::push_ime_commit(
  self : SignalWebEntry[A],
  text : String,
) -> Unit {
  if self.web is Some(web) {
    web.push_ime_commit(text)
  }
  self.input_boundary()
}

///|
pub fn[A] SignalWebEntry::push_ime_unmark(self : SignalWebEntry[A]) -> Unit {
  if self.web is Some(web) {
    web.push_ime_unmark()
  }
}

///|
/// See `SceneDriver::push_paste`.
pub fn[A] SignalWebEntry::push_paste(
  self : SignalWebEntry[A],
  text : String,
  html~ : String = "",
  bare~ : Bool = false,
) -> Unit {
  if self.web is Some(web) {
    web.push_paste(text, html~, bare~)
  }
  self.input_boundary()
}

///|
/// See `SceneDriver::takes_html`.
pub fn[A] SignalWebEntry::takes_html(self : SignalWebEntry[A]) -> Bool {
  self.web is Some(web) && web.takes_html()
}

///|
pub fn[A] SignalWebEntry::takes_png(self : SignalWebEntry[A]) -> Bool {
  self.web is Some(web) &&
  web.published_session() != 0U &&
  web.published_session() == web.driver().ime_session() &&
  web.driver().takes_clip_data()
}

///|
pub fn[A] SignalWebEntry::push_png(
  self : SignalWebEntry[A],
  data : String,
  size : Int32,
) -> Unit {
  if size > 0 &&
    size <= @signal.MAX_CLIP_BYTES &&
    data.length() == (size + 1) / 2 &&
    self.web is Some(web) &&
    self.takes_png() {
    let bytes = Bytes::makei(size, i => {
      (data.code_unit_at(i / 2).to_int() >> (i % 2 * 8)).to_byte()
    })
    web.driver().push_png(web.published_session(), bytes)
    self.input_boundary()
  }
}

///|
/// An AX request on the node the NBAX v7 packet stamped `ax_rev` names `(id_hi << 32) | id_lo`.
pub fn[A] SignalWebEntry::push_ax_action(
  self : SignalWebEntry[A],
  action_kind : Int32,
  ax_rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  guard self.web is Some(web) else { return }
  web
  .driver()
  .push_ax_action_packed(
    action_kind,
    join_id(id_lo, id_hi),
    value~,
    rev=ax_rev.reinterpret_as_uint(),
  )
  |> ignore
  self.input_boundary()
}

///|
pub fn[A] SignalWebEntry::font_ready(self : SignalWebEntry[A]) -> Unit {
  if self.web is Some(web) {
    web.font_ready()
  }
}

///|
/// Counters exposed by `nb_wb_debug_stat`: `0` accepted frames, `1` font epoch, `2` IME discards, `3` AX
/// revision, `5` (`1`) while a composition is marked, `11` AX packet bytes,
/// `12` IME session, `18` live scene nodes, `19` layout passes, `20` frames
/// handed to submit, `21`/`22` computed/reused layout nodes and `23` (`1`)
/// that the layout counters are available. Other kinds read `0`.
pub fn[A] SignalWebEntry::stat(self : SignalWebEntry[A], kind : Int32) -> Int32 {
  guard self.web is Some(web) else { return 0 }
  let scene = web.driver().scene()
  match kind {
    0 => web.stat(0)
    1 => web.stat(1)
    2 => web.stat(2)
    3 => self.ax_rev.reinterpret_as_int()
    5 => web.stat(13)
    11 => self.ax_bytes
    12 => web.driver().ime_session().reinterpret_as_int()
    18 => scene.live_node_count()
    19 => scene.layout_count()
    20 => web.stat(12)
    21 => scene.layout_work().0.to_int()
    22 => scene.layout_work().1.to_int()
    23 => 1
    _ => 0
  }
}

///|
pub fn[A] SignalWebEntry::try_pointer(
  self : SignalWebEntry[A],
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Int32 {
  if phase == 0 && (button == 3 || button == 4) && self.web is Some(web) {
    let took = web
      .driver()
      .try_navigation(
        x,
        y,
        if button == 3 {
          Back
        } else {
          Forward
        },
        seq.reinterpret_as_uint(),
        mods.reinterpret_as_uint(),
      )
    self.input_boundary()
    return if took { 1 } else { 0 }
  }
  self.push_pointer(x, y, phase, button, mods, seq)
  0
}

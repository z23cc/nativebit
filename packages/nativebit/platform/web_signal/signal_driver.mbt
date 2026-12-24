///|
/// Web input drives a Signal scene through RuntimeHost. The browser ports
/// live in platform/web_core. Dispatch actions from the accepted frame,
/// drain the bundle, then flush and submit one frame.
struct SignalWebDriver {
  bundle : WebJsBundlePort
  ax_encoder : ((@signal.SceneDriver) -> @host.AxEncodedPacket?)?
  clear_color : @nb.Color
  form_statuses : Map[Int32, String]
  copies : Map[Int32, (@signal.ClipboardResult) -> Unit]
  mut next_copy : Int32
  mut end_files : (() -> Unit)?
  /// Tells this driver's clipboard replies from those of earlier drivers in the same instance.
  copy_session : Int32
  /// Frames handed to the page's submit, whatever it answered.
  mut submit_attempts : Int32
  mut accepting_ax : Bool
  host : @runtime_abi.RuntimeHost
  shaper : @web.WebTextShaper
  outbound : @web.WebHostOutbound
  mut in_step : Bool
  mut accepted_frames : Int32
  mut last_ime : @signal.ImeModel?
  mut last_field : UInt64
  mut ime_seq : UInt64
  mut last_submit : Int32
  /// The last error a `dispatch` returned, `0` when none has.
  mut dispatch_error : Int32
  mut step_error : Int32
  mut last_cursor : @host.CursorKind
  /// Flushes the host and hands its frame to the page at `(vw, vh, scale)`;
  /// `ext_entry.mbt` swaps in the extended path. `None` is `flush_base`, named only from the step
  /// so a driver built without stepping links none of the page's imports.
  mut flush : ((SignalWebDriver, Float, Float, Float) -> @runtime_abi.FlushOutcome)?
  /// The page's clock in milliseconds, which times presses. Named only from the entry's `init`, for
  /// the same reason.
  mut clock : (() -> Double)?
  /// The surfaces the page lends the app (`surface_entry.mbt`).
  mut loan : SurfaceLoan?
  /// The text of the last clipboard write, for the ext entry's debug counters.
  mut last_clipboard : String
}

///|
let copy_sessions : Ref[Int32] = { val: 0, }

///|
fn next_copy_session() -> Int32 {
  copy_sessions.val = copy_sessions.val + 1
  copy_sessions.val
}

///|
/// Wraps an already configured host. The bundle is loaded and mounted by the
/// caller through `host()`, before the first `step`.
pub fn SignalWebDriver::new(
  host : @runtime_abi.RuntimeHost,
  ax_encoder? : (@signal.SceneDriver) -> @host.AxEncodedPacket?,
  clear_color~ : @nb.Color = @nb.Color::rgb(0, 0, 0),
) -> SignalWebDriver {
  host.driver().set_tab_exit(true)
  {
    host,
    bundle: WebJsBundlePort::new(),
    ax_encoder,
    clear_color,
    form_statuses: {},
    copies: {},
    next_copy: 0,
    end_files: None,
    copy_session: next_copy_session(),
    submit_attempts: 0,
    accepting_ax: false,
    shaper: @web.WebTextShaper::new(),
    outbound: @web.WebHostOutbound::new(),
    in_step: false,
    accepted_frames: 0,
    last_ime: None,
    last_field: 0UL,
    ime_seq: 0UL,
    last_submit: 0,
    dispatch_error: 0,
    step_error: 0,
    last_cursor: Arrow,
    flush: None,
    clock: None,
    loan: None,
    last_clipboard: "",
  }
}

///|
fn flush_base(
  self : SignalWebDriver,
  vw : Float,
  vh : Float,
  scale : Float,
) -> @runtime_abi.FlushOutcome {
  self.host.flush(
    self.shaper,
    submit=bytes => @web.submit_frame(bytes, []),
    viewport_w=vw,
    viewport_h=vh,
    scale~,
    clear_color=self.clear_color,
  )
}

///|
pub fn SignalWebDriver::host(
  self : SignalWebDriver,
) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
fn SignalWebDriver::driver(self : SignalWebDriver) -> @signal.SceneDriver {
  self.host.driver()
}

///|
pub fn SignalWebDriver::push_pointer(
  self : SignalWebDriver,
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
) -> Unit {
  self.route_pointer(x, y, phase, button, 0, 0, false)
}

///|
fn SignalWebDriver::route_pointer(
  self : SignalWebDriver,
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
  mirror : Bool,
) -> Unit {
  let phase : @engine.PointerPhase = match phase {
    0 => Down
    1 => Move
    2 => Up
    3 => Cancel
    _ => return
  }
  let button : @engine.PointerButton = match button {
    0 => Primary
    1 => Aux
    2 => Secondary
    3 => Back
    4 => Forward
    _ => return
  }
  self
  .driver()
  .push_pointer(
    x,
    y,
    phase,
    button~,
    seq_id=seq.reinterpret_as_uint(),
    mods=mods.reinterpret_as_uint(),
    now_ns=match self.clock {
      Some(now_ms) => @web.frame_time(now_ms())
      None => 0UL
    },
  )
  let d = self.driver()
  if mirror &&
    mods != 32768 &&
    button is Primary &&
    !d.scene().has_layer_stack() {
    d.push_app_input(d.root_scope(), () => {
      self.sync_pointer_state(x, y, phase, seq.reinterpret_as_uint())
    })
    |> ignore
  }
}

///|
/// Drives the scene's own pointer state for a forwarded press. The driver
/// resolves clicks and focus itself, but hover, capture (the active state)
/// and focus visibility only move when the scene sees the event, so mirror
/// it there after the driver has taken the press: a mouse press then shows
/// no keyboard focus ring, and a press on nothing focusable moves focus
/// away. A focused text field or host view keeps the press it already had (rule P2.7):
/// a blank press that would blur it hands focus straight back. Layered
/// scenes drive their own pointer state and are left alone.
fn SignalWebDriver::sync_pointer_state(
  self : SignalWebDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  seq : UInt32,
) -> Unit {
  let scene = self.driver().scene()
  guard !scene.has_layer_stack() else { return }
  let focused_before = scene.focused_id()
  let keep_field = phase is Down &&
    focused_before.is_present() &&
    (
      scene.control_flags_of(focused_before) &
      (@engine.ctrl_text_input | @engine.ctrl_host_view)
    ) !=
    0U
  scene.apply_pointer_ext(seq, phase, x, y) |> ignore
  if keep_field && !scene.focused_id().is_present() {
    self.driver().focus_id(focused_before) |> ignore
  }
}

///|
/// Wheel input. Scrolls and converges every tracked list in place; nothing
/// reaches the bundle.
pub fn SignalWebDriver::push_scroll(
  self : SignalWebDriver,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  now_ms : Double,
  mods~ : Int32 = 0,
) -> Unit {
  self.try_scroll(x, y, dx, dy, precise, phase, momentum, now_ms, mods~)
  |> ignore
}

///|
fn SignalWebDriver::try_scroll(
  self : SignalWebDriver,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  now_ms : Double,
  mods~ : Int32 = 0,
) -> Bool {
  let phase : @engine.ScrollPhase = match phase {
    0 => None
    2 => Began
    3 => Changed
    4 => Ended
    5 => Cancelled
    _ => return false
  }
  let momentum : @engine.MomentumPhase = match momentum {
    0 => None
    1 => Began
    2 => Changed
    3 => Ended
    _ => return false
  }
  self
  .driver()
  .push_scroll(
    x,
    y,
    dx,
    dy,
    now_ns=@web.frame_time(now_ms),
    phase~,
    momentum~,
    precise=precise != 0,
    mods=mods.reinterpret_as_uint(),
  )
}

///|
/// A key-down or repeat, resolved through the `L0`–`L4` chain. `composing`
/// marks an IME-owned event, which only `L1` may consume.
///
/// Returns the tier that took it: `0`–`7` for `L0`–`L4` and `Unhandled`, `8`
/// for a key queued behind a frame in flight. A queued Ctrl or Meta chord the
/// last accepted keymap matches, or a key that the focused field has a meaning
/// of its own for, returns `9`: the page claims it now, before
/// the browser acts on it, though it is dispatched once the frame settles.
/// Plain typing is never claimed while queued.
///
/// `id_lo` and `id_hi` name the node a key pressed on the accessibility mirror is for, as
/// `push_ax_action` does; only that node may take it (`SceneDriver::push_key`). A key from the
/// canvas passes `0, 0`.
pub fn SignalWebDriver::push_key(
  self : SignalWebDriver,
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  let key = join_id(id_lo, id_hi)
  let target = if key == 0UL {
    None
  } else {
    Some(self.driver().scene().find_by_key(key))
  }
  self.push_key_to(vk, mods, phase, composing, unmod_text, insert_text, target)
}

///|
fn join_id(lo : Int32, hi : Int32) -> UInt64 {
  (hi.reinterpret_as_uint().to_uint64() << 32) |
  lo.reinterpret_as_uint().to_uint64()
}

///|
fn SignalWebDriver::push_key_to(
  self : SignalWebDriver,
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  target : @engine.StableId?,
) -> Int32 {
  // Page traversal enters the tab order, regardless of the last click.
  // It is not a keystroke for an editor, shortcut or menu.
  if phase == 3 && vk.reinterpret_as_uint() == @engine.vk_tab {
    let d = self.driver()
    d.push_app_input(d.root_scope(), () => {
      let (w, h) = d.viewport()
      let first = d.scene().tab_candidate(mods != 0, w, h, entering=true)
      if first.is_present() {
        d.focus_id(first) |> ignore
      }
    })
    |> ignore
    return 6
  }
  guard phase == 0 || phase == 2 else { return 0 }
  let code = vk.reinterpret_as_uint()
  let mods = mods.reinterpret_as_uint()
  let selector = if composing == 0 { @web.key_selector(code, mods) } else { 0U }
  // A chord carries its unmodified key text, so `L2` and `L3` can match
  // Cmd+C; typing carries the text it inserts. Without an active IME session
  // no input event follows the key, so the key text is all there is: a secret
  // field types it, and with nothing to type into `L3` matches it.
  let chord = (mods & (@engine.mod_meta | @engine.mod_ctrl)) != 0U
  let driver = self.driver()
  let keyed = composing == 0 &&
    insert_text.is_empty() &&
    (
      driver.waiting_for_key() ||
      !(driver.ime_model() is Some({ active: true, .. }))
    )
  let ev : @signal.KeyInput = {
    key_code: code,
    mods,
    chars: if selector != 0U {
      ""
    } else if chord || keyed {
      unmod_text
    } else {
      insert_text
    },
    selector,
    synthetic_ime: composing != 0,
    repeat: phase == 2,
    ime_session: 0U,
  }
  if self.clock is Some(now) {
    driver.set_frame_time_ns(@web.frame_time(now()))
  }
  let tier = driver.push_key(ev, target?)
  match tier {
    L0 => 0
    L1a => 1
    L1 => 2
    L2 => 3
    L2_5 => 4
    L3 => 5
    L4 => 6
    Unhandled => 7
    Queued =>
      if composing == 0 &&
        (
          (
            chord &&
            selector == 0U &&
            driver
            .scene()
            .resolve_keymap_dispatch(
              @engine.normalize_chord(code, mods, unmod_text),
            )
            is Command(_)
          ) ||
          driver.waiting_for_key() ||
          driver.has_key_meaning(ev)
        ) {
        9
      } else {
        8
      }
  }
}

///|
pub fn SignalWebDriver::push_ime_marked(
  self : SignalWebDriver,
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  let clauses : Array[@engine.MarkedClause] = if clause_start >= 0 &&
    clause_len > 0 {
    [
      {
        start: clause_start.reinterpret_as_uint(),
        len: clause_len.reinterpret_as_uint(),
        style: if clause_style == 1 {
          @engine.clause_style_selected
        } else {
          @engine.clause_style_unselected
        },
      },
    ]
  } else {
    []
  }
  self
  .driver()
  .push_ime_marked(
    text,
    session=self.published_session(),
    sel_start~,
    sel_len~,
    clauses~,
  )
  |> ignore
}

///|
/// The IME session the browser was last told about. Composition events are
/// bound to it when they arrive, so a `compositionend` that trails a
/// `pointerdown` into another field is recognised as stale and dropped rather
/// than written into the new field.
fn SignalWebDriver::published_session(self : SignalWebDriver) -> UInt32 {
  match self.last_ime {
    Some(m) => m.session
    None => 0U
  }
}

///|
pub fn SignalWebDriver::push_ime_commit(
  self : SignalWebDriver,
  text : String,
) -> Unit {
  self.driver().push_ime_commit(text, session=self.published_session())
  |> ignore
}

///|
pub fn SignalWebDriver::push_ime_unmark(self : SignalWebDriver) -> Unit {
  self.driver().push_ime_unmark(session=self.published_session()) |> ignore
}

///|
/// See `SceneDriver::push_paste`.
pub fn SignalWebDriver::push_paste(
  self : SignalWebDriver,
  text : String,
  html~ : String = "",
  bare~ : Bool = false,
) -> Unit {
  let session = self.published_session()
  guard !(text.is_empty() && html.is_empty()) &&
    session != 0U &&
    session == self.driver().ime_session() else {
    return
  }
  self.driver().push_paste(text, html~, bare~, session~) |> ignore
}

///|
/// See `SceneDriver::takes_html`.
pub fn SignalWebDriver::takes_html(self : SignalWebDriver) -> Bool {
  self.driver().takes_html()
}

///|
/// `1` press, `2` focus, `3` set value, on the node with scene key
/// `(id_hi << 32) | id_lo`.
pub fn SignalWebDriver::push_ax_action(
  self : SignalWebDriver,
  action_kind : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  self.driver().push_ax_action(action_kind, join_id(id_lo, id_hi), value~)
  |> ignore
}

///|
pub fn SignalWebDriver::font_ready(self : SignalWebDriver) -> Unit {
  self.shaper.font_ready()
}

///|
fn SignalWebDriver::copy(
  self : SignalWebDriver,
  text : String,
  html : String,
) -> Unit {
  self.last_clipboard = text
  @web.host_clipboard_write(text, html)
}

///|
/// Carries out what the core left for the platform.
fn SignalWebDriver::apply_platform_actions(self : SignalWebDriver) -> Unit {
  for a in self.host.take_platform_actions() {
    match a {
      DiscardIme(session) =>
        @host.HostOutboundPort::discard_ime(self.outbound, session)
      ClipboardWrite(text) => self.copy(text, "")
      ClipboardWriteRich({ text, html, }) => self.copy(text, html)
      _ => ()
    }
  }
}

///|
/// Publishes the focused field's IME model when it changed.
fn SignalWebDriver::sync_ime_model(self : SignalWebDriver) -> Unit {
  let model = self.driver().ime_model()
  let field = if model is Some(_) {
    let { idx, gen, } = self.driver().scene().focused_id()
    (gen.to_uint64() << 32) | idx.reinterpret_as_uint().to_uint64()
  } else {
    0UL
  }
  if model == self.last_ime && field == self.last_field {
    return
  }
  self.last_ime = model
  self.last_field = field
  self.outbound.set_field(field)
  self.ime_seq = self.ime_seq + 1UL
  match model {
    Some(m) =>
      @host.HostOutboundPort::sync_ime_model(
        self.outbound,
        m.active,
        m.session,
        self.ime_seq,
        m.text,
        m.sel_start,
        m.sel_len,
        m.marked_start,
        m.marked_len,
      )
    None =>
      @host.HostOutboundPort::sync_ime_model(
        self.outbound,
        false,
        0U,
        self.ime_seq,
        "",
        0,
        0,
        -1,
        0,
      )
  }
}

///|
/// Publishes an inactive IME model under session `0`, unconditionally.
/// A fresh driver would otherwise stay silent while its model is `None`,
/// leaving the page holding the previous session's field and composition;
/// a late `compositionend` from that composition must find nothing to
/// commit into. The next model change publishes again as usual.
fn SignalWebDriver::invalidate_ime(self : SignalWebDriver) -> Unit {
  self.ime_seq = self.ime_seq + 1UL
  self.last_ime = None
  self.last_field = 0UL
  self.outbound.set_field(0UL)
  @host.HostOutboundPort::sync_ime_model(
    self.outbound,
    false,
    0U,
    self.ime_seq,
    "",
    0,
    0,
    -1,
    0,
  )
}

///|
/// Publishes the cursor under the pointer when it changed: what the driver says, else the hand a
/// page has over anything that can be clicked.
fn SignalWebDriver::sync_cursor(self : SignalWebDriver) -> Unit {
  let desired : @host.CursorKind = match self.driver().cursor() {
    Some(c) => c
    None => {
      let scene = self.driver().scene()
      let hov = scene.hovered_id()
      if scene.is_valid(hov) &&
        (scene.control_flags_of(hov) & @engine.ctrl_disabled) == 0U &&
        scene.action_ref(hov) is Some(_) {
        PointingHand
      } else {
        Arrow
      }
    }
  }
  if desired != self.last_cursor {
    self.last_cursor = desired
    @host.HostOutboundPort::set_cursor(self.outbound, desired)
  }
}

///|
/// Whether the page should schedule another step: the host has work (see
/// `RuntimeHost::needs_frame`), or a loaded font still waits for its epoch.
/// A bump held back by a composition on screen does not count: it waits for
/// the composition to end, which arrives as input.
pub fn SignalWebDriver::needs_frame(self : SignalWebDriver) -> Bool {
  self.bundle.needs_work() ||
  self.host.needs_frame() ||
  self.shaper.needs_font_bump(self.marked()) ||
  (self.loan is Some(loan) && (loan.owes)())
}

///|
fn SignalWebDriver::marked(self : SignalWebDriver) -> Bool {
  self.driver().ime_model() is Some(m) && m.marked_len > 0
}

///|
/// Signal resolves focus on push unless a Retry has closed the write gate.
pub fn SignalWebDriver::sync_input(self : SignalWebDriver) -> Int32 {
  guard !self.in_step else { return -1 }
  if self.driver().phase() is InFlight {
    return 1
  }
  self.in_step = true
  self.sync_ime_model()
  self.in_step = false
  0
}

///|
/// One frame step. While a `Retry` holds the frame in flight, dispatch and
/// drain wait and only the packet is resent. Returns `-1` when re-entered,
/// a negative ABI code when drain or flush refuses the step, `1` when
/// another step is owed, or `0` when idle.
pub fn SignalWebDriver::step(
  self : SignalWebDriver,
  vw : Float,
  vh : Float,
  dpr : Float,
  now_ms? : UInt64,
) -> Int32 {
  guard !self.in_step else { return -1 }
  self.in_step = true
  if now_ms is Some(now) {
    self.driver().set_frame_time(now)
  }
  let rc = self.step_frame(vw, vh, dpr)
  self.in_step = false
  if rc < 0 {
    self.step_error = rc
  }
  rc
}

///|
fn SignalWebDriver::step_frame(
  self : SignalWebDriver,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  let rc = self.host.dispatch_pending()
  if rc < 0 {
    self.dispatch_error = rc
  }
  self.apply_platform_actions()
  let drained = self.host.drain(0)
  if drained < 0 {
    return drained
  }
  self.refresh_form_statuses()
  if self.loan is Some({ fonts: Some(f), .. }) {
    (f.step)()
    self.driver().publish_fonts()
  }
  // A font that finished loading moves the epoch, unless a composition is
  // on screen: reshaping under it would move the candidate window.
  if self.shaper.apply_pending_font_bump(self.marked()) {
    self.driver().scene().mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
  }
  self.sync_ime_model()
  let scale = @web.dpr_or_one(dpr)
  let outcome = match self.flush {
    Some(f) => f(self, vw, vh, scale)
    None => flush_base(self, vw, vh, scale)
  }
  match outcome {
    Frame(_, Some(res)) => {
      self.submit_attempts = self.submit_attempts + 1
      self.last_submit = @web.submit_code(Some(res))
      match res {
        Accepted => {
          self.accepted_frames = self.accepted_frames + 1
          self.shaper.retire_old_shapes()
          self.sync_ime_geometry()
          self.accepting_ax = true
          if self.ax_encoder is Some(encode) &&
            encode(self.driver()) is Some(packet) {
            self.publish_ax_bytes(
              packet.bytes,
              revision=packet.rev,
              external_values=packet.external_values,
            )
          }
          self.accepting_ax = false
        }
        NeedReshape => self.shaper.request_reshape()
        _ => ()
      }
    }
    Refused(rc) => return rc
    Frame(_, None) => ()
  }
  // Input replayed by the settle may have produced actions or edits.
  self.apply_platform_actions()
  self.sync_ime_model()
  self.needs_frame().to_int()
}

///|
fn SignalWebDriver::sync_ime_geometry(self : SignalWebDriver) -> Unit {
  guard self.driver().ime_caret_rect() is Some((caret, rect)) else { return }
  let session = match self.last_ime {
    Some(m) => m.session
    None => 0U
  }
  @host.HostOutboundPort::sync_ime_geometry(
    self.outbound,
    session,
    caret,
    rect,
    true,
  )
}

///|
/// `0` accepted frames, `1` font epoch, `2` IME discards, `3` last submit code,
/// `4` queued input, `5` application entries, `6` live handles, `7` live scene nodes,
/// `8` the last `dispatch` error, `9` stale IME events dropped,
/// `10` all JS bundle lifecycle calls, `11` the last drain/flush error,
/// `12` frames handed to submit, `13` (`1`) while a composition is marked.
/// Unknown kinds read `0`.
pub fn SignalWebDriver::stat(self : SignalWebDriver, kind : Int32) -> Int32 {
  match kind {
    0 => self.accepted_frames
    1 => self.shaper.current_font_epoch().reinterpret_as_int()
    2 => self.outbound.discard_ime_count()
    3 => self.last_submit
    4 => self.driver().pending_input()
    5 => self.bundle.app_js_calls()
    6 => self.host.live_handles()
    7 => self.driver().scene().live_node_count()
    8 => self.dispatch_error
    9 => self.driver().dispatch_log().stale_ime()
    10 => self.bundle.lifecycle_calls()
    11 => self.step_error
    12 => self.submit_attempts
    13 => self.marked().to_int()
    _ => 0
  }
}

///|
/// Closes the instance: the root, every form and the bundle. Refused (`-1`)
/// from inside a step.
pub fn SignalWebDriver::dispose(self : SignalWebDriver) -> Int32 {
  guard !self.in_step else { return -1 }
  guard !(self.host.state() is Closed) else { return 0 }
  if self.loan is Some(loan) {
    self.loan = None
    (loan.end)()
  }
  self.driver().on_submit_result(UnsupportedFeature)
  if self.end_files is Some(end) {
    end()
  }
  let scope = self.host.root_scope()
  let disposed = if scope > 0 { self.host.dispose(scope) } else { 0 }
  let closed = self.host.close()
  self.form_statuses.clear()
  self.driver().set_clipboard_writer(None)
  self.driver().set_data_writer(None)
  self.copies.clear()
  // No shapes survive the final presentation epoch.
  self.shaper.request_reshape()
  self.shaper.retire_old_shapes()
  if disposed != 0 {
    disposed
  } else {
    closed
  }
}

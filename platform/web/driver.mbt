///|
using @engine {type HostEvent, type KeyInterp}

///|
const WINDOW_ID : UInt32 = 1U

///|
priv enum WebInput {
  Event(HostEvent)
  Ime(UInt32, KeyInterp)
  Ax(UInt32, @element.AxAction)
  Copied(UInt64, @element.CommandResult)
}

///|
/// `command_copy` and `nb_wb_finish_copy` result codes (`WEB_ABI.md` §2.3): `-1` is
/// pending, `0` Done, `1` Denied, `2` Unavailable; other codes are invalid.
fn copy_result(code : Int32) -> @element.CommandResult? {
  match code {
    0 => Some(Done)
    1 => Some(Denied)
    2 => Some(Unavailable)
    _ => None
  }
}

///|
fn web_command_copy(
  id : UInt64,
  text : String,
  generation : Int32,
) -> @element.CommandResult? {
  let code = host_command_copy(
    id.to_uint().reinterpret_as_int(),
    (id >> 32).to_uint().reinterpret_as_int(),
    text,
    generation,
  )
  if code == -1 {
    None
  } else {
    // A host that cannot acknowledge later must not leave the copy pending.
    Some(copy_result(code).unwrap_or(Unavailable))
  }
}

///|
priv struct WebSession[State, Msg] {
  rt : @element.Runtime[State, Msg]
  shaper : WebTextShaper
  icons : WebIconPort
  surfaces : WebSurfacePort
  host : WebHostOutbound
  clipboard : WebClipboardPort
  ax : WebAxBridge
  mut queue : Array[WebInput]
  mut posted : Array[Msg]
  mut surface_dirty : Bool
  mut ime_seq : UInt64
  mut accepted_frames : Int32
  mut last_base_bytes : Int32
  mut last_ext_bytes : Int32
  mut render_attempts : Int32
  // NBAX version the accepted view requires when it exceeds the negotiated one, else 0.
  mut nbax_refused : Int32
}

///|
/// Single-window browser driver shared by Web entry packages. Each entry owns one
/// driver and forwards its `nb_wb_*` exports to it (see `WEB_ABI.md` §3).
pub struct WebDriver[State, Msg] {
  priv on_viewport : (@element.Runtime[State, Msg], Int32, Int32, Float) -> Unit
  priv after_input : (@element.Runtime[State, Msg]) -> Unit
  priv mut current : WebSession[State, Msg]?
  priv mut generation : Int32
  priv mut in_step : Bool
  priv nbax : Int32
}

///|
/// `on_viewport` receives the new pixel size and scale on every step before the
/// remaining input is drained. `after_input` runs after input and surface polling, before rendering.
/// `nbax_v2`, `nbax_v3` or `nbax_v4` declares that NBAX version through
/// `protocol_version` and publishes packets of that version; the highest opt-in wins.
pub fn[State, Msg] WebDriver::new(
  on_viewport~ : (@element.Runtime[State, Msg], Int32, Int32, Float) -> Unit = (
    _,
    _,
    _,
    _,
  ) => (),
  after_input~ : (@element.Runtime[State, Msg]) -> Unit = _ => (),
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
) -> WebDriver[State, Msg] {
  let nbax = nbax_version(nbax_v2, nbax_v3, nbax_v4)
  {
    on_viewport,
    after_input,
    current: None,
    generation: 0,
    in_step: false,
    nbax,
  }
}

///|
fn nbax_version(v2 : Bool, v3 : Bool, v4 : Bool) -> Int32 {
  if v4 {
    4
  } else if v3 {
    3
  } else if v2 {
    2
  } else {
    1
  }
}

///|
/// Handshake value for `nb_wb_protocol_version`; index 4 (NBAX) reports the
/// negotiated NBAX version (1 to 4).
pub fn[State, Msg] WebDriver::protocol_version(
  self : WebDriver[State, Msg],
  index : Int32,
) -> Int32 {
  if index == 4 {
    self.nbax
  } else {
    protocol_version(index)
  }
}

///|
pub fn frame_time(now_ms : Double) -> UInt64 {
  if now_ms > 0.0 && !now_ms.is_inf() {
    (now_ms * 1_000_000.0).to_uint64()
  } else {
    0UL
  }
}

///|
pub fn dpr_or_one(dpr : Float) -> Float {
  if dpr > 0.0 && !dpr.is_inf() {
    dpr
  } else {
    1.0
  }
}

///|
pub fn submit_code(result : @engine.SubmitResult?) -> Int32 {
  match result {
    Some(Accepted) => 0
    Some(NeedFull) => 2
    Some(NeedReshape) => 3
    Some(UnsupportedFeature) => 4
    Some(NeedIconRefresh) => 5
    Some(Retry) | None => 1
  }
}

///|
fn[State, Msg] WebSession::render(
  self : WebSession[State, Msg],
  now : UInt64,
) -> @engine.SubmitResult? {
  self.render_attempts = self.render_attempts + 1
  let result = self.rt.frame_with_host_ext(
    [],
    now,
    self.shaper,
    self.icons,
    self.host,
    self.clipboard,
    (base, ext) => {
      let res = submit_frame(base, ext)
      match res {
        Accepted => {
          self.last_base_bytes = base.length()
          self.last_ext_bytes = ext.length()
        }
        // The core may retry icon resolution inside this same frame.
        NeedIconRefresh => self.icons.refresh()
        _ => ()
      }
      res
    },
  ) catch {
    _ => Some(Retry)
  }
  match result {
    Some(Accepted) => {
      self.accepted_frames = self.accepted_frames + 1
      self.shaper.retire_old_shapes()
      // Older encoders abort on newer roles; refuse instead and let the caller report it.
      let required = nbax_version(
        self.rt.requires_nbax_v2(),
        self.rt.requires_nbax_v3(),
        self.rt.requires_nbax_v4(),
      )
      self.nbax_refused = if required > self.ax.version { required } else { 0 }
      if self.nbax_refused == 0 {
        self.ax.publish_accepted(self.rt)
      }
    }
    Some(NeedReshape) => self.shaper.request_reshape()
    _ => ()
  }
  result
}

///|
fn[State, Msg] WebSession::wants_frame(self : WebSession[State, Msg]) -> Bool {
  !self.queue.is_empty() ||
  !self.posted.is_empty() ||
  self.surface_dirty ||
  self.shaper.needs_font_bump(self.host.has_marked()) ||
  self.rt.needs_tick()
}

///|
fn[State, Msg] WebSession::process_events(
  self : WebSession[State, Msg],
  events : Array[HostEvent],
  now : UInt64,
) -> Unit {
  self.rt.process_events_with_host(
    events,
    now,
    self.shaper,
    self.host,
    self.clipboard,
  )
}

///|
fn[State, Msg] WebSession::apply_ime(
  self : WebSession[State, Msg],
  now : UInt64,
  session : UInt32,
  interp : KeyInterp,
) -> Unit {
  self.ime_seq = self.ime_seq + 1UL
  self.process_events(
    [
      Key(
        WINDOW_ID,
        now,
        @engine.key_code_synthetic_ime,
        0U,
        Down,
        self.host.has_marked(),
        true,
        session,
        self.ime_seq,
        "",
        [interp],
      ),
    ],
    now,
  )
}

///|
fn[State, Msg] WebSession::drain(
  self : WebSession[State, Msg],
  now : UInt64,
) -> Bool {
  let queue = self.queue
  self.queue = []
  let mut marked_during_input = self.host.has_marked()
  let events : Array[HostEvent] = []
  for input in queue {
    match input {
      Event(Pointer(win, _, seq, phase, button, mods, x, y)) =>
        events.push(Pointer(win, now, seq, phase, button, mods, x, y))
      Event(Scroll(win, _, phase, momentum, precise, mods, x, y, dx, dy)) =>
        events.push(
          Scroll(win, now, phase, momentum, precise, mods, x, y, dx, dy),
        )
      Event(event) => events.push(event)
      _ => {
        if !events.is_empty() {
          self.process_events(events, now)
          events.clear()
        }
        match input {
          Ime(session, interp) => self.apply_ime(now, session, interp)
          Ax(rev, action) if rev != 0U && rev == self.ax.rev => {
            let _ = self.rt.apply_ax_action_with_host(action, self.host)
          }
          Copied(id, result) => self.rt.finish_copy(id, result)
          _ => ()
        }
        marked_during_input = marked_during_input || self.host.has_marked()
      }
    }
  }
  if !events.is_empty() {
    self.process_events(events, now)
  }
  marked_during_input || self.host.has_marked()
}

///|
/// Install a new session and synchronously submit its first frame. `create` receives
/// the sanitized device pixel ratio. Returns the `NB_SUBMIT_*` code (4 when a newer
/// NBAX version is required than the shell caps or the driver negotiated, before or
/// after `create`), or -1 when called from inside a step.
pub fn[State, Msg] WebDriver::init(
  self : WebDriver[State, Msg],
  dpr : Float,
  primary_mod : Int32,
  shell_caps : Int32,
  create : (Float) -> @element.Runtime[State, Msg],
) -> Int32 {
  guard !self.in_step else { return -1 }
  let caps = shell_caps.reinterpret_as_uint()
  if self.nbax >= 2 {
    @element.check_nbax_v2(caps) catch {
      _ => return 4
    }
  }
  if self.nbax >= 3 {
    @element.check_nbax_v3(caps) catch {
      _ => return 4
    }
  }
  if self.nbax == 4 {
    @element.check_nbax_v4(caps) catch {
      _ => return 4
    }
  }
  self.in_step = true
  self.generation += 1
  let rt = create(dpr_or_one(dpr))
  rt.set_host_caps(web_host_caps)
  rt.set_shell_caps(shell_caps.reinterpret_as_uint())
  rt.set_primary_mod(primary_mod.reinterpret_as_uint())
  rt.set_ax_capture(true)
  if self.current is Some(old) {
    old.rt.dispose(old.shaper, old.icons)
  }
  let session : WebSession[State, Msg] = {
    rt,
    shaper: WebTextShaper::new(),
    icons: WebIconPort::new(),
    surfaces: WebSurfacePort::new(),
    host: WebHostOutbound::new(),
    clipboard: WebClipboardPort::new(),
    ax: WebAxBridge::new(
      nbax_v2=self.nbax == 2,
      nbax_v3=self.nbax == 3,
      nbax_v4=self.nbax == 4,
    ),
    queue: [],
    posted: [],
    surface_dirty: false,
    ime_seq: 0UL,
    accepted_frames: 0,
    last_base_bytes: 0,
    last_ext_bytes: 0,
    render_attempts: 0,
    nbax_refused: 0,
  }
  self.current = Some(session)
  let result = session.render(0UL)
  self.in_step = false
  if session.nbax_refused != 0 {
    4
  } else {
    submit_code(result)
  }
}

///|
/// Settle a browser focus boundary before the next edit, without submitting.
pub fn[State, Msg] WebDriver::sync_input(
  self : WebDriver[State, Msg],
  now_ms : Double,
) -> Int32 {
  guard !self.in_step else { return -1 }
  guard self.current is Some(session) else { return 0 }
  self.in_step = true
  ignore(session.drain(frame_time(now_ms)))
  // An AX action can be the last item, with no event batch after it.
  session.rt.sync_ime_outbound(session.host)
  self.in_step = false
  0
}

///|
/// Non-reentrant frame step: returns -1 when reentered, -2, -3 or -4 when the accepted
/// view needs NBAX v2, v3 or v4 beyond the negotiated version, otherwise 1 while another
/// animation frame is needed and 0 when idle.
pub fn[State, Msg] WebDriver::step(
  self : WebDriver[State, Msg],
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  guard !self.in_step else { return -1 }
  guard self.current is Some(session) else { return 0 }
  self.in_step = true
  let now = frame_time(now_ms)
  let scale = dpr_or_one(dpr)
  let _ = session.rt.set_viewport(vw, vh, scale)
  (self.on_viewport)(
    session.rt,
    (vw * scale).to_int(),
    (vh * scale).to_int(),
    scale,
  )
  let font_was_pending = session.shaper.needs_font_bump(false)
  let had_input = !session.queue.is_empty() || !session.posted.is_empty()
  session.surface_dirty = false
  // Posted completions must wait for all gestures against the displayed frame,
  // even when a focus change drained input earlier.
  let posted = session.posted
  if !posted.is_empty() {
    session.posted = []
  }
  let was_marked = session.drain(now)
  for msg in posted {
    session.rt.dispatch_msg(msg)
  }
  if font_was_pending && session.shaper.apply_pending_font_bump(was_marked) {
    session.rt.scene().mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
  }
  let surface_changed = session.rt.poll_surfaces(session.surfaces)
  (self.after_input)(session.rt)
  if had_input || surface_changed || session.rt.needs_tick() {
    let _ = session.render(now)
  }
  self.in_step = false
  if session.nbax_refused != 0 {
    -session.nbax_refused
  } else {
    session.wants_frame().to_int()
  }
}

///|
pub fn[State, Msg] WebDriver::needs_frame(
  self : WebDriver[State, Msg],
) -> Int32 {
  if self.current is Some(session) {
    session.wants_frame().to_int()
  } else {
    0
  }
}

///|
/// Release the session's shapes and icons and drop queued input. Returns -1 when
/// called from inside a step; repeated calls are no-ops.
pub fn[State, Msg] WebDriver::dispose(self : WebDriver[State, Msg]) -> Int32 {
  guard !self.in_step else { return -1 }
  if self.current is Some(session) {
    self.current = None
    session.queue.clear()
    session.posted.clear()
    session.rt.dispose(session.shaper, session.icons)
  }
  0
}

///|
pub fn[State, Msg] WebDriver::runtime(
  self : WebDriver[State, Msg],
) -> @element.Runtime[State, Msg]? {
  match self.current {
    Some(session) => Some(session.rt)
    None => None
  }
}

///|
/// Queue an application message for delivery after input on the next step.
/// Wake the host on success. Disposing or replacing the session drops pending messages.
pub fn[State, Msg] WebDriver::post_message(
  self : WebDriver[State, Msg],
  msg : Msg,
) -> Bool {
  guard self.current is Some(session) else { return false }
  session.posted.push(msg)
  true
}

///|
fn[State, Msg] WebDriver::enqueue(
  self : WebDriver[State, Msg],
  input : WebInput,
) -> Unit {
  if self.current is Some(session) {
    session.queue.push(input)
  }
}

///|
fn[State, Msg] WebDriver::enqueue_ime(
  self : WebDriver[State, Msg],
  interp : KeyInterp,
) -> Unit {
  // Earlier pointer events can switch the owner before this batch drains.
  if self.current is Some(session) {
    session.queue.push(Ime(session.rt.ime_session_id(), interp))
  }
}

///|
pub fn[State, Msg] WebDriver::push_pointer(
  self : WebDriver[State, Msg],
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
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
    _ => return
  }
  self.enqueue(
    Event(
      Pointer(
        WINDOW_ID,
        0UL,
        seq.reinterpret_as_uint(),
        phase,
        button,
        mods.reinterpret_as_uint(),
        x,
        y,
      ),
    ),
  )
}

///|
pub fn[State, Msg] WebDriver::push_scroll(
  self : WebDriver[State, Msg],
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Unit {
  let phase : @engine.ScrollPhase = match phase {
    0 => None
    2 => Began
    3 => Changed
    4 => Ended
    5 => Cancelled
    _ => return
  }
  let momentum : @engine.MomentumPhase = match momentum {
    0 => None
    1 => Began
    2 => Changed
    3 => Ended
    _ => return
  }
  self.enqueue(
    Event(
      Scroll(
        WINDOW_ID,
        0UL,
        phase,
        momentum,
        precise != 0,
        mods.reinterpret_as_uint(),
        x,
        y,
        dx,
        dy,
      ),
    ),
  )
}

///|
pub fn key_selector(vk : UInt32, mods : UInt32) -> UInt32 {
  let shift = (mods & @engine.mod_shift) != 0U
  let ctrl = (mods & @engine.mod_ctrl) != 0U
  let alt = (mods & @engine.mod_alt) != 0U
  let meta = (mods & @engine.mod_meta) != 0U
  let word = ctrl || alt
  if vk == @engine.vk_left {
    if meta {
      if shift {
        @engine.sel_move_to_beginning_of_line_and_modify_selection
      } else {
        @engine.sel_move_to_beginning_of_line
      }
    } else if shift {
      @engine.sel_move_left_and_modify_selection
    } else if word {
      @engine.sel_move_word_left
    } else {
      @engine.sel_move_left
    }
  } else if vk == @engine.vk_right {
    if meta {
      if shift {
        @engine.sel_move_to_end_of_line_and_modify_selection
      } else {
        @engine.sel_move_to_end_of_line
      }
    } else if shift {
      @engine.sel_move_right_and_modify_selection
    } else if word {
      @engine.sel_move_word_right
    } else {
      @engine.sel_move_right
    }
  } else if vk == @engine.vk_up {
    if shift {
      @engine.sel_move_up_and_modify_selection
    } else {
      @engine.sel_move_up
    }
  } else if vk == @engine.vk_down {
    if shift {
      @engine.sel_move_down_and_modify_selection
    } else {
      @engine.sel_move_down
    }
  } else if vk == @engine.vk_home {
    if shift {
      @engine.sel_move_to_beginning_of_line_and_modify_selection
    } else {
      @engine.sel_move_to_beginning_of_line
    }
  } else if vk == @engine.vk_end {
    if shift {
      @engine.sel_move_to_end_of_line_and_modify_selection
    } else {
      @engine.sel_move_to_end_of_line
    }
  } else if vk == @engine.vk_backspace {
    if meta {
      @engine.sel_delete_to_beginning_of_line
    } else if word {
      @engine.sel_delete_word_backward
    } else {
      @engine.sel_delete_backward
    }
  } else if vk == @engine.vk_forward_delete {
    if word {
      @engine.sel_delete_word_forward
    } else {
      @engine.sel_delete_forward
    }
  } else if (vk == @engine.vk_return || vk == @engine.vk_keypad_enter) &&
    !ctrl &&
    !meta {
    @engine.sel_insert_newline
  } else if vk == @engine.vk_tab && !ctrl && !meta {
    if shift {
      @engine.sel_insert_backtab
    } else {
      @engine.sel_insert_tab
    }
  } else if vk == @engine.vk_escape {
    @engine.sel_cancel_operation
  } else {
    0U
  }
}

///|
pub fn[State, Msg] WebDriver::push_key(
  self : WebDriver[State, Msg],
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
) -> Unit {
  let phase : @engine.KeyPhase = match phase {
    0 => Down
    1 => Up
    2 => Repeat
    _ => return
  }
  let code = vk.reinterpret_as_uint()
  let mods = mods.reinterpret_as_uint()
  let interps : Array[KeyInterp] = []
  if !(phase is Up) && composing == 0 {
    let selector = key_selector(code, mods)
    if selector != 0U {
      interps.push(Selector(selector))
    } else if !insert_text.is_empty() {
      interps.push(InsertText(-1, 0, insert_text))
    }
  }
  self.enqueue(
    Event(
      Key(
        WINDOW_ID,
        0UL,
        code,
        mods,
        phase,
        composing != 0,
        false,
        0U,
        0UL,
        unmod_text,
        interps,
      ),
    ),
  )
}

///|
pub fn[State, Msg] WebDriver::push_ime_marked(
  self : WebDriver[State, Msg],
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
  self.enqueue_ime(SetMarkedText(-1, 0, sel_start, sel_len, text, clauses))
}

///|
pub fn[State, Msg] WebDriver::push_ime_commit(
  self : WebDriver[State, Msg],
  text : String,
) -> Unit {
  self.enqueue_ime(InsertText(-1, 0, text))
}

///|
pub fn[State, Msg] WebDriver::push_ime_unmark(
  self : WebDriver[State, Msg],
) -> Unit {
  self.enqueue_ime(UnmarkText)
}

///|
pub fn[State, Msg] WebDriver::push_paste(
  self : WebDriver[State, Msg],
  text : String,
) -> Unit {
  if !text.is_empty() {
    self.enqueue_ime(InsertText(-1, 0, text))
  }
}

///|
pub fn[State, Msg] WebDriver::push_ax_action(
  self : WebDriver[State, Msg],
  action_kind : Int32,
  ax_rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  let packed_id = (id_hi.reinterpret_as_uint().to_uint64() << 32) |
    id_lo.reinterpret_as_uint().to_uint64()
  let action : @element.AxAction = match action_kind {
    1 => Press(packed_id)
    2 => Focus(packed_id)
    3 => SetValue(packed_id, value)
    4 => Expand(packed_id)
    5 => Collapse(packed_id)
    _ => return
  }
  self.enqueue(Ax(ax_rev.reinterpret_as_uint(), action))
}

///|
/// Completes an asynchronous copy that `command_copy` left pending. The result is
/// queued with input so it reaches the runtime at the next step, never inside one.
/// Invalid codes, a missing session and stale or repeated IDs are ignored.
pub fn[State, Msg] WebDriver::finish_copy(
  self : WebDriver[State, Msg],
  id_lo : Int32,
  id_hi : Int32,
  result : Int32,
  generation : Int32,
) -> Unit {
  guard generation == self.generation else { return }
  guard copy_result(result) is Some(result) else { return }
  let id = (id_hi.reinterpret_as_uint().to_uint64() << 32) |
    id_lo.reinterpret_as_uint().to_uint64()
  self.enqueue(Copied(id, result))
}

///|
pub fn[State, Msg] WebDriver::font_ready(self : WebDriver[State, Msg]) -> Unit {
  if self.current is Some(session) {
    session.shaper.font_ready()
  }
}

///|
pub fn[State, Msg] WebDriver::surface_dirty(
  self : WebDriver[State, Msg],
) -> Unit {
  if self.current is Some(session) {
    session.surface_dirty = true
  }
}

///|
/// Application-independent counters of `nb_wb_debug_stat` (`WEB_ABI.md` §3). Unknown
/// kinds and a missing session read 0.
pub fn[State, Msg] WebDriver::stat(
  self : WebDriver[State, Msg],
  kind : Int32,
) -> Int32 {
  guard self.current is Some(session) else { return 0 }
  match kind {
    0 => session.accepted_frames
    1 => session.shaper.current_font_epoch().reinterpret_as_int()
    2 => session.host.discard_ime_count()
    3 => session.ax.rev.reinterpret_as_int()
    4 => session.ax.node_count
    5 => session.host.has_marked().to_int()
    9 => session.last_base_bytes
    10 => session.last_ext_bytes
    11 => session.ax.packet_bytes
    12 => session.rt.ime_session_id().reinterpret_as_int()
    13 => session.rt.shell_caps().reinterpret_as_int()
    14 => session.rt.primary_mod().reinterpret_as_int()
    15 => (session.nbax_refused != 0).to_int()
    16 => (session.nbax_refused == 3).to_int()
    17 => (session.nbax_refused == 4).to_int()
    18 => session.rt.scene().live_node_count()
    19 => session.rt.scene().layout_count()
    20 => session.render_attempts
    21 => session.rt.scene().layout_work().0.to_int()
    22 => session.rt.scene().layout_work().1.to_int()
    23 => 1 // Placement counters available, including when both are zero.
    _ => 0
  }
}

///|
pub fn[State, Msg] WebDriver::last_clipboard(
  self : WebDriver[State, Msg],
) -> String {
  match self.current {
    Some(session) => session.clipboard.last_written()
    None => ""
  }
}

///|
/// Use in the WebDriver::init factory for entries exporting nb_wb_finish_copy.
/// Keeping this apart from init lets existing entries omit the command_copy import.
pub fn[State, Msg] WebDriver::runtime_with_commands(
  self : WebDriver[State, Msg],
  app : @element.App[State, Msg],
  init : State,
  vw : Float,
  vh : Float,
  scale : Float,
  commands : @element.CommandBindings[State, Msg],
  frame_task? : (State) -> Msg?,
) -> @element.Runtime[State, Msg] {
  let rt = @element.Runtime::new(app, init, vw, vh, scale, frame_task?)
  // A new session can reuse command IDs while a previous write is still pending.
  let generation = self.generation
  rt.enable_commands(commands, copy=(id, text) => {
    web_command_copy(id, text, generation)
  })
  rt
}

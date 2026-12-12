///|
using @engine {type HostEvent, type KeyInterp}

///|
using @wb_app {type WorkbenchState, type WorkbenchMsg}

///|
const WINDOW_ID : UInt32 = 1U

///|
priv enum Input {
  Event(HostEvent)
  Ime(UInt32, KeyInterp)
  Ax(UInt32, @element.AxAction)
}

///|
priv struct Workbench {
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg]
  shaper : @web.WebTextShaper
  icons : @web.WebIconPort
  surfaces : @web.WebSurfacePort
  host : @web.WebHostOutbound
  clipboard : @web.WebClipboardPort
  ax : @web.WebAxBridge
  mut queue : Array[Input]
  mut surface_dirty : Bool
  mut ime_seq : UInt64
  mut accepted_frames : Int32
  mut last_base_bytes : Int32
  mut last_ext_bytes : Int32
}

///|
let current : Ref[Workbench?] = Ref(None)

///|
let in_step : Ref[Bool] = Ref(false)

///|
fn enqueue(input : Input) -> Unit {
  if current.val is Some(wb) {
    wb.queue.push(input)
  }
}

///|
fn enqueue_ime(interp : KeyInterp) -> Unit {
  // Earlier pointer events can switch the owner before this batch drains.
  if current.val is Some(wb) {
    wb.queue.push(Ime(wb.rt.ime_session_id(), interp))
  }
}

///|
fn frame_time(now_ms : Double) -> UInt64 {
  if now_ms > 0.0 && !now_ms.is_inf() {
    (now_ms * 1_000_000.0).to_uint64()
  } else {
    0UL
  }
}

///|
fn dpr_or_one(dpr : Float) -> Float {
  if dpr > 0.0 && !dpr.is_inf() {
    dpr
  } else {
    1.0
  }
}

///|
fn Workbench::render(
  self : Workbench,
  now : UInt64,
  events : Array[HostEvent],
) -> @engine.SubmitResult? {
  let result = self.rt.frame_with_host_ext(
    events,
    now,
    self.shaper,
    self.icons,
    self.host,
    self.clipboard,
    (base, ext) => {
      let res = @web.submit_frame(base, ext)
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
      self.ax.publish_accepted(self.rt)
    }
    Some(NeedReshape) => self.shaper.request_reshape()
    _ => ()
  }
  result
}

///|
fn Workbench::wants_frame(self : Workbench) -> Bool {
  !self.queue.is_empty() ||
  self.surface_dirty ||
  self.shaper.needs_font_bump(self.host.has_marked()) ||
  self.rt.needs_tick()
}

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  @web.protocol_version(index)
}

///|
#export_name("nb_wb_init")
pub fn nb_wb_init(
  vw : Float,
  vh : Float,
  dpr : Float,
  primary_mod : Int32,
  shell_caps : Int32,
  demo_surface_id : Int32,
  demo_surface_gen : Int32,
) -> Int32 {
  guard !in_step.val else { return -1 }
  in_step.val = true
  let scale = dpr_or_one(dpr)
  let mut state = WorkbenchState::initial(
    w_px=(vw * scale).to_int(),
    h_px=(vh * scale).to_int(),
    scale~,
    safe_left=0.0,
    unified_titlebar=false,
    primary_mod=primary_mod.reinterpret_as_uint(),
  )
  if demo_surface_id > 0 {
    state = {
      ..state,
      surface_shared_ref: {
        id: demo_surface_id.reinterpret_as_uint(),
        gen: demo_surface_gen.reinterpret_as_uint(),
      },
    }
  }
  let rt = @element.Runtime::new(
    @wb_app.workbench_app(),
    state,
    vw,
    vh,
    scale,
    clear_color=state.theme().bg_surface,
  )
  rt.set_host_caps(@web.web_host_caps)
  rt.set_shell_caps(shell_caps.reinterpret_as_uint())
  rt.set_primary_mod(primary_mod.reinterpret_as_uint())
  rt.set_ax_capture(true)
  if current.val is Some(old) {
    old.rt.dispose(old.shaper, old.icons)
  }
  let wb : Workbench = {
    rt,
    shaper: @web.WebTextShaper::new(),
    icons: @web.WebIconPort::new(),
    surfaces: @web.WebSurfacePort::new(),
    host: @web.WebHostOutbound::new(),
    clipboard: @web.WebClipboardPort::new(),
    ax: @web.WebAxBridge::new(),
    queue: [],
    surface_dirty: false,
    ime_seq: 0UL,
    accepted_frames: 0,
    last_base_bytes: 0,
    last_ext_bytes: 0,
  }
  current.val = Some(wb)
  let result = wb.render(0UL, [])
  in_step.val = false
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
fn Workbench::process_events(
  self : Workbench,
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
fn Workbench::apply_ime(
  self : Workbench,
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
fn Workbench::drain(self : Workbench, now : UInt64) -> Bool {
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
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  guard !in_step.val else { return -1 }
  guard current.val is Some(wb) else { return 0 }
  in_step.val = true
  let now = frame_time(now_ms)
  let scale = dpr_or_one(dpr)
  let w_px = (vw * scale).to_int()
  let h_px = (vh * scale).to_int()
  let state = wb.rt.state()
  let _ = wb.rt.set_viewport(vw, vh, scale)
  if state.w_px != w_px || state.h_px != h_px || state.scale != scale {
    wb.rt.dispatch_msg(SetViewportOnly(w_px, h_px, scale))
  }
  let font_was_pending = wb.shaper.needs_font_bump(false)
  let had_input = !wb.queue.is_empty()
  wb.surface_dirty = false
  let was_marked = wb.drain(now)
  if font_was_pending && wb.shaper.apply_pending_font_bump(was_marked) {
    wb.rt.scene().mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
  }
  let surface_changed = wb.rt.poll_surfaces(wb.surfaces)
  if wb.rt.state().dark != state.dark {
    wb.rt.set_clear_color(wb.rt.state().theme().bg_surface)
  }
  if had_input || surface_changed || wb.rt.needs_tick() {
    let _ = wb.render(now, [])
  }
  in_step.val = false
  wb.wants_frame().to_int()
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  if current.val is Some(wb) {
    wb.wants_frame().to_int()
  } else {
    0
  }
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
  enqueue(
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
#export_name("nb_wb_push_scroll")
pub fn nb_wb_push_scroll(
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
  enqueue(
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
fn key_selector(vk : UInt32, mods : UInt32) -> UInt32 {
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
#export_name("nb_wb_push_key")
pub fn nb_wb_push_key(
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
  enqueue(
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
#export_name("nb_wb_push_ime_marked")
pub fn nb_wb_push_ime_marked(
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
  enqueue_ime(SetMarkedText(-1, 0, sel_start, sel_len, text, clauses))
}

///|
#export_name("nb_wb_push_ime_commit")
pub fn nb_wb_push_ime_commit(text : String) -> Unit {
  enqueue_ime(InsertText(-1, 0, text))
}

///|
#export_name("nb_wb_push_ime_unmark")
pub fn nb_wb_push_ime_unmark() -> Unit {
  enqueue_ime(UnmarkText)
}

///|
#export_name("nb_wb_push_paste")
pub fn nb_wb_push_paste(text : String) -> Unit {
  if !text.is_empty() {
    enqueue_ime(InsertText(-1, 0, text))
  }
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
  let packed_id = (id_hi.reinterpret_as_uint().to_uint64() << 32) |
    id_lo.reinterpret_as_uint().to_uint64()
  let action : @element.AxAction = match action_kind {
    1 => Press(packed_id)
    2 => Focus(packed_id)
    3 => SetValue(packed_id, value)
    _ => return
  }
  enqueue(Ax(ax_rev.reinterpret_as_uint(), action))
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  if current.val is Some(wb) {
    wb.shaper.font_ready()
  }
}

///|
#export_name("nb_wb_surface_dirty")
pub fn nb_wb_surface_dirty() -> Unit {
  if current.val is Some(wb) {
    wb.surface_dirty = true
  }
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  guard current.val is Some(wb) else { return 0 }
  match kind {
    0 => wb.accepted_frames
    1 => wb.shaper.current_font_epoch().reinterpret_as_int()
    2 => wb.host.discard_ime_count()
    3 => wb.ax.rev.reinterpret_as_int()
    4 => wb.ax.node_count
    5 => wb.host.has_marked().to_int()
    6 => wb.rt.state().dark.to_int()
    7 => wb.rt.state().palette.open.to_int()
    8 => {
      let scene = wb.rt.scene()
      let list = if wb.rt.state().var_vl_mode {
        @wb_app.wb_var_vl_key
      } else {
        @wb_app.wb_vl_key
      }
      match scene.scroll_offset_d(scene.find_by_key(list)) {
        Some((_, y)) => (y * 10.0).to_int()
        None => 0
      }
    }
    9 => wb.last_base_bytes
    10 => wb.last_ext_bytes
    11 => wb.ax.packet_bytes
    12 => wb.rt.ime_session_id().reinterpret_as_int()
    13 => wb.rt.shell_caps().reinterpret_as_int()
    14 => wb.rt.primary_mod().reinterpret_as_int()
    _ => 0
  }
}

///|
#export_name("nb_wb_debug_last_clipboard")
pub fn nb_wb_debug_last_clipboard() -> String {
  if current.val is Some(wb) {
    wb.clipboard.last_written()
  } else {
    ""
  }
}

///|
#export_name("nb_wb_run_script")
pub fn nb_wb_run_script(name : String) -> String {
  "disabled in browser production bundle (\{name}); run via examples/workbench_app tests"
}

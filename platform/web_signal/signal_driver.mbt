///|
/// The fine-grained Web driver: a `@signal.SceneDriver` and a
/// `@runtime_abi.RuntimeHost` behind the same browser host the Elm `WebDriver`
/// uses — `WebTextShaper`, `submit_frame` and `WebHostOutbound`.
///
/// Strictly additive and parallel to `WebDriver`: no existing entry, export or
/// `nb_wb_*` path reaches it. It lives in its own package so that apps built
/// on `platform/web` link no byte of `signal` or `runtime_abi`. Input arrives
/// with the same integer codes as the
/// `WebDriver::push_*` family; the step order is fixed: dispatch the discrete
/// actions of the last accepted frame, let the bundle drain, then flush and
/// submit one frame.
pub struct SignalWebDriver {
  priv host : @runtime_abi.RuntimeHost
  priv shaper : @web.WebTextShaper
  priv outbound : @web.WebHostOutbound
  priv mut in_step : Bool
  priv mut accepted_frames : Int32
  priv mut last_ime : @signal.ImeModel?
  priv mut ime_seq : UInt64
  priv mut last_submit : Int32
}

///|
/// Wraps an already configured host. The bundle is loaded and mounted by the
/// caller through `host()`, before the first `step`.
pub fn SignalWebDriver::new(host : @runtime_abi.RuntimeHost) -> SignalWebDriver {
  {
    host,
    shaper: @web.WebTextShaper::new(),
    outbound: @web.WebHostOutbound::new(),
    in_step: false,
    accepted_frames: 0,
    last_ime: None,
    ime_seq: 0UL,
    last_submit: 0,
  }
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
  self.driver().push_pointer(x, y, phase, button~)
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
  )
  |> ignore
}

///|
/// A key-down or repeat, resolved through the `L0`–`L4` chain. `composing`
/// marks an IME-owned event, which only `L1` may consume.
pub fn SignalWebDriver::push_key(
  self : SignalWebDriver,
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
) -> Int32 {
  guard phase == 0 || phase == 2 else { return 0 }
  let code = vk.reinterpret_as_uint()
  let mods = mods.reinterpret_as_uint()
  let selector = if composing == 0 { @web.key_selector(code, mods) } else { 0U }
  // A chord carries its unmodified key text, so `L2` and `L3` can match
  // Cmd+C; typing carries the text it inserts.
  let chord = (mods & (@engine.mod_meta | @engine.mod_ctrl)) != 0U
  let tier = self
    .driver()
    .push_key({
      key_code: code,
      mods,
      chars: if selector != 0U {
        ""
      } else if chord {
        unmod_text
      } else {
        insert_text
      },
      selector,
      synthetic_ime: composing != 0,
      repeat: phase == 2,
    })
  match tier {
    L0 => 0
    L1a => 1
    L1 => 2
    L2 => 3
    L2_5 => 4
    L3 => 5
    L4 => 6
    Unhandled => 7
    Queued => 8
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
  self.driver().push_ime_marked(text, sel_start~, sel_len~, clauses~) |> ignore
}

///|
pub fn SignalWebDriver::push_ime_commit(
  self : SignalWebDriver,
  text : String,
) -> Unit {
  self.driver().push_ime_commit(text) |> ignore
}

///|
pub fn SignalWebDriver::push_ime_unmark(self : SignalWebDriver) -> Unit {
  self.driver().push_ime_unmark() |> ignore
}

///|
pub fn SignalWebDriver::push_paste(
  self : SignalWebDriver,
  text : String,
) -> Unit {
  if !text.is_empty() {
    self.driver().push_paste(text) |> ignore
  }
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
  let key = (id_hi.reinterpret_as_uint().to_uint64() << 32) |
    id_lo.reinterpret_as_uint().to_uint64()
  self.driver().push_ax_action(action_kind, key, value~) |> ignore
}

///|
pub fn SignalWebDriver::font_ready(self : SignalWebDriver) -> Unit {
  self.shaper.font_ready()
}

///|
/// Carries out what the core left for the platform.
fn SignalWebDriver::apply_platform_actions(self : SignalWebDriver) -> Unit {
  for a in self.host.take_platform_actions() {
    match a {
      DiscardIme(session) =>
        @element.HostOutboundPort::discard_ime(self.outbound, session)
      ClipboardWrite(text) => @web.host_clipboard_write(text)
      _ => ()
    }
  }
}

///|
/// Publishes the focused field's IME model when it changed.
fn SignalWebDriver::sync_ime_model(self : SignalWebDriver) -> Unit {
  let model = self.driver().ime_model()
  if model == self.last_ime {
    return
  }
  self.last_ime = model
  self.ime_seq = self.ime_seq + 1UL
  match model {
    Some(m) =>
      @element.HostOutboundPort::sync_ime_model(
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
      @element.HostOutboundPort::sync_ime_model(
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
/// One frame step. Returns `-1` when re-entered, `1` while input is still
/// queued behind a frame in flight, else `0`.
pub fn SignalWebDriver::step(
  self : SignalWebDriver,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  guard !self.in_step else { return -1 }
  self.in_step = true
  self.host.dispatch_pending() |> ignore
  self.apply_platform_actions()
  self.host.drain(0) |> ignore
  self.sync_ime_model()
  let empty_ext : FixedArray[Byte] = []
  let outcome = self.host.flush(
    self.shaper,
    submit=bytes => @web.submit_frame(bytes, empty_ext),
    viewport_w=vw,
    viewport_h=vh,
    scale=@web.dpr_or_one(dpr),
  )
  match outcome {
    Frame(_, Some(res)) => {
      self.last_submit = @web.submit_code(Some(res))
      match res {
        Accepted => {
          self.accepted_frames = self.accepted_frames + 1
          self.shaper.retire_old_shapes()
          self.sync_ime_geometry()
        }
        NeedReshape => self.shaper.request_reshape()
        _ => ()
      }
    }
    _ => ()
  }
  // Input replayed by the settle may have produced actions or edits.
  self.apply_platform_actions()
  self.sync_ime_model()
  self.in_step = false
  (self.driver().pending_input() > 0).to_int()
}

///|
fn SignalWebDriver::sync_ime_geometry(self : SignalWebDriver) -> Unit {
  guard self.driver().ime_caret_rect() is Some((caret, rect)) else { return }
  let session = match self.last_ime {
    Some(m) => m.session
    None => 0U
  }
  @element.HostOutboundPort::sync_ime_geometry(
    self.outbound,
    session,
    caret,
    rect,
    true,
  )
}

///|
/// `0` accepted frames, `1` font epoch, `2` IME discards, `3` last submit code,
/// `4` queued input, `5` bundle calls, `6` live handles, `7` live scene nodes.
/// Unknown kinds read `0`.
pub fn SignalWebDriver::stat(self : SignalWebDriver, kind : Int32) -> Int32 {
  match kind {
    0 => self.accepted_frames
    1 => self.shaper.current_font_epoch().reinterpret_as_int()
    2 => self.outbound.discard_ime_count()
    3 => self.last_submit
    4 => self.driver().pending_input()
    5 => self.host.bundle_calls()
    6 => self.host.live_handles()
    7 => self.driver().scene().live_node_count()
    _ => 0
  }
}

///|
/// Closes the instance: the root, every form and the bundle. Refused (`-1`)
/// from inside a step.
pub fn SignalWebDriver::dispose(self : SignalWebDriver) -> Int32 {
  guard !self.in_step else { return -1 }
  self.host.close()
}

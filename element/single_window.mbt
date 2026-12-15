///|
/// Failures shared by the desktop single-window `run` drivers (`docs/phase5-spec.md` §2.3).
#derive(Eq, Debug)
pub suberror WindowRunError {
  /// Requested logical content size `(width, height)`.
  InvalidWindowSize(Int32, Int32)
  /// Every render capability was rejected; carries the capabilities the session started with.
  RenderAborted(UInt32)
  /// Last non-accepted submit result and the number of consecutive non-accepted rounds.
  SubmitStalled(@engine.SubmitResult, Int32)
}

///|
/// Consecutive visible rounds without an `Accepted` submit before a session gives up.
pub let max_unaccepted_rounds : Int32 = 120

///|
/// Reject a non-positive logical content size before any host resource is created.
pub fn validate_window_size(
  width : Int32,
  height : Int32,
) -> Unit raise WindowRunError {
  if width <= 0 || height <= 0 {
    raise InvalidWindowSize(width, height)
  }
}

///|
/// Platform-independent lifecycle and failure policy for one window driven by a desktop host.
/// Ports and the submit callback are passed per call, like `step_window`, so the same policy runs
/// headless with deterministic ports.
pub struct WindowSession[State, Msg] {
  priv rt : Runtime[State, Msg]
  priv window_id : UInt32
  priv on_toolbar : ((State, UInt32) -> Msg?)?
  priv initial_caps : UInt32
  priv mut close_requested : Bool
  priv mut quit_token : UInt64
  priv mut render_pending : Bool
  priv mut unaccepted : Int32
}

///|
/// Create a session after the runtime's host capabilities are configured. The first frame is
/// pending so the window paints without waiting for input.
pub fn[State, Msg] WindowSession::new(
  rt : Runtime[State, Msg],
  window_id : UInt32,
  on_toolbar? : (State, UInt32) -> Msg?,
) -> WindowSession[State, Msg] {
  {
    rt,
    window_id,
    on_toolbar,
    initial_caps: rt.effective_caps(),
    close_requested: false,
    quit_token: 0UL,
    render_pending: true,
    unaccepted: 0,
  }
}

///|
pub fn[State, Msg] WindowSession::runtime(
  self : WindowSession[State, Msg],
) -> Runtime[State, Msg] {
  self.rt
}

///|
/// `true` once this window's `CloseRequested` or an application quit request was observed.
pub fn[State, Msg] WindowSession::exit_requested(
  self : WindowSession[State, Msg],
) -> Bool {
  self.close_requested || self.quit_token != 0UL
}

///|
/// Token of the recorded `AppQuitRequested`, or `0` when none was seen.
pub fn[State, Msg] WindowSession::quit_token(
  self : WindowSession[State, Msg],
) -> UInt64 {
  self.quit_token
}

///|
/// Consecutive visible rounds whose final submit result was not `Accepted`.
pub fn[State, Msg] WindowSession::unaccepted_rounds(
  self : WindowSession[State, Msg],
) -> Int32 {
  self.unaccepted
}

///|
/// Schedule one frame attempt on the next display tick even when `needs_tick()` is false
/// (e.g. accessibility capture). The runtime still skips the submit if nothing is dirty.
pub fn[State, Msg] WindowSession::request_frame(
  self : WindowSession[State, Msg],
) -> Unit {
  self.render_pending = true
}

///|
/// `true` when the next display tick should render.
pub fn[State, Msg] WindowSession::wants_frame(
  self : WindowSession[State, Msg],
) -> Bool {
  !self.exit_requested() &&
  !self.rt.is_disposed() &&
  !self.rt.is_occluded() &&
  (self.render_pending || self.rt.needs_tick())
}

///|
/// Consume one dispatch batch without rendering and return the barrier serial to acknowledge.
/// This window's `CloseRequested` ends the session even when `App::on_host` maps it to `None`;
/// a batch that closes is still processed in order so its barrier can be acknowledged.
pub fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  P : @engine.IconPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] WindowSession::process(
  self : WindowSession[State, Msg],
  batch : DispatchBatch,
  now_ns : UInt64,
  shaper : T,
  icons : P,
  host : H,
  clipboard : C,
) -> UInt64 raise @engine.PacketError {
  for item in batch.items {
    if item is Events(wid, evs) && wid == self.window_id {
      for ev in evs {
        if ev is Signal(_, _, CloseRequested) {
          self.close_requested = true
        }
      }
    }
  }
  let demand = step_window(
    self.rt,
    self.window_id,
    batch,
    now_ns,
    shaper,
    icons,
    host,
    clipboard,
    fn(cmd) {
      if cmd is AppQuitRequested(tok) && tok != 0UL && self.quit_token == 0UL {
        self.quit_token = tok
      } else if cmd is ToolbarAction(id, index) &&
        id == self.window_id &&
        self.on_toolbar is Some(action) &&
        action(self.rt.state(), index) is Some(msg) {
        self.rt.dispatch_msg(msg)
        self.request_frame()
      }
    },
    // Never invoked: rendering is driven separately by `render` on the display cadence.
    fn(_, _) { Retry },
    render_due=false,
  )
  if demand.needs_frame {
    self.render_pending = true
  }
  demand.max_ack_serial
}

///|
/// Drive at most one frame and account its final submit result.
/// `read_metrics` returns a same-generation `(width_px, height_px, scale)` snapshot, or `None`
/// when the window has no usable size; it is only consulted after `NeedFull`.
/// Raises `RenderAborted` once every capability is rejected and `SubmitStalled` after
/// `max_unaccepted_rounds` consecutive non-accepted rounds. Rounds without a submit do not count.
/// Raises `ProtocolMismatch` if an accepted view requires a newer NBAX version than enabled.
pub fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  P : @engine.IconPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] WindowSession::render(
  self : WindowSession[State, Msg],
  now_ns : UInt64,
  shaper : T,
  icons : P,
  host : H,
  clipboard : C,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  read_metrics : () -> (Int32, Int32, Float)?,
) -> @engine.SubmitResult? raise {
  self.render_pending = false
  let res = self.rt.frame_with_host_ext(
    [],
    now_ns,
    shaper,
    icons,
    host,
    clipboard,
    submit,
  )
  match res {
    None => ()
    Some(Accepted) => {
      // Detect a missing opt-in even when no screen reader has requested a tree.
      // `requires_nbax_v5` is deliberately absent: v5 error semantics degrade on an older
      // host instead of refusing the frame.
      if self.rt.requires_nbax_v4() {
        check_nbax_v4(self.rt.shell_caps())
      } else if self.rt.requires_nbax_v3() {
        check_nbax_v3(self.rt.shell_caps())
      } else if self.rt.requires_nbax_v2() {
        check_nbax_v2(self.rt.shell_caps())
      }
      self.unaccepted = 0
    }
    Some(failed) => {
      self.render_pending = true
      if failed is NeedFull && read_metrics() is Some((w_px, h_px, scale)) {
        let s : Float = if scale > 0.0 { scale } else { 1.0 }
        self.rt.apply_need_full_metrics(
          Float::from_int(w_px) / s,
          Float::from_int(h_px) / s,
          s,
        )
      }
      if failed is UnsupportedFeature &&
        self.rt.effective_caps() == @engine.host_cap_none {
        raise RenderAborted(self.initial_caps)
      }
      self.unaccepted = self.unaccepted + 1
      if self.unaccepted >= max_unaccepted_rounds {
        raise SubmitStalled(failed, self.unaccepted)
      }
    }
  }
  res
}

///|
/// Default poll bound for desktop hosts that also drain application work on each turn.
pub const IDLE_WAIT_MS : Int32 = @signal_host.IDLE_WAIT_MS

///|
/// Batches a live-resize tick drains at most before it paints.
const LIVE_RESIZE_MAX_BATCHES : Int32 = 8

///|
/// Runs a group on one native ledger until its last window and hold are gone or the app quits. Each turn
/// delivers input, steps every window, then runs `on_turn`; teardown follows each phase outside
/// dispatch. `start` opens the first windows.
///
/// `poll(wait_ms, on_live_resize)` returns the next batch; `on_live_resize` is offered only while
/// a single window is open, for a platform whose native tracking loop suspends this one, and it
/// then drains batches with `tracking_poll`, steps and asks for display ticks itself. It never
/// opens, closes or tears down a window. `pace_in_loop` sets each window's frame demand before
/// every poll, for a platform that paces display ticks that way.
///
/// The batch barrier is acknowledged exactly once. On the way out every window is torn down,
/// then the quit token is handed back or honoured (`SignalWindowGroup::finish`).
pub fn drive(
  start : (SignalWindowManager) -> Unit raise,
  on_turn? : (SignalWindowManager) -> Unit raise,
  window_port? : WindowPort,
  create~ : (WindowRequest) -> NativeWindowOps raise,
  poll~ : (Int32, (() -> Unit)?) -> @host.DispatchBatch raise,
  tracking_poll? : () -> @host.DispatchBatch raise,
  ack~ : (UInt64) -> Unit,
  cancel_quit~ : (UInt64) -> Unit,
  confirm_quit~ : (UInt64) -> Unit = _ => (),
  pace_in_loop~ : Bool = false,
  on_app_menu? : (UInt64, UInt32) -> Unit,
  on_window_error? : (UInt32, @signal_host.SignalRunError) -> Unit,
) -> Unit raise {
  let group = SignalWindowGroup::new(
    window_port?,
    create~,
    cancel_quit~,
    confirm_quit~,
    on_app_menu?,
    on_window_error?,
  )
  @signal.turn_stage(App) |> ignore
  defer @signal.turn_stage(Idle) |> ignore
  defer group.finish()
  group.turn(start)
  group.flush()
  let resize_error : Ref[Error?] = Ref(None)
  let in_resize = Ref(false)
  let resize_demand = Ref(false)
  let on_live_resize = fn() -> Unit {
    if in_resize.val || resize_error.val is Some(_) || group.live_count() != 1 {
      return
    }
    guard tracking_poll is Some(drain) else { return }
    in_resize.val = true
    @signal.turn_stage(Input) |> ignore
    defer @signal.turn_stage(Idle) |> ignore
    try {
      for _i = 0; _i < LIVE_RESIZE_MAX_BATCHES; _i = _i + 1 {
        let batch = drain()
        if batch.items.is_empty() && batch.max_barrier_serial == 0UL {
          break
        }
        group.dispatch(batch, ack)
        if group.live_count() != 1 {
          break
        }
      }
      @signal.turn_stage(App) |> ignore
      group.advance()
      group.step_all()
      group.advance()
      // The native tick cleared its frame request; this asks for the next one.
      if group.pace_frame_demand() {
        resize_demand.val = true
      }
    } catch {
      err => {
        resize_error.val = Some(err)
        // The run ends: no display tick may outlive the error.
        group.clear_frame_demand()
        resize_demand.val = false
      }
    }
    in_resize.val = false
  }
  while group.running() {
    if pace_in_loop {
      group.pace_frame_demand() |> ignore
    }
    let resize = if tracking_poll is Some(_) && group.live_count() == 1 {
      Some(on_live_resize)
    } else {
      None
    }
    @signal.turn_stage(Idle) |> ignore
    let batch = poll(group.wait_ms(), resize)
    @signal.turn_stage(Input) |> ignore
    if resize_error.val is Some(err) {
      // Not delivered: its quit tokens go back once the windows are gone.
      group.abandon(batch, ack)
      raise err
    }
    if resize_demand.val {
      // The loop paces itself with `wait_ms`; display ticks were only for the tracking loop.
      resize_demand.val = false
      group.clear_frame_demand()
    }
    group.dispatch(batch, ack)
    @signal.turn_stage(App) |> ignore
    group.advance()
    group.flush()
    if !group.running() {
      break
    }
    group.step_all()
    group.advance()
    group.flush()
    if !group.running() {
      break
    }
    if on_turn is Some(f) {
      group.turn(f)
    } else if !group.later.is_empty() {
      group.turn(_ => ())
    }
    group.flush()
  }
  group.completed = true
}

///|
fn SignalWindowGroup::running(self : SignalWindowGroup) -> Bool {
  !self.stopped && (self.holds > 0 || self.live_count() > 0)
}

///|
/// Keep the app alive without windows. Call the returned release on the UI
/// thread, or give it to scope.on_cleanup. Releasing twice is harmless.
/// An accepted quit ends the run even with holds outstanding.
pub fn SignalWindowManager::hold(self : SignalWindowManager) -> () -> Unit {
  let g = self.group
  guard !g.stopped else { return () => () }
  g.holds += 1
  let active = Ref(true)
  () => {
    if active.val {
      active.val = false
      g.holds -= 1
    }
  }
}

///|
/// Run `f` in the next manager turn, once. For a button or a menu command, whose handler runs
/// outside a turn. Dropped when the app ends first.
pub fn SignalWindowManager::next_turn(
  self : SignalWindowManager,
  f : () -> Unit,
) -> Unit {
  if !self.group.stopped {
    self.group.later.push(f)
  }
}

///|
/// Ask every close guard. Only after unanimous consent, call approve before
/// closing. A false answer keeps the windows open. Call inside a manager turn.
/// Returns whether the request started, even if a guard refuses it.
pub fn SignalWindowManager::request_guarded_quit(
  self : SignalWindowManager,
  approve : () -> Bool,
) -> Bool {
  let g = self.group
  guard g.in_turn() && !g.stopped && g.quit is Idle else { return false }
  g.scope = 0U
  g.quit = Pending(0UL)
  let release = self.hold()
  g.approval = Some(allowed => {
    release()
    allowed && approve()
  })
  g.advance()
  true
}

///|
/// After teardown, true only for a normal return from drive.
pub fn SignalWindowManager::on_exit(
  self : SignalWindowManager,
  done : (Bool) -> Unit,
) -> Unit {
  if self.group.stopped {
    done(false)
  } else {
    self.group.exits.push(done)
  }
}

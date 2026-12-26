///|
/// The single consumer of discrete input.
///
/// Every discrete input (pointer, wheel, key, IME, paste, AX, dialog completion) either
/// runs now, as the consumer, or is queued in `pending_input`. It runs now only when
/// nothing is queued ahead of it and nothing is in progress: no frame, no consumer already
/// running, no batch or flush open, and the driver settled. Input pushed from inside any of
/// those — an effect, a callback, the window's `submit`, the settle that precedes this
/// input — is appended, so arrival order is delivery order and nothing jumps the queue.
/// Returns `false` with `input` queued.
fn SceneDriver::begin_consume(self : SceneDriver, input : PendingInput) -> Bool {
  self.wake()
  guard self.pending_input.is_empty() &&
    !self.consuming &&
    !self.in_frame &&
    !self.graph.is_busy() else {
    self.pending_input.push(input)
    return false
  }
  // The input holds its place before the settle runs: anything the settle's cleanups or
  // reveals push is appended behind it, as it would be on a replay.
  self.consuming = true
  self.settle(true)
  true
}

///|
/// Ends a direct delivery and delivers whatever was appended meanwhile.
fn SceneDriver::end_consume(self : SceneDriver) -> Unit {
  self.consuming = false
  self.drain_input()
}

///|
/// Delivers queued input in arrival order, each item after a settle. What the handlers push
/// meanwhile lands behind it. Handlers that never stop pushing do not hold the window: after
/// `turn_rounds` such items the rest waits for the next step, which the driver asks for
/// (`needs_frame`).
fn SceneDriver::drain_input(self : SceneDriver) -> Unit {
  guard !self.consuming && !self.in_frame && !self.graph.is_busy() else {
    return
  }
  self.consuming = true
  for _ in 0..<(self.pending_input.length() + turn_rounds) {
    guard !self.pending_input.is_empty() else { break }
    self.settle(true)
    let input = self.pending_input.remove(0)
    self.apply_input(input)
  }
  self.consuming = false
}

///|
fn SceneDriver::apply_input(self : SceneDriver, input : PendingInput) -> Unit {
  match input {
    Pointer(x, y, phase, button, ns, seq, mods) =>
      self.apply_pointer(x, y, phase, button, ns, seq, mods)
    Scroll(now, phase, momentum, precise, x, y, dx, dy, mods) =>
      self.apply_scroll(now, phase, momentum, precise, x, y, dx, dy, mods)
      |> ignore
    Key(ev, target) => self.apply_key_to(ev, target) |> ignore
    ImeMarked(text, s, l, clauses, session, rs, rl) =>
      self.apply_ime_marked(text, s, l, clauses, session, rs, rl) |> ignore
    ImeCommit(text, session, rs, rl) =>
      self.apply_ime_commit(text, session, rs, rl) |> ignore
    ImeUnmark(session) => self.apply_ime_unmark(session) |> ignore
    Paste(clip, bare, session) =>
      if session == 0U || session == self.ime_session {
        self.apply_paste(clip, bare) |> ignore
      }
    Ax(request) => self.apply_ax(request) |> ignore
    Deliver(f) => f()
  }
}

///|
/// Makes every write so far visible before the next input reads anything: effects, then each
/// installed stage (the layer commit and its lifecycle work, the cursor reveals, the pointer
/// session's check). When it returns the tree is settled and input may be dispatched: a turn
/// always ends (`Causes`, `turn_rounds`). Without an installed stage, a list cursor or a
/// drag or wheel binding this does nothing, so such a driver behaves exactly as before.
///
/// Returns at once inside a frame, which runs stages of its own. `lifecycle` is `false` only
/// for the settle right after a submit result, so exit completions registered by that
/// `Accepted` are consumed at the next external input or frame start, never inside the commit
/// that found them.
fn SceneDriver::settle(self : SceneDriver, lifecycle : Bool) -> Unit {
  let reveals = !self.cursors.is_empty()
  // A context menu routes by what the node is now: its pending writes land first (rule A).
  guard self.layers is Some(_) ||
    reveals ||
    self.lock is Some(_) ||
    self.drag_hook is Some(_) ||
    self.wheel_hook is Some(_) ||
    self.watch is Some(_) ||
    self.context_hook is Some(_) ||
    self.focus_hook is Some({ wait: Some(_), .. }) else {
    return
  }
  guard !self.in_frame && !self.settling else { return }
  let lifecycle = lifecycle && !self.submit_replay
  self.settling = true
  let mut waited = false
  for _ in 0..<turn_rounds {
    self.graph.flush() |> ignore
    let more = match self.layers {
      Some(hooks) => hooks.settle_stage(lifecycle)
      None => false
    }
    // Step 3.2 (rule D): a cursor row waiting to be revealed scrolls now, read as it is after
    // every write so far; the rows that scroll in are built by the next round's flush.
    let moved = reveals && self.apply_reveals()
    // Step 3.3 (rule F3): a pointer session whose node this round made unfit for input ends.
    let dropped = self.check_pointer()
    // So does a wait for a second stroke. Once a turn: one that starts over in its cancel, in a
    // layer that still takes no input, ends with the next key.
    let ended = !waited && self.check_wait()
    waited = waited || ended
    if self.watch is Some(w) {
      w.sync_state() |> ignore
    }
    if !more &&
      !moved &&
      !dropped &&
      !ended &&
      self.graph.pending_effects() == 0 {
      break
    }
  } nobreak {
    self.stop_turn()
  }
  self.settling = false
}

///|
/// How many rounds a turn may take to come to rest. A round ends with no effect waiting, so only
/// layers, reveals and focus moves that each cause the next one (a layer whose content opens a new
/// layer) reach it.
let turn_rounds : Int32 = 256

///|
/// Ends a turn that does not come to rest. What it would do next is dropped until something else
/// changes, so the window does not ask for frames without end.
fn SceneDriver::stop_turn(self : SceneDriver) -> Unit {
  self.graph.report(Fault::new(TurnNeverEnds))
  self.graph.flush() |> ignore
  if self.layers is Some(l) {
    l.drop_pending()
  }
}

///|
/// Runs application code: a callback the driver delivers, or app work started outside
/// any input. The whole call is one batch, and the outermost call settles before it
/// returns, so the next input sees every write and every layer change it made. A call
/// nested in a batch, a flush, a settle or a frame being built commits nothing early:
/// whoever is outermost settles. While the window answers a packet the whole call waits in
/// line with the input: the tree must stay the one the answer is about.
pub fn SceneDriver::invoke_app(self : SceneDriver, f : () -> Unit) -> Unit {
  if self.submitting {
    self.pending_input.push(Deliver(() => self.invoke_app(f)))
    return
  }
  let prior_stage = turn_stage(App)
  defer turn_stage(prior_stage) |> ignore
  self.graph.batch(f)
  if !self.graph.is_busy() && !self.settling && !self.in_frame {
    self.settle(true)
    self.drain_input()
  }
}

///|
/// The layer commit inside a frame, where `settle` does not run: apply the
/// controller and the effects its builds queued until both are quiet.
fn SceneDriver::commit_layers_in_frame(self : SceneDriver) -> Unit {
  guard self.layers is Some(l) else { return }
  for _ in 0..<turn_rounds {
    let committed = l.settle_stage(false)
    let ran = self.graph.flush()
    self.effect_runs_in_frame = self.effect_runs_in_frame + ran
    if !committed && ran == 0 {
      break
    }
  } nobreak {
    self.stop_turn()
  }
}

///|
/// The frame's convergence point for everything derived from the tree, focus and hover
/// (§6.1 steps 3–5, rule A): commit (with the tooltip pick), layout, focus scopes, a
/// composition its field lost to a modal, and the tooltip pick again, repeated while any
/// step left a write behind; the IME owner moves once the round is quiet; then placement. An AnchorLost callback sends the frame back through the same loop. A step
/// is never skipped because the caller "did nothing": an IME handoff that commits text an
/// effect reads, or a focus move that changes the tooltip, is a write like any other. The
/// frame shares one budget of 8 AnchorLost callbacks; results beyond it wait in
/// `deferred_lost` for the next settle. Returns `false` when a callback took the root down.
fn SceneDriver::converge_frame(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
) -> Bool {
  guard self.layers is Some(l) else { return true }
  let moved = @engine.dirty_hit | @engine.dirty_scroll | @engine.dirty_view
  let mut budget = 8
  for _ in 0..<9 {
    for _ in 0..<turn_rounds {
      self.commit_layers_in_frame()
      self.run_layout(shaper)
      if self.scene.settle_focus_scopes(self.vw, self.vh) {
        self.run_layout(shaper)
      }
      // The IME owner moves only once nothing is left to settle, so it moves once per
      // frame, to the final focus.
      let held = self.commit_lost_composition()
      let quiet = !held && self.graph.pending_effects() == 0
      let moved = quiet && self.sync_ime_owner()
      l.sync_tooltip()
      if quiet && !moved && self.graph.pending_effects() == 0 {
        break
      }
    } nobreak {
      self.stop_turn()
    }
    if (self.scene.dirty_flags() & moved) == 0U {
      break
    }
    let (before, _) = self.scene.layout_work()
    let (ran, left) = l.place(self.vw, self.vh, shaper, budget)
    budget = left
    guard self.has_live_root() else { return false }
    // Placing lays a layer out again when it has to fit the window.
    let grew = self.layout_hook is Some(h) &&
      self.scene.layout_work().0 != before &&
      (h.run)(true)
    if !ran && !grew {
      break
    }
  }
  true
}

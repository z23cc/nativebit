///|
/// Requests requiring an immediate result cannot fall back to queued input.
fn SceneDriver::can_apply_now(self : SceneDriver) -> Bool {
  self.pending_input.is_empty() &&
  !self.consuming &&
  !self.framing &&
  !self.in_frame &&
  !self.settling &&
  !self.submitting &&
  !self.graph.is_busy()
}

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
  guard self.prepare_input(input) else {
    self.consuming = false
    return false
  }
  true
}

///|
fn KeyInput::is_tab(self : KeyInput) -> Bool {
  self.key_code == @engine.vk_tab ||
  self.selector == @engine.sel_insert_tab ||
  self.selector == @engine.sel_insert_backtab
}

///|
fn SceneDriver::prepare_input(self : SceneDriver, input : PendingInput) -> Bool {
  let tab = input is Key(ev, _) && ev.is_tab()
  // Each blur can select a different editor and then replace its record.
  for _ in 0..<turn_rounds {
    self.settle(true)
    if !self.check_row_focus(tab~) {
      return true
    }
  }
  self.stop_turn()
  false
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
    let input = self.pending_input.remove(0)
    guard self.prepare_input(input) else { break }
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
/// stage (the layer commit and its lifecycle work, the cursor reveals, the pointer
/// session's check). When it returns the tree is settled and input may be dispatched: a turn
/// always ends (`Causes`, `turn_rounds`). It is the same whether or not
/// the window has any layer.
///
/// Returns at once inside a frame, which runs stages of its own. `lifecycle` is `false` only
/// for the settle right after a submit result, so exit completions registered by that
/// `Accepted` are consumed at the next external input or frame start, never inside the commit
/// that found them.
fn SceneDriver::settle(self : SceneDriver, lifecycle : Bool) -> Unit {
  guard !self.in_frame && !self.settling else { return }
  let lifecycle = lifecycle && !self.submit_replay
  self.settling = true
  let mut waited = false
  for _ in 0..<turn_rounds {
    if self.graph.pending_effects() > 0 {
      let ran = self.graph.flush()
      // What waited for the frame to start is part of its work.
      if self.framing && !self.submit_replay {
        self.effect_runs_in_frame += ran
      }
    }
    let more = match self.layer_ctl {
      Some(ctl) => ctl.settle_stage(lifecycle)
      None => false
    }
    // Step 3.2 (rule D): a cursor row waiting to be revealed scrolls now, read as it is after
    // every write so far; the rows that scroll in are built by the next round's flush.
    let moved = !self.cursors.is_empty() && self.apply_reveals()
    // Step 3.3 (rule F3): a pointer session whose node this round made unfit for input ends.
    let dropped = self.check_pointer()
    // So does a wait for a second stroke. Once a turn: one that starts over in its cancel, in a
    // layer that still takes no input, ends with the next key.
    // A new root can register a wait before its first frame. Keys and timeouts
    // still require a published layer when they actually dispatch.
    let ended = !waited && self.check_wait(published=false)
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
  if self.layer_ctl is Some(l) {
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
/// controller and the effects its builds queued until both are quiet. `false` when
/// they would not come to rest and were stopped.
fn SceneDriver::commit_layers_in_frame(self : SceneDriver) -> Bool {
  for _ in 0..<turn_rounds {
    let committed = self.layer_ctl is Some(ctl) && ctl.settle_stage(false)
    let ran = self.graph.flush()
    self.effect_runs_in_frame = self.effect_runs_in_frame + ran
    if !committed && ran == 0 {
      break
    }
  } nobreak {
    self.stop_turn()
    return false
  }
  true
}

///|
/// How far a frame has come to rest (`SceneDriver::converge`).
priv struct FrameTurn {
  /// AnchorLost callbacks the frame may still run. The rest wait for the next settle.
  mut lost : Int32
  // The rest is of one shaping pass.
  /// How often the layout readers asked for another layout.
  mut reads : Int32
  /// Placements left. Placing lays out a layer that has to fit the window, and what follows that
  /// layout can keep changing it.
  mut places : Int32
  /// Rounds left that only a layout asks for, which a handler of the last one made necessary.
  mut layouts : Int32
  /// The layout that was observed last, by `layout_runs`.
  mut seen : Int32
  /// Whether an observer had the frame laid out again.
  mut changed : Bool
}

///|
fn FrameTurn::new() -> FrameTurn {
  { lost: 8, reads: 0, places: 9, layouts: 8, seen: -1, changed: false, }
}

///|
/// Starts another shaping pass of the same frame.
fn FrameTurn::next_pass(self : FrameTurn) -> Unit {
  self.reads = 0
  self.places = 9
  self.layouts = 8
  self.seen = -1
  self.changed = false
}

///|
/// Brings all that a frame derives from the tree to rest: effects and the layer commit, layout and
/// who observes it, the lists, focus, the composition and the owner of the IME, the tooltip, and the
/// place of the layers. A step that leaves a write, a layer or a layout behind sends the frame back to
/// the first one, so the frame shows a state no step has yet to see.
///
/// Every step may run application code, which may mount another root. Nothing is kept from one step to
/// the next but `turn`, so the frame goes on with the root there is then. `false` when there is none.
fn[X : FramePoints] SceneDriver::converge(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
  points : X,
  turn : FrameTurn,
) -> Bool {
  let moved = @engine.dirty_hit | @engine.dirty_scroll | @engine.dirty_view
  for _ in 0..<turn_rounds {
    let calm = self.commit_layers_in_frame()
    guard self.has_live_root() else { return false }
    self.run_layout(shaper)
    if turn.seen != self.layout_runs &&
      self.observe_layout(shaper, points, turn) &&
      calm {
      continue
    }
    let focused = self.scene.settle_focus_scopes(self.vw, self.vh)
    self.remember_row()
    if focused && calm {
      // Focus scrolls what took it into view.
      turn.seen = -1
      continue
    }
    if (self.commit_lost_composition() || self.owes_commit()) && calm {
      continue
    }
    // The IME owner moves only once nothing before it is left to settle, so it moves once per
    // frame, to the final focus.
    let owner_moved = self.sync_ime_owner()
    guard self.layer_ctl is Some(ctl) else { return false }
    ctl.sync_tooltip()
    if (owner_moved || self.owes_commit()) && calm {
      continue
    }
    // An `on_layout` handler has changed the tree again. One that always does leaves the layout to
    // the next frame.
    if turn.layouts > 0 && self.scene.needs_layout() && calm {
      turn.layouts -= 1
      continue
    }
    guard turn.places > 0 && (self.scene.dirty_flags() & moved) != 0U else {
      break
    }
    turn.places -= 1
    let (before, _) = self.scene.layout_work()
    let (ran, left) = ctl.place(self.vw, self.vh, shaper, turn.lost)
    turn.lost = left
    let grew = self.scene.layout_work().0 != before &&
      self.layout_hook is Some(h) &&
      (h.run)(true)
    guard (ran || grew) && calm else { break }
  } nobreak {
    self.stop_turn()
  }
  self.has_live_root()
}

///|
/// Whether a step of the frame left an effect to run or a layer to commit. An observer of the layout
/// runs its effects itself, and those may have opened or closed a layer.
fn SceneDriver::owes_commit(self : SceneDriver) -> Bool {
  self.graph.pending_effects() > 0 || (self.layer_ctl is Some(ctl) && ctl.dirty)
}

///|
/// Shows a new layout to who follows it, then gives the lists the rows it has room for. Whether the
/// lists had it laid out again, which nobody has seen then.
fn[X : FramePoints] SceneDriver::observe_layout(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
  points : X,
  turn : FrameTurn,
) -> Bool {
  if points.after_layout(self, shaper) {
    turn.changed = true
  }
  while self.watch is Some(w) && w.sync_layout(turn.reads) {
    turn.reads += 1
    self.flush_and_layout(shaper)
    turn.changed = true
  }
  turn.seen = self.layout_runs
  let mut again = false
  if !self.lists.is_empty() {
    // Building a row may take a list away.
    for list in self.lists.copy() {
      if !list.owner().is_disposed() && list.converge() > 0 {
        again = true
      }
    }
    if again {
      self.flush_and_layout(shaper)
    }
    // A cursor set before the list had a height scrolls now.
    if self.apply_reveals() {
      self.flush_and_layout(shaper)
      again = true
    }
  }
  if again {
    turn.changed = true
  }
  again
}

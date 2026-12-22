///|
/// Replay of workbench windows: extended packets, AX, a scripted run of
/// answers within one frame, and several windows driven by one script.

///|
/// Takes extended packets from now on, as a window reporting `host_caps`
/// would: the sidecar is submitted and recorded with the base, and audits and
/// SVG read both. `false` when the host refuses (`enable_extended_packets`).
pub fn SignalReplay::enable_extended_packets(
  self : SignalReplay,
  host_caps : UInt32,
) -> Bool {
  self.window.ext = true
  self.window.host_caps = host_caps
  self.sig.enable_extended_packets()
}

///|
/// A copy of the sidecar of the most recent `Accepted` frame; `None` when it
/// was a base packet.
pub fn SignalReplay::last_accepted_sidecar(
  self : SignalReplay,
) -> FixedArray[Byte]? {
  self.window.accepted_sidecar.map(copy_bytes)
}

///|
/// Plans the answers to the next submits, before the frame's own: a frame
/// whose first answer is a refusal the window recovers from without input
/// (`UnsupportedFeature` with fewer capabilities left, `NeedIconRefresh`)
/// submits again in the same frame and takes the next one.
pub fn SignalReplay::plan_submits(
  self : SignalReplay,
  answers : Array[@engine.ScriptSubmitSpec],
) -> Unit {
  self.window.plan.append(answers)
}

///|
/// Submits answered so far, every frame and resubmit counted.
pub fn SignalReplay::submits(self : SignalReplay) -> Int32 {
  self.window.submits
}

///|
/// The script clock: the time of the frame being replayed, which the window
/// reports as its `now_ns` and the driver runs springs on.
pub fn SignalReplay::now_ns(self : SignalReplay) -> UInt64 {
  self.window.now
}

///|
/// Publishes AX from now on, as an assistive client would ask for it.
pub fn SignalReplay::enable_ax(self : SignalReplay) -> Unit {
  self.window.ax = true
}

///|
/// The AX packets published, oldest first.
pub fn SignalReplay::ax_packets(self : SignalReplay) -> Array[FixedArray[Byte]] {
  self.window.ax_packets.map(copy_bytes)
}

///|
/// IME compositions the host told the window to discard.
pub fn SignalReplay::discard_ime_count(self : SignalReplay) -> Int32 {
  self.window.ime_discards
}

///|
/// Every caret rect the host synced to the window's IME, oldest first.
pub fn SignalReplay::ime_geometry(self : SignalReplay) -> Array[@nb.Rect] {
  self.window.ime_geometry.copy()
}

///|
/// The session of the last IME model sync; 0 when that sync deactivated it.
pub fn SignalReplay::last_ime_session(self : SignalReplay) -> UInt32 {
  self.window.ime_session
}

///|
pub fn SignalReplay::window_id(self : SignalReplay) -> UInt32 {
  self.window.wid
}

///|
fn event_window(ev : @engine.HostEvent) -> UInt32 {
  match ev {
    Pointer(w, _, _, _, _, _, _, _) => w
    Scroll(w, _, _, _, _, _, _, _, _, _) => w
    Key(w, _, _, _, _, _, _, _, _, _, _) => w
    Signal(w, _, _) => w
  }
}

///|
/// One frame for one window of a group: the events addressed to it, then
/// one step. Ops belong to the first window.
fn SignalReplay::run_window_frame(
  self : SignalReplay,
  frame : @engine.ScriptFrame,
  events : Array[@engine.HostEvent],
  fi : Int32,
  ops : Bool,
) -> @engine.SubmitResult? raise ScriptReplayError {
  if ops {
    for op in frame.ops {
      self.apply_op(op, fi)
    }
  }
  self.window.now = frame.now_ns
  self.dispatch_events(events)
  self.step_frame(frame, fi, check_consumed=false)
}

///|
/// Several windows replayed from one script: each frame's events go to the
/// window their id names (events for no window are dropped), ops to the
/// first window, and every window steps once, in order, answered with the
/// frame's submit.
pub struct SignalReplayGroup {
  priv windows : Array[SignalReplay]
}

///|
pub fn SignalReplayGroup::new(
  windows : Array[SignalReplay],
) -> SignalReplayGroup {
  { windows: windows.copy(), }
}

///|
pub fn SignalReplayGroup::window(
  self : SignalReplayGroup,
  window_id : UInt32,
) -> SignalReplay? {
  for w in self.windows {
    if w.window_id() == window_id {
      return Some(w)
    }
  }
  None
}

///|
/// One frame for every window; the results in window order.
pub fn SignalReplayGroup::run_frame(
  self : SignalReplayGroup,
  frame : @engine.ScriptFrame,
  fi : Int32,
) -> Array[@engine.SubmitResult?] raise ScriptReplayError {
  let events = @engine.decode_event_ring(frame.ring_bytes) catch {
    err => raise DecodeFailed(fi, err)
  }
  let out = []
  for i, w in self.windows {
    let mine = events.filter(ev => event_window(ev) == w.window_id())
    out.push(w.run_window_frame(frame, mine, fi, i == 0))
  }
  // The frame's answer is owed by the group: one window drawing consumes it.
  if !(frame.submit is Accepted) && out.iter().all(r => r is None) {
    raise UnconsumedSubmitSpec(fi, frame.submit)
  }
  out
}

///|
/// Replays `source` across the group; per frame, the results in window order.
pub fn replay_script_group(
  group : SignalReplayGroup,
  source : String,
) -> Array[Array[@engine.SubmitResult?]] raise ScriptReplayError {
  let frames = @engine.compile_script(source) catch {
    err => raise ParseFailed(err)
  }
  let results = []
  for fi, frame in frames {
    results.push(group.run_frame(frame, fi))
  }
  results
}

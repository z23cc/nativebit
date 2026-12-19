///|
/// Deterministic `--script` replay on Signal, the counterpart of the Elm
/// `@element.replay_script`. Each `ScriptFrame` is exactly one
/// `SignalHost::step` with no hidden retry; its decoded event ring goes through
/// `SignalHost::process` first. `PacketFailed` carries the step's error code:
/// a refused flush, a failed mount, or `-2` when the frame could not be encoded.
#derive(Eq, Debug)
pub suberror ScriptReplayError {
  ParseFailed(@engine.ScriptParseError)
  DecodeFailed(Int32, @engine.EventDecodeError)
  PacketFailed(Int32, Int32)
  UnconsumedSubmitSpec(Int32, @engine.ScriptSubmitSpec)
  StreamBackpressured(Int32, UInt32)
  MissingReplaceMapper(Int32, UInt32)
}

///|
/// A `SignalHost` driven by a script instead of a window.
pub struct SignalReplay {
  priv sig : @signal_host.SignalHost
  priv window : ReplayWindow
  priv driver : @signal.SceneDriver
  /// Script streams are addressed by sid through `FrameWork::stream`.
  priv work : @signal_work.FrameWork?
  /// Added to every script IME session: scripts number sessions as Elm
  /// does, from 0, and the driver starts from its own first session.
  priv session_offset : UInt32
  /// The script's window is hidden; nothing is submitted until it is shown.
  priv mut occluded : Bool
}

///|
/// Wraps a loaded host; the first frame mounts it. An app with its own
/// `FrameWork` passes it as `work`, otherwise one is installed for `scroll`.
pub fn SignalReplay::new(
  host : @runtime_abi.RuntimeHost,
  shaper : @engine.DeterministicMetricsShaper,
  width_pt~ : Float = 900.0,
  height_pt~ : Float = 600.0,
  scale~ : Float = 1.0,
  work? : @signal_work.FrameWork,
) -> SignalReplay {
  let window : ReplayWindow = {
    shaper,
    clipboard: "",
    now: 0UL,
    spec: Accepted,
    accepted: None,
  }
  let sig = @signal_host.SignalHost::new(
    host,
    window,
    width_pt~,
    height_pt~,
    scale~,
  )
  let driver = host.driver()
  let work = match work {
    Some(w) => Some(w)
    None => @signal_work.FrameWork::install(driver)
  }
  {
    sig,
    window,
    driver,
    work,
    session_offset: driver.ime_session(),
    occluded: false,
  }
}

///|
pub fn SignalReplay::signal_host(
  self : SignalReplay,
) -> @signal_host.SignalHost {
  self.sig
}

///|
/// The in-memory clipboard `paste` fills and copies write.
pub fn SignalReplay::clipboard(self : SignalReplay) -> String {
  self.window.clipboard
}

///|
/// A copy of the packet of the most recent `Accepted` frame.
pub fn SignalReplay::last_accepted_packet(
  self : SignalReplay,
) -> FixedArray[Byte]? {
  self.window.accepted.map(copy_bytes)
}

///|
/// The physical checks against the last `Accepted` packet and the current
/// scene, plus Elm's check that the IME owner has not escaped into an inert or
/// exiting layer. Signal frames carry no sidecar, so this is `audit_scene`.
pub fn SignalReplay::audit_last_accepted(
  self : SignalReplay,
) -> @engine.AuditReport {
  match self.window.accepted {
    Some(pkt) =>
      audit_ime_owner(
        @engine.audit_scene(self.driver.scene(), pkt),
        self.driver.scene(),
        self.driver.ime_owner_id(),
      )
    None => @engine.AuditReport::no_accepted_frame()
  }
}

///|
/// Mirrors `element` `Runtime::audit_last_accepted`.
fn audit_ime_owner(
  rep : @engine.AuditReport,
  scene : @engine.Scene,
  owner : @engine.StableId?,
) -> @engine.AuditReport {
  match owner {
    Some(id) if !rep.stale &&
      scene.has_layer_stack() &&
      id.is_present() &&
      !scene.is_node_interactive_in_stack(id) => {
      let issues = rep.issues.copy()
      issues.push({
        check: OverlayPenetration,
        severity: Hard,
        node: Some(id),
        detail: "active IME owner escaped into inert or exiting overlay layer",
      })
      { ..rep, overlay_status: Hard, issues, }
    }
    _ => rep
  }
}

///|
pub fn SignalReplay::last_accepted_svg(
  self : SignalReplay,
) -> String? raise @engine.PacketDecodeError {
  match self.window.accepted {
    Some(pkt) => Some(@engine.nbfp_to_svg(pkt))
    None => None
  }
}

///|
fn SignalReplay::apply_op(
  self : SignalReplay,
  op : @engine.ScriptOp,
  fi : Int32,
) -> Unit raise ScriptReplayError {
  match op {
    Paste(text) => self.window.clipboard = text
    // As Elm's request by key: both coordinates after layout, and the frame
    // is drawn even if the offset does not move. A missing target is ignored.
    ScrollTo(key, x, y) =>
      if key != 0UL && self.work is Some(work) {
        work.scroll_to(self.driver.root_scope(), key, y, _ => (), x~) |> ignore
        self.driver
        .scene()
        .mark_dirty(@engine.dirty_scroll | @engine.dirty_paint)
      }
    // Script sequences are zero-based like Elm's; bindings take them one-based.
    StreamReplace(sid, epoch, seq, payload) =>
      match self.stream(sid) {
        Some(Replace(stream)) =>
          stream.post(epoch, seq + 1UL, payload) |> ignore
        _ => raise MissingReplaceMapper(fi, sid)
      }
    StreamAppend(sid, epoch, seq, payload) =>
      match self.stream(sid) {
        Some(Append(stream)) =>
          match stream.post(epoch, seq + 1UL, payload) {
            Backpressured => raise StreamBackpressured(fi, sid)
            _ => ()
          }
        _ => ()
      }
    StreamCancel(sid, epoch) =>
      match self.stream(sid) {
        Some(Append(stream)) => stream.cancel(epoch)
        Some(Replace(stream)) => stream.cancel(epoch)
        None => ()
      }
  }
}

///|
fn SignalReplay::stream(
  self : SignalReplay,
  sid : UInt32,
) -> @signal_work.StreamBinding? {
  match self.work {
    Some(work) => work.stream(sid)
    None => None
  }
}

///|
/// Interpret each script key against the owner left by earlier events in
/// this frame. Only process the final segment as a batch so commands flush
/// exactly once, even if every key was stale.
fn SignalReplay::dispatch_events(
  self : SignalReplay,
  events : Array[@engine.HostEvent],
) -> Unit {
  let pending = []
  for ev in events {
    match ev {
      Key(
        w,
        ts,
        code,
        mods,
        phase,
        composing,
        synthetic,
        session,
        seq,
        chars,
        interps,
      ) => {
        if !pending.is_empty() {
          self.sig.handle_events(pending)
          pending.clear()
        }
        let current = self.driver.ime_session()
        if session != 0U && session != current - self.session_offset {
          continue
        }
        // Script session zero means unstamped. IME operations still need a
        // concrete owner at the native driver boundary.
        let stamp = if session == 0U && interps.is_empty() {
          0U
        } else {
          current
        }
        pending.push(
          Key(
            w, ts, code, mods, phase, composing, synthetic, stamp, seq, chars, interps,
          ),
        )
      }
      _ => {
        match ev {
          Signal(_, _, WindowOccluded) => self.occluded = true
          Signal(_, _, WindowExposed) => self.occluded = false
          _ => ()
        }
        pending.push(ev)
      }
    }
  }
  self.sig.process({ items: [Events(1U, pending)], max_barrier_serial: 0UL, })
  |> ignore
}

///|
/// Runs one frame: its out-of-band ops, its events through
/// `SignalHost::process`, then one `step`. `fi` labels errors. While the
/// window is occluded, or halted after `UnsupportedFeature`, the step does
/// its work but submits nothing.
pub fn SignalReplay::run_frame(
  self : SignalReplay,
  frame : @engine.ScriptFrame,
  fi : Int32,
) -> @engine.SubmitResult? raise ScriptReplayError {
  for op in frame.ops {
    self.apply_op(op, fi)
  }
  let events = @engine.decode_event_ring(frame.ring_bytes) catch {
    err => raise DecodeFailed(fi, err)
  }
  self.window.now = frame.now_ns
  self.dispatch_events(events)
  self.window.spec = frame.submit
  let present = !self.occluded
  let report = self.sig.step_report(self.window.shaper, present~)
  if !present {
    // As Elm, a frame that submits nothing still delivers commands and
    // streams, skips frame tasks, and brings its view up to date.
    if self.work is Some(work) {
      @signal.FrameWorkPort::before_frame(
        work,
        frame.now_ns / 1_000_000UL,
        true,
      )
      |> ignore
    }
    self.driver.graph().flush() |> ignore
  }
  if report.error != 0 {
    raise PacketFailed(fi, report.error)
  }
  let submitted = report.submitted
  if submitted is None && !(frame.submit is Accepted) {
    raise UnconsumedSubmitSpec(fi, frame.submit)
  }
  match (submitted, frame.submit) {
    (Some(_), NeedFull(w_px, h_px, sc)) => {
      let scale : Float = if sc > 0.0 { sc } else { 1.0 }
      self.sig.handle_events([
        Signal(1U, frame.now_ns, ViewportChanged(w_px, h_px, scale)),
      ])
    }
    _ => ()
  }
  submitted
}

///|
pub fn replay_script(
  replay : SignalReplay,
  source : String,
) -> Array[@engine.SubmitResult?] raise ScriptReplayError {
  let frames = @engine.compile_script(source) catch {
    err => raise ParseFailed(err)
  }
  let results : Array[@engine.SubmitResult?] = []
  for fi, frame in frames {
    results.push(replay.run_frame(frame, fi))
  }
  results
}

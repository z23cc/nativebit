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
}

///|
/// Wraps a loaded host; the first frame mounts it. An app with its own
/// `FrameWork` passes it as `work`, otherwise one is installed for `scroll`.
/// `window_id` is the window this replay plays in a `SignalReplayGroup`.
pub fn SignalReplay::new(
  host : @runtime_abi.RuntimeHost,
  shaper : @engine.DeterministicMetricsShaper,
  width_pt~ : Float = 900.0,
  height_pt~ : Float = 600.0,
  scale~ : Float = 1.0,
  work? : @signal_work.FrameWork,
  window_id~ : UInt32 = 0U,
) -> SignalReplay {
  let window = ReplayWindow::new(shaper, window_id)
  let driver = host.driver()
  // Scripts number IME sessions as Elm does, from 0; the driver starts from
  // its own first session.
  let sig = @signal_host.SignalHost::new(
    host,
    window,
    width_pt~,
    height_pt~,
    scale~,
    keys=Script(driver.ime_session()),
  )
  let work = match work {
    Some(w) => Some(w)
    None => @signal_work.FrameWork::install(driver)
  }
  { sig, window, driver, work, }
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
/// exiting layer. A frame accepted with a sidecar is audited with it
/// (`audit_scene_ext`, against the host capabilities extended packets were
/// enabled with).
pub fn SignalReplay::audit_last_accepted(
  self : SignalReplay,
) -> @engine.AuditReport {
  let scene = self.driver.scene()
  // An extended window is audited with its sidecar, empty for a base packet:
  // the extended checks (indexed list heights) read the scene, not the bytes.
  let ext = self.window.ext || self.driver.frame_ext_hook() is Some(_)
  match (self.window.accepted, self.window.accepted_sidecar) {
    (Some(pkt), Some(sidecar)) =>
      audit_ime_owner(
        @engine.audit_scene_ext(scene, pkt, sidecar, self.window.host_caps),
        scene,
        self.driver.ime_owner_id(),
      )
    (Some(pkt), None) if ext =>
      audit_ime_owner(
        @engine.audit_scene_ext(
          scene,
          pkt,
          FixedArray::make(0, b'\x00'),
          self.window.host_caps,
        ),
        scene,
        self.driver.ime_owner_id(),
      )
    (Some(pkt), None) =>
      audit_ime_owner(
        @engine.audit_scene(scene, pkt),
        scene,
        self.driver.ime_owner_id(),
      )
    (None, _) => @engine.AuditReport::no_accepted_frame()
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
/// The last `Accepted` frame as SVG, its sidecar drawn when it had one.
pub fn SignalReplay::last_accepted_svg(
  self : SignalReplay,
) -> String? raise @engine.PacketDecodeError {
  match (self.window.accepted, self.window.accepted_sidecar) {
    (Some(pkt), Some(sidecar)) =>
      Some(
        @engine.nbfp_to_svg_ext(pkt, sidecar, self.window.host_caps) catch {
          _ => @engine.nbfp_to_svg(pkt)
        },
      )
    (Some(pkt), None) => Some(@engine.nbfp_to_svg(pkt))
    (None, _) => None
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
/// Feeds the frame's events as one batch, so commands flush exactly once. The
/// driver reads each script key's session when the key runs, in input order
/// (`KeySource::Script`).
fn SignalReplay::dispatch_events(
  self : SignalReplay,
  events : Array[@engine.HostEvent],
) -> Unit {
  self.sig.process({ items: [Events(1U, events)], max_barrier_serial: 0UL, })
  |> ignore
}

///|
/// Runs one frame: its out-of-band ops, its events through
/// `SignalHost::process`, then one `step`. `fi` labels errors. The step is the
/// desktop host's: while the window is occluded it submits nothing, and after
/// `UnsupportedFeature` it submits only once something changed.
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
  self.step_frame(frame, fi)
}

///|
/// The step of a frame, after its ops and events: one submit, and in the same
/// frame the resubmits a recoverable refusal owes; then, with
/// `check_consumed`, the frame's own answer is checked as consumed, and a
/// `NeedFull` taken applies its viewport. A group checks consumption across
/// its windows instead.
fn SignalReplay::step_frame(
  self : SignalReplay,
  frame : @engine.ScriptFrame,
  fi : Int32,
  check_consumed~ : Bool = true,
) -> @engine.SubmitResult? raise ScriptReplayError {
  self.window.spec = frame.submit
  self.window.last_spec = None
  let mut report = self.sig.step_report(self.window.shaper)
  if report.error != 0 {
    raise PacketFailed(fi, report.error)
  }
  // A refusal the window recovers from without input (an extension that
  // narrowed its packet, a refreshed icon cache) resubmits in the same
  // frame, at most three submits, each answered by the next planned answer
  // or else the frame's own.
  let mut steps = 1
  while steps < 3 &&
        self.driver.frame_ext_hook() is Some(_) &&
        report.submitted is Some(UnsupportedFeature | NeedIconRefresh) &&
        self.sig.needs_frame() {
    report = self.sig.step_report(self.window.shaper)
    if report.error != 0 {
      raise PacketFailed(fi, report.error)
    }
    steps = steps + 1
  }
  let submitted = report.submitted
  if check_consumed && submitted is None && !(frame.submit is Accepted) {
    raise UnconsumedSubmitSpec(fi, frame.submit)
  }
  match self.window.last_spec {
    Some(NeedFull(w_px, h_px, sc)) => {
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

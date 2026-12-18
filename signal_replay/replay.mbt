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
priv enum ReplayStream {
  Append(@signal_work.AppendStream)
  Replace(@signal_work.ReplaceStream)
}

///|
/// A `SignalHost` driven by a script instead of a window.
pub struct SignalReplay {
  priv sig : @signal_host.SignalHost
  priv window : ReplayWindow
  priv driver : @signal.SceneDriver
  priv work : @signal_work.FrameWork?
  priv streams : Map[UInt32, ReplayStream]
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
    submitted: None,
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
  { sig, window, driver, work, streams: {}, }
}

///|
pub fn SignalReplay::signal_host(
  self : SignalReplay,
) -> @signal_host.SignalHost {
  self.sig
}

///|
/// The script's stream `sid` feeds `stream`. Script sequences are zero-based
/// like Elm's; the binding receives them one-based.
pub fn SignalReplay::bind_append(
  self : SignalReplay,
  sid : UInt32,
  stream : @signal_work.AppendStream,
) -> Unit {
  self.streams[sid] = Append(stream)
}

///|
pub fn SignalReplay::bind_replace(
  self : SignalReplay,
  sid : UInt32,
  stream : @signal_work.ReplaceStream,
) -> Unit {
  self.streams[sid] = Replace(stream)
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
/// scene. Signal frames carry no sidecar, so this is `audit_scene`.
pub fn SignalReplay::audit_last_accepted(
  self : SignalReplay,
) -> @engine.AuditReport {
  match self.window.accepted {
    Some(pkt) => @engine.audit_scene(self.driver.scene(), pkt)
    None => @engine.AuditReport::no_accepted_frame()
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
    // `FrameWork::scroll_to` keeps the horizontal offset; a missing target is
    // reported to nobody, as Elm ignores it.
    ScrollTo(key, _, y) =>
      if self.work is Some(work) {
        work.scroll_to(self.driver.root_scope(), key, y, _ => ()) |> ignore
      }
    StreamReplace(sid, epoch, seq, payload) =>
      match self.streams.get(sid) {
        Some(Replace(stream)) =>
          stream.post(epoch, seq + 1UL, payload) |> ignore
        _ => raise MissingReplaceMapper(fi, sid)
      }
    StreamAppend(sid, epoch, seq, payload) =>
      if self.streams.get(sid) is Some(Append(stream)) &&
        stream.post(epoch, seq + 1UL, payload) is Backpressured {
        raise StreamBackpressured(fi, sid)
      }
    StreamCancel(sid, epoch) =>
      match self.streams.get(sid) {
        Some(Append(stream)) => stream.cancel(epoch)
        Some(Replace(stream)) => stream.cancel(epoch)
        None => ()
      }
  }
}

///|
/// Runs one frame: its out-of-band ops, its events through
/// `SignalHost::process`, then one `step`. `fi` labels errors.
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
  self.sig.process({ items: [Events(1U, events)], max_barrier_serial: 0UL, })
  |> ignore
  self.window.spec = frame.submit
  self.window.submitted = None
  let code = self.sig.step(self.window.shaper)
  let submitted = self.window.submitted
  let failed = match code {
    0 | 1 | 2 => false
    -2 => submitted is None && self.driver.staged_packet() is None
    _ => true
  }
  if failed {
    raise PacketFailed(fi, code)
  }
  if submitted is None && !(frame.submit is Accepted) {
    raise UnconsumedSubmitSpec(fi, frame.submit)
  }
  if submitted is Some(_) && frame.submit is NeedFull(w_px, h_px, sc) {
    let scale : Float = if sc > 0.0 { sc } else { 1.0 }
    self.sig.handle_events([
      Signal(1U, frame.now_ns, ViewportChanged(w_px, h_px, scale)),
    ])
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

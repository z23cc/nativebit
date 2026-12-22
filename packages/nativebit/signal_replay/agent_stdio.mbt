///|
/// Cursor for the line-oriented `--agent-stdio` protocol.
pub struct AgentCursor {
  priv parser : @engine.ScriptParser
  priv mut executed_frames : Int32
  priv mut trace : (SignalReplay, @signal.InputTrace)?
}

///|
pub fn AgentCursor::new() -> AgentCursor {
  { parser: @engine.ScriptParser::new(), executed_frames: 0, trace: None, }
}

///|
pub fn AgentCursor::has_open_frame(self : AgentCursor) -> Bool {
  self.parser.has_open_frame()
}

///|
pub fn AgentCursor::executed_frames(self : AgentCursor) -> Int32 {
  self.executed_frames
}

///|
fn write_hex_u32_min(v : UInt32, buf : StringBuilder) -> Unit {
  let digits = "0123456789abcdef"
  let mut started = false
  for shift = 28; shift >= 0; shift = shift - 4 {
    let d = ((v >> shift) & 0xFU).reinterpret_as_int()
    if d != 0 || started || shift == 0 {
      started = true
      buf.write_char(Int32::unsafe_to_char(digits.code_unit_at(d).to_int()))
    }
  }
}

///|
fn escape_agent_single_line(s : String) -> String {
  let buf = StringBuilder()
  for ch in s {
    let cp = ch.to_int()
    match ch {
      '\\' => buf.write_string("\\\\")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ =>
        if cp <= 0x1F ||
          cp == 0x7F ||
          cp == 0x85 ||
          cp == 0x2028 ||
          cp == 0x2029 {
          buf.write_string("\\u{")
          write_hex_u32_min(cp.reinterpret_as_uint(), buf)
          buf.write_char('}')
        } else {
          buf.write_char(ch)
        }
    }
  }
  buf.to_string()
}

///|
fn split_agent_words(line : String) -> Array[String] {
  let out : Array[String] = []
  let len = line.length()
  let mut i = 0
  while i < len {
    while i < len {
      let c = line.code_unit_at(i).to_int()
      if c == 32 || c == 9 {
        i = i + 1
      } else {
        break
      }
    }
    if i >= len || line.code_unit_at(i).to_int() == 35 {
      // '#' starts line comment
      break
    }
    let start = i
    while i < len {
      let c = line.code_unit_at(i).to_int()
      if c == 32 || c == 9 || c == 35 {
        break
      }
      i = i + 1
    }
    out.push(line.unsafe_substring(start~, end=i))
  }
  out
}

///|
fn submit_result_tag(res : @engine.SubmitResult?) -> String {
  match res {
    None => "idle"
    Some(Accepted) => "accepted"
    Some(Retry) => "retry"
    Some(NeedFull) => "need_full"
    Some(NeedReshape) => "need_reshape"
    Some(UnsupportedFeature) => "unsupported_feature"
    Some(NeedIconRefresh) => "need_icon_refresh"
  }
}

///|
fn describe_parse_error(err : @engine.ScriptParseError) -> String {
  match err {
    CarriageReturnNotAllowed(ln) => "cr_not_allowed(line=\{ln})"
    MissingFrameHeader(ln) => "missing_frame_header(line=\{ln})"
    UnknownCommand(ln, cmd) => "unknown_command(line=\{ln},cmd=\{cmd})"
    InvalidSyntax(ln, msg) => "invalid_syntax(line=\{ln},msg=\{msg})"
    DuplicateField(ln, f) => "duplicate_field(line=\{ln},field=\{f})"
    DuplicatePasteInFrame(ln) => "duplicate_paste(line=\{ln})"
    OutOfBandAfterInRing(ln) => "oob_after_in_ring(line=\{ln})"
    NonMonotonicTimestamp(ln) => "non_monotonic_ts(line=\{ln})"
    RingEncodeFailed(ln, _) => "ring_encode_failed(line=\{ln})"
  }
}

///|
fn describe_replay_error(err : ScriptReplayError) -> String {
  match err {
    ParseFailed(pe) => describe_parse_error(pe)
    DecodeFailed(fi, _) => "decode_failed(frame=\{fi})"
    PacketFailed(fi, _) => "packet_failed(frame=\{fi})"
    UnconsumedSubmitSpec(fi, _) => "unconsumed_submit_spec(frame=\{fi})"
    StreamBackpressured(fi, sid) =>
      "stream_backpressured(frame=\{fi},sid=\{sid})"
    MissingReplaceMapper(fi, sid) =>
      "missing_replace_mapper(frame=\{fi},sid=\{sid})"
  }
}

///|
fn run_cursor_frame(
  replay : SignalReplay,
  cursor : AgentCursor,
  frame : @engine.ScriptFrame,
) -> Result[String, String] {
  let fi = cursor.executed_frames
  let res = replay.run_frame(frame, fi) catch {
    err =>
      return Err(
        "replay_error: " + escape_agent_single_line(describe_replay_error(err)),
      )
  }
  cursor.executed_frames = fi + 1
  Ok("frame=\{fi} result=\{submit_result_tag(res)}")
}

///|
fn flush_cursor_frame(
  replay : SignalReplay,
  cursor : AgentCursor,
) -> Result[String?, String] {
  let flushed = cursor.parser.flush() catch {
    err =>
      return Err(
        "parse_error: " + escape_agent_single_line(describe_parse_error(err)),
      )
  }
  match flushed {
    None => Ok(None)
    Some(frame) =>
      run_cursor_frame(replay, cursor, frame).map(info => Some(info))
  }
}

///|
fn pick_coordinate(token : String) -> Float? {
  if token.contains("_") {
    return None
  }
  let value = @string.parse_double(token) catch { _ => return None }
  let point = Float::from_double(value)
  if point.is_nan() || point.is_inf() {
    None
  } else {
    Some(point)
  }
}

///|
fn query_inspector(replay : SignalReplay, pick : (Float, Float)?) -> String {
  guard replay.window.accepted is Some(packet) else {
    return "err no_accepted_frame"
  }
  let scene = replay.driver.scene()
  if replay.window.last_refused ||
    replay.driver.graph().pending_effects() > 0 ||
    scene.is_stale_since_accept() {
    return "err stale_scene"
  }
  let sidecar = match replay.window.accepted_sidecar {
    Some(bytes) => bytes
    None => FixedArray::make(0, b'\x00')
  }
  let snap = scene.capture_inspector_snapshot(
    packet,
    sidecar,
    replay.window.host_caps,
  )
  let prefix = "ok frame=\{snap.accepted_frame_id}"
  guard pick is Some((x, y)) else {
    return prefix +
      " nodes=\{snap.node_count} hits=\{snap.hit_count} layers=\{snap.layer_count}" +
      " springs=\{snap.active_spring_count} hard=\{snap.audit_hard_count} warn=\{snap.audit_warn_count}"
  }
  let id = snap.pick_node_at(x, y)
  if id.is_present() {
    for node in snap.nodes {
      if node.id == id {
        let r = node.presented_rect
        return prefix +
          " pick=\{id.idx}:\{id.gen} key=\{node.key} rect=\{r.x},\{r.y},\{r.w},\{r.h}"
      }
    }
  }
  prefix + " pick=none"
}

///|
fn control_trace(
  replay : SignalReplay,
  cursor : AgentCursor,
  words : Array[String],
) -> String {
  match words {
    [_, "on"] => {
      if cursor.trace is None {
        let trace = @signal.InputTrace::new(replay.driver, capacity=64)
        guard trace.attach() else { return "err trace_busy" }
        cursor.trace = Some((replay, trace))
      }
      "ok trace=on"
    }
    [_, "off"] => {
      if cursor.trace is Some((_, trace)) {
        trace.detach()
        cursor.trace = None
      }
      "ok trace=off"
    }
    [_, "clear"] => {
      if cursor.trace is Some((_, trace)) {
        trace.clear()
      }
      "ok trace=cleared"
    }
    _ => "err trace_requires_on_off_or_clear"
  }
}

///|
fn query_trace(cursor : AgentCursor) -> String {
  guard cursor.trace is Some((_, trace)) && trace.is_attached() else {
    return "ok trace=off events=0"
  }
  let events = trace.events()
  let buf = StringBuilder()
  buf.write_string("ok trace=on events=\{events.length()}")
  for event in events {
    let target = match event.target {
      Some(id) => "\{id.idx}:\{id.gen}"
      None => "none"
    }
    let key = match event.key {
      Some(k) => k.to_string()
      None => "none"
    }
    buf.write_string(
      " seq=\{event.seq} kind=\{event.kind.name()} frame=\{event.accepted_frame} target=\{target} key=\{key}",
    )
  }
  buf.to_string()
}

///|
/// Valid queries flush the open frame first. Trace controls take effect
/// immediately without running any pending input.
pub fn eval_agent_line(
  replay : SignalReplay,
  cursor : AgentCursor,
  line : String,
) -> String {
  for i = 0; i < line.length(); i = i + 1 {
    let cu = line.code_unit_at(i).to_int()
    if cu == 13 || cu == 10 {
      return "err embedded_cr_or_lf"
    }
  }
  let words = split_agent_words(line)
  if words.is_empty() {
    return "ok"
  }
  let verb = words[0]
  if cursor.trace is Some((owner, trace)) {
    if !trace.is_attached() {
      cursor.trace = None
    } else if !physical_equal(owner, replay) {
      return "err trace_replay_mismatch"
    }
  }
  if verb == "trace" {
    return control_trace(replay, cursor, words)
  }
  if verb == "commit" || verb == "flush" {
    if words.length() != 1 {
      return "err unexpected_trailing_token"
    }
    match flush_cursor_frame(replay, cursor) {
      Ok(Some(info)) => return "ok " + info
      Ok(None) => return "ok idle"
      Err(msg) => return "err " + msg
    }
  }
  if verb == "query" {
    let pick = match words {
      [_, "pick", x, y] =>
        match (pick_coordinate(x), pick_coordinate(y)) {
          (Some(px), Some(py)) => Some((px, py))
          _ => return "err invalid_pick_coordinate"
        }
      [_, "pick", ..] => return "err pick_requires_two_coordinates"
      [_, "dump" | "audit" | "svg" | "inspector" | "trace"] => None
      [_, target] =>
        return "err unknown_query: " + escape_agent_single_line(target)
      _ => return "err query_requires_one_target"
    }
    match flush_cursor_frame(replay, cursor) {
      Ok(_) => ()
      Err(msg) => return "err " + msg
    }
    match words[1] {
      "trace" => return query_trace(cursor)
      "inspector" | "pick" => return query_inspector(replay, pick)
      "dump" =>
        match replay.window.accepted {
          None => return "err no_accepted_frame"
          Some(_) => {
            let scene = replay.driver.scene()
            if scene.is_stale_since_accept() {
              return "err stale_scene"
            } else {
              return "ok " + escape_agent_single_line(scene.dump_tree())
            }
          }
        }
      "audit" => {
        let rep = replay.audit_last_accepted()
        return "ok " + escape_agent_single_line(rep.format_summary())
      }
      "svg" => {
        let svg_opt = replay.last_accepted_svg() catch {
          err =>
            return "err svg_decode_error: " +
              escape_agent_single_line(err.describe())
        }
        match svg_opt {
          Some(svg) => return "ok " + escape_agent_single_line(svg)
          None => return "err no_accepted_frame"
        }
      }
      _ => return "err unknown_query"
    }
  }
  let maybe_prev = cursor.parser.feed_line(line) catch {
    err =>
      return "err parse_error: " +
        escape_agent_single_line(describe_parse_error(err))
  }
  match maybe_prev {
    None => "ok"
    Some(prev_frame) =>
      match run_cursor_frame(replay, cursor, prev_frame) {
        Ok(info) => "ok " + info
        Err(msg) => "err " + msg
      }
  }
}

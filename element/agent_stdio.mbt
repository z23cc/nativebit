///|
/// Pure-data stateful cursor for interactive line-oriented `--agent-stdio` evaluation
/// (`docs/phase2-batch2-spec.md` §1.4). Zero closures, zero `@async`, zero OS stdin.
pub struct AgentCursor {
  priv parser : @engine.ScriptParser
  priv mut executed_frames : Int32
}

///|
pub fn AgentCursor::new() -> AgentCursor {
  { parser: @engine.ScriptParser::new(), executed_frames: 0, }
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
fn[State, Msg, H : HostOutboundPort, C : ClipboardPort] flush_cursor_frame(
  rt : Runtime[State, Msg],
  cursor : AgentCursor,
  shaper : @engine.DeterministicMetricsShaper,
  host : H,
  clipboard : C,
  replace_mapper : ((UInt32, String) -> Msg?)?,
) -> Result[String?, String] {
  let flushed = cursor.parser.flush() catch {
    err =>
      return Err(
        "parse_error: " + escape_agent_single_line(describe_parse_error(err)),
      )
  }
  match flushed {
    None => Ok(None)
    Some(frame) => {
      let fi = cursor.executed_frames
      let res = replay_single_frame(
        rt, frame, fi, shaper, host, clipboard, replace_mapper,
      ) catch {
        err =>
          return Err(
            "replay_error: " +
            escape_agent_single_line(describe_replay_error(err)),
          )
      }
      cursor.executed_frames = fi + 1
      Ok(Some("frame=\{fi} result=\{submit_result_tag(res)}"))
    }
  }
}

///|
/// Evaluate a single `--agent-stdio` line against `rt` and `cursor` across all 4 MoonBit targets.
/// - Reuses `compile_script` grammar & framing via `@engine.ScriptParser` (multi-line batching,
///   `OutOfBandAfterInRing`, `DuplicatePasteInFrame`, monotonic timestamps).
/// - Supports `commit` / `flush` to execute a pending open frame explicitly.
/// - Supports `query dump`, `query audit`, and `query svg` (flushes any open frame first, then
///   reads the last `Accepted` state/packet).
/// - Always returns a strictly single-line `ok ...` or `err ...` response.
pub fn[State, Msg, H : HostOutboundPort, C : ClipboardPort] eval_agent_line(
  rt : Runtime[State, Msg],
  cursor : AgentCursor,
  line : String,
  shaper : @engine.DeterministicMetricsShaper,
  host : H,
  clipboard : C,
  replace_mapper? : (UInt32, String) -> Msg?,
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
  if verb == "commit" || verb == "flush" {
    if words.length() != 1 {
      return "err unexpected_trailing_token"
    }
    match
      flush_cursor_frame(rt, cursor, shaper, host, clipboard, replace_mapper) {
      Ok(Some(info)) => return "ok " + info
      Ok(None) => return "ok idle"
      Err(msg) => return "err " + msg
    }
  }
  if verb == "query" {
    if words.length() != 2 {
      return "err query_requires_one_target"
    }
    let target = words[1]
    if target != "dump" && target != "audit" && target != "svg" {
      return "err unknown_query: " + escape_agent_single_line(target)
    }
    match
      flush_cursor_frame(rt, cursor, shaper, host, clipboard, replace_mapper) {
      Ok(_) => ()
      Err(msg) => return "err " + msg
    }
    match target {
      "dump" =>
        match rt.last_accepted_packet() {
          None => return "err no_accepted_frame"
          Some(_) =>
            if rt.scene().is_stale_since_accept() {
              return "err stale_scene"
            } else {
              return "ok " + escape_agent_single_line(rt.scene().dump_tree())
            }
        }
      "audit" => {
        let rep = rt.audit_last_accepted()
        return "ok " + escape_agent_single_line(rep.format_summary())
      }
      "svg" => {
        let svg_opt = rt.last_accepted_svg() catch {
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
    Some(prev_frame) => {
      let fi = cursor.executed_frames
      let res = replay_single_frame(
        rt, prev_frame, fi, shaper, host, clipboard, replace_mapper,
      ) catch {
        err =>
          return "err replay_error: " +
            escape_agent_single_line(describe_replay_error(err))
      }
      cursor.executed_frames = fi + 1
      "ok frame=\{fi} result=\{submit_result_tag(res)}"
    }
  }
}

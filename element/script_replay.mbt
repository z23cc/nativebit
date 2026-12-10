///|
/// Deterministic binary-event-ring `--script` replay driver (`docs/phase2-spec.md` §5).
/// Runs strictly one `Runtime::frame_with_host` call per `ScriptFrame` (no hidden auto-retry),
/// decodes real binary event ring bytes via `@engine.decode_event_ring`, rejects unconsumed
/// non-`Accepted` submit specs, applies `NeedFull` metrics, and bumps `DeterministicMetricsShaper`
/// `font_epoch` on `NeedReshape`.
#derive(Eq, Debug)
pub suberror ScriptReplayError {
  ParseFailed(@engine.ScriptParseError)
  DecodeFailed(Int32, @engine.EventDecodeError)
  PacketFailed(Int32, @engine.PacketError)
  UnconsumedSubmitSpec(Int32, @engine.ScriptSubmitSpec)
  StreamBackpressured(Int32, UInt32)
  MissingReplaceMapper(Int32, UInt32)
}

///|
fn[State, Msg, H : HostOutboundPort, C : ClipboardPort] replay_single_frame(
  rt : Runtime[State, Msg],
  frame : @engine.ScriptFrame,
  fi : Int32,
  shaper : @engine.DeterministicMetricsShaper,
  host : H,
  clipboard : C,
  replace_mapper : ((UInt32, String) -> Msg?)?,
) -> @engine.SubmitResult? raise ScriptReplayError {
  // Execute frame-leading out-of-band operations before invoking frame_with_host
  for op in frame.ops {
    match op {
      Paste(text) => {
        let _ = clipboard.set_text(text)
      }
      ScrollTo(key, x, y) => rt.request_scroll(key, x, y)
      StreamReplace(sid, epoch, seq, payload) =>
        match replace_mapper {
          Some(mapper) =>
            if mapper(sid, payload) is Some(msg) {
              let _ = rt.post_stream_replace(sid, epoch, seq, msg)
            }
          None => raise MissingReplaceMapper(fi, sid)
        }
      StreamAppend(sid, epoch, seq, payload) =>
        match rt.post_stream_append_status(sid, epoch, seq, payload) {
          Backpressured => raise StreamBackpressured(fi, sid)
          Accepted | Dropped => ()
        }
      StreamCancel(sid, epoch) => rt.cancel_stream(sid, epoch)
    }
  }
  let evs = @engine.decode_event_ring(frame.ring_bytes) catch {
    err => raise DecodeFailed(fi, err)
  }
  let mut submit_called = false
  let res = rt.frame_with_host(evs, frame.now_ns, shaper, host, clipboard, fn(
    _pkt,
  ) {
    submit_called = true
    match frame.submit {
      Accepted => Accepted
      Retry => Retry
      NeedFull(_, _, _) => NeedFull
      NeedReshape => {
        let _ = shaper.bump_font_epoch()
        NeedReshape
      }
      UnsupportedFeature => UnsupportedFeature
      NeedIconRefresh => NeedIconRefresh
    }
  }) catch {
    err => raise PacketFailed(fi, err)
  }
  if !submit_called && !(frame.submit is Accepted) {
    raise UnconsumedSubmitSpec(fi, frame.submit)
  }
  if submit_called {
    match frame.submit {
      NeedFull(w_px, h_px, sc) => {
        let safe_sc : Float = if sc > 0.0 { sc } else { 1.0 }
        rt.apply_need_full_metrics(
          Float::from_int(w_px) / safe_sc,
          Float::from_int(h_px) / safe_sc,
          safe_sc,
        )
      }
      _ => ()
    }
  }
  res
}

///|
pub fn[State, Msg, H : HostOutboundPort, C : ClipboardPort] replay_script(
  rt : Runtime[State, Msg],
  source : String,
  shaper : @engine.DeterministicMetricsShaper,
  host : H,
  clipboard : C,
  replace_mapper? : (UInt32, String) -> Msg?,
) -> Array[@engine.SubmitResult?] raise ScriptReplayError {
  let frames = @engine.compile_script(source) catch {
    err => raise ParseFailed(err)
  }
  let results : Array[@engine.SubmitResult?] = []
  for fi = 0; fi < frames.length(); fi = fi + 1 {
    let res = replay_single_frame(
      rt,
      frames[fi],
      fi,
      shaper,
      host,
      clipboard,
      replace_mapper,
    )
    results.push(res)
  }
  results
}

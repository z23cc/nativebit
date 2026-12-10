///|
priv struct P25AgentState {
  text : @engine.TextEditState
  log : String
}

///|
priv enum P25AgentMsg {
  P25EditText(@engine.TextEditState)
  P25AppendLog(@element.AppendBatch)
  P25SetLabel(String)
}

///|
fn make_p25_runtime() -> @element.Runtime[P25AgentState, P25AgentMsg] {
  let app : @element.App[P25AgentState, P25AgentMsg] = {
    update: fn(st, msg) {
      match msg {
        P25EditText(next) => { ..st, text: next, }
        P25AppendLog(batch) =>
          if batch.reset {
            { ..st, log: batch.text, }
          } else {
            { ..st, log: st.log + batch.text, }
          }
        P25SetLabel(s) => { ..st, log: s, }
      }
    },
    view: fn(st) {
      @element.div()
      .key_str("p25-root")
      .w_pt(400.0)
      .h_pt(240.0)
      .padding(8.0)
      .gap(6.0)
      .child(
        @element.text_input(
          st.text,
          fn(next) { P25EditText(next) },
          size_pt=14.0,
        )
        .key_str("p25-input")
        .w_pt(300.0)
        .h_pt(36.0)
        .padding(4.0),
      )
      .child(
        @element.text(st.log, size_pt=12.0)
        .key_str("p25-log")
        .w_pt(300.0)
        .h_pt(24.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { text: @engine.TextEditState::new(text=""), log: "init", },
    400.0,
    240.0,
    2.0,
  )
  rt.open_replace_stream(1U)
  rt.open_append_stream(10U, fn(b) { P25AppendLog(b) })
  rt
}

///|
fn assert_single_line(s : String) -> Unit raise {
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    assert_true(cu != 10 && cu != 13)
  }
}

///|
test "p25 eval_agent_line matches replay_script and handles queries, Retry staleness, and errors" {
  let script_lines : Array[String] = [
    "# P2.5 multi-frame agent session", "frame 1000000 accepted", "stream_append 10 1 0 \"+s1\"",
    "frame 2000000 accepted", "paste \"World\"", "ptr down x=40 y=24 seq=1", "ptr up x=40 y=24 seq=1",
    "frame 3000000 accepted", "key down code=0 unmod=\"h\" session=1 seq=1 ;; insert text=\"Hello \"",
    "key down code=9 mod=meta unmod=\"v\" session=1 seq=0",
  ]
  let joined = script_lines.join("\n")

  // Run batch replay_script
  let rt_batch = make_p25_runtime()
  let shaper_b = @engine.DeterministicMetricsShaper::new()
  let host_b = @element.RecordingHostOutbound::new()
  let clip_b = @element.MemoryClipboard::new()
  let _ = @element.replay_script(rt_batch, joined, shaper_b, host_b, clip_b)

  // Run line-by-line eval_agent_line with AgentCursor
  let rt_agent = make_p25_runtime()
  let cursor = @element.AgentCursor::new()
  let shaper_a = @engine.DeterministicMetricsShaper::new()
  let host_a = @element.RecordingHostOutbound::new()
  let clip_a = @element.MemoryClipboard::new()

  // Before any frame: query dump & svg fail cleanly; query audit reports no accepted frame
  let pre_dump = @element.eval_agent_line(
    rt_agent, cursor, "query dump", shaper_a, host_a, clip_a,
  )
  assert_eq(pre_dump, "err no_accepted_frame")
  let pre_svg = @element.eval_agent_line(
    rt_agent, cursor, "query svg", shaper_a, host_a, clip_a,
  )
  assert_eq(pre_svg, "err no_accepted_frame")
  let pre_audit = @element.eval_agent_line(
    rt_agent, cursor, "query audit", shaper_a, host_a, clip_a,
  )
  assert_true(pre_audit.has_prefix("ok audit frame=0 stale=true"))
  assert_single_line(pre_audit)

  // Syntax / framing error checks
  let cr_err = @element.eval_agent_line(
    rt_agent, cursor, "frame 1 accepted\r", shaper_a, host_a, clip_a,
  )
  assert_eq(cr_err, "err embedded_cr_or_lf")
  let miss_err = @element.eval_agent_line(
    rt_agent, cursor, "paste \"x\"", shaper_a, host_a, clip_a,
  )
  assert_true(miss_err.has_prefix("err parse_error:"))
  let bad_q = @element.eval_agent_line(
    rt_agent, cursor, "query bogus", shaper_a, host_a, clip_a,
  )
  assert_true(bad_q.has_prefix("err unknown_query:"))

  for ln in script_lines {
    let reply = @element.eval_agent_line(
      rt_agent, cursor, ln, shaper_a, host_a, clip_a,
    )
    assert_single_line(reply)
    assert_true(reply.has_prefix("ok"))
  }

  // query dump flushes the last open frame automatically and matches batch replay exactly
  let dump_reply = @element.eval_agent_line(
    rt_agent, cursor, "query dump", shaper_a, host_a, clip_a,
  )
  assert_single_line(dump_reply)
  assert_true(dump_reply.has_prefix("ok "))
  assert_eq(rt_agent.state().text.text, "Hello World")
  assert_eq(rt_agent.state().log, "init+s1")
  assert_eq(rt_agent.scene().dump_tree(), rt_batch.scene().dump_tree())

  // query audit on clean Accepted frame: stale=false, hard=0, warn=0, overlay=na
  let audit_reply = @element.eval_agent_line(
    rt_agent, cursor, "query audit", shaper_a, host_a, clip_a,
  )
  assert_single_line(audit_reply)
  assert_true(audit_reply.contains("stale=false hard=0 warn=0"))
  assert_true(audit_reply.contains("overlay=na packet=pass"))

  // query svg returns valid single-line SVG matching last_accepted_packet
  let svg_reply = @element.eval_agent_line(
    rt_agent, cursor, "query svg", shaper_a, host_a, clip_a,
  )
  assert_single_line(svg_reply)
  assert_true(svg_reply.has_prefix("ok <svg "))
  assert_true(svg_reply.has_suffix("</svg>"))

  // OutOfBandAfterInRing rejected without corrupting cursor state
  let _ = @element.eval_agent_line(
    rt_agent, cursor, "frame 4000000 retry", shaper_a, host_a, clip_a,
  )
  let _ = @element.eval_agent_line(
    rt_agent,
    cursor,
    "stream_replace 1 1 1 \"mutated_retry\"",
    shaper_a,
    host_a,
    clip_a,
    replace_mapper=fn(_sid, p) { Some(P25SetLabel(p)) },
  )
  let _ = @element.eval_agent_line(
    rt_agent, cursor, "ptr move x=10 y=10", shaper_a, host_a, clip_a,
  )
  let oob_err = @element.eval_agent_line(
    rt_agent, cursor, "paste \"late\"", shaper_a, host_a, clip_a,
  )
  assert_true(oob_err.has_prefix("err parse_error: oob_after_in_ring"))

  // Commit the Retry frame -> scene mutated since last Accepted -> audit reports stale=true & dump rejects stale_scene
  let retry_commit = @element.eval_agent_line(
    rt_agent,
    cursor,
    "commit",
    shaper_a,
    host_a,
    clip_a,
    replace_mapper=fn(_sid, p) { Some(P25SetLabel(p)) },
  )
  assert_true(retry_commit.contains("result=retry"))
  let stale_audit = @element.eval_agent_line(
    rt_agent, cursor, "query audit", shaper_a, host_a, clip_a,
  )
  assert_true(stale_audit.contains("stale=true"))
  assert_true(stale_audit.contains("interactive=na"))
  let stale_dump = @element.eval_agent_line(
    rt_agent, cursor, "query dump", shaper_a, host_a, clip_a,
  )
  assert_eq(stale_dump, "err stale_scene")
  // query svg still serves the last Accepted packet cleanly
  let still_svg = @element.eval_agent_line(
    rt_agent, cursor, "query svg", shaper_a, host_a, clip_a,
  )
  assert_eq(still_svg, svg_reply)

  // Next Accepted frame clears staleness and updates audit + dump + svg
  let _ = @element.eval_agent_line(
    rt_agent, cursor, "frame 5000000 accepted", shaper_a, host_a, clip_a,
  )
  let fresh_audit = @element.eval_agent_line(
    rt_agent, cursor, "query audit", shaper_a, host_a, clip_a,
  )
  assert_true(fresh_audit.contains("stale=false hard=0 warn=0"))
  let fresh_dump = @element.eval_agent_line(
    rt_agent, cursor, "query dump", shaper_a, host_a, clip_a,
  )
  assert_true(fresh_dump.contains("mutated_retry"))
}

///|
test "p25 runtime audit_overlay_not_applicable_before_p28" {
  let rt = make_p25_runtime()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_pkt) {
    Accepted
  })
  let rep = rt.audit_last_accepted()
  assert_eq(rep.stale, false)
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
  assert_true(rep.overlay_status is NotApplicable(_))
}

///|
test "p25 last_accepted_packet prevents submit and getter aliasing and agent escapes Unicode line breaks" {
  let rt = make_p25_runtime()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let retained : Ref[FixedArray[Byte]?] = Ref(None)
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(pkt) {
    // Mutate submitted buffer in-place AND retain reference for post-Accept mutation
    retained.val = Some(pkt)
    pkt[0] = b'X'
    Accepted
  })
  match retained.val {
    Some(p) => p[1] = b'Z'
    None => fail("submit was not invoked")
  }
  // Getter mutation must not affect stored accepted packet either
  match rt.last_accepted_packet() {
    Some(copy1) => {
      assert_eq(copy1[0], b'N') // Magic 'NBFP' byte 0 intact!
      copy1[0] = b'Y'
    }
    None => fail("missing last_accepted_packet")
  }
  match rt.last_accepted_packet() {
    Some(copy2) => assert_eq(copy2[0], b'N')
    None => fail("missing second copy")
  }
  let rep = rt.audit_last_accepted()
  assert_true(rep.packet_status is Pass)
  assert_eq(rep.hard_count(), 0)
  let svg = rt.last_accepted_svg()
  assert_true(svg is Some(_))

  // Unicode line separators (U+2028, U+2029, U+0085, \v) are escaped by eval_agent_line
  rt.dispatch_msg(P25SetLabel("a\u{2028}b\u{2029}c\u{85}d\u{0b}e"))
  let _ = rt.frame_with_host([], 2000UL, shaper, host, clip, fn(_) { Accepted })
  let cursor = @element.AgentCursor::new()
  let dump = @element.eval_agent_line(
    rt, cursor, "query dump", shaper, host, clip,
  )
  assert_true(dump.contains("\\u{2028}"))
  assert_true(dump.contains("\\u{2029}"))
  assert_true(dump.contains("\\u{85}"))
  assert_true(dump.contains("\\u{b}"))
  for ch in dump {
    let cp = ch.to_int()
    assert_true(
      cp > 0x1F && cp != 0x7F && cp != 0x85 && cp != 0x2028 && cp != 0x2029,
    )
  }

  // Oversized key does not wedge AgentCursor
  let _ = @element.eval_agent_line(
    rt, cursor, "frame 3000 accepted", shaper, host, clip,
  )
  let big = StringBuilder()
  for _i = 0; _i < 33000; _i = _i + 1 {
    big.write_char('x')
  }
  let err_big = @element.eval_agent_line(
    rt,
    cursor,
    "key down code=0 unmod=\"" + big.to_string() + "\"",
    shaper,
    host,
    clip,
  )
  assert_true(err_big.has_prefix("err parse_error: ring_encode_failed"))
  let err_bad_interp = @element.eval_agent_line(
    rt, cursor, "key down code=0 at=9000 ;; bogus", shaper, host, clip,
  )
  assert_true(err_bad_interp.has_prefix("err parse_error:"))
  let ok_next = @element.eval_agent_line(
    rt, cursor, "key down code=0 at=4000 unmod=\"q\"", shaper, host, clip,
  )
  assert_eq(ok_next, "ok")
  let ok_commit = @element.eval_agent_line(
    rt, cursor, "commit", shaper, host, clip,
  )
  assert_true(ok_commit.has_prefix("ok frame="))
}

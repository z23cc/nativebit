///|
test "Phase 2 P2.3 encode_event_ring round-trip and strict u16 budget enforcement" {
  let evs : Array[@engine.HostEvent] = [
    Pointer(1U, 100UL, 7U, Down, Primary, @engine.mod_shift, 12.5, 34.25),
    Scroll(
      1U,
      200UL,
      Changed,
      Began,
      true,
      @engine.mod_meta,
      50.0,
      60.0,
      -2.0,
      14.5,
    ),
    Key(
      1U,
      300UL,
      0xFFFFFFFFU,
      @engine.mod_alt,
      Down,
      true,
      true,
      4U,
      9UL,
      "a",
      [
        SetMarkedText(-1, 0, 0, 2, "nihao", [
          { start: 0U, len: 2U, style: 1U, },
          { start: 2U, len: 3U, style: 0U, },
        ]),
        InsertText(0, 5, "你好🚀"),
        Selector(@engine.sel_move_word_right),
        UnmarkText,
        SpillRef(42UL),
      ],
    ),
    Signal(1U, 400UL, AppearanceChanged(true)),
    Signal(1U, 500UL, WindowOccluded),
    Signal(1U, 600UL, WindowExposed),
    Signal(1U, 700UL, ViewportChanged(1600, 1200, 2.0)),
    Signal(1U, 800UL, WindowFocusChanged(false)),
    Signal(1U, 900UL, CloseRequested),
  ]
  let bytes = @engine.encode_event_ring(evs)
  let decoded = @engine.decode_event_ring(bytes)
  assert_eq(decoded, evs)

  // Oversized inline text (> 65532B) MUST raise an encode error (never silently truncate)
  let huge_sb = StringBuilder(capacity=33000)
  for _i = 0; _i < 33000; _i = _i + 1 {
    huge_sb.write_char('x')
  }
  let huge = huge_sb.to_string()
  let mut got_err = false
  let _ = @engine.encode_event_ring([
    Key(1U, 1000UL, 0U, 0U, Down, false, false, 1U, 1UL, "", [
      InsertText(-1, 0, huge),
    ]),
  ]) catch {
    SubrecordTooLarge(_) | RecordTooLarge(_) => {
      got_err = true
      FixedArray::make(0, b'\x00')
    }
    _ => FixedArray::make(0, b'\x00')
  }
  assert_true(got_err)
}

///|
test "Phase 2 P2.3 StreamGate integer state machine (Replace/Append/cancel/gap/sorted ids)" {
  let gate = @engine.StreamGate::new()
  gate.open(20U, Replace)
  gate.open(5U, Append)
  gate.open(10U, Replace)
  assert_eq(gate.sorted_stream_ids(), [5U, 10U, 20U])

  // Replace: epoch=2 seq=5 commits; older epoch=1 seq=99999 dropped; same epoch seq=5 dropped
  assert_eq(gate.admit_drain(10U, 2UL, 5UL), Accept(false, false))
  assert_eq(gate.pre_admit(10U, 1UL, 99999UL), DropStale)
  assert_eq(gate.pre_admit(10U, 2UL, 5UL), DropStale)
  assert_eq(gate.admit_drain(10U, 3UL, 1UL), Accept(true, false))

  // Append: arrival-order FIFO, gap detection, duplicate & late out-of-order rejection, cancel
  assert_eq(gate.admit_drain(5U, 1UL, 0UL), Accept(false, false))
  assert_eq(gate.admit_drain(5U, 1UL, 1UL), Accept(false, false))
  // Gap: seq=3 arrives skipping seq=2 -> missing_before=true, gap_count=1
  assert_eq(gate.admit_drain(5U, 1UL, 3UL), Accept(false, true))
  // Late seq=2 arrives after seq=3 -> dropped as dup (never re-inserted!)
  assert_eq(gate.admit_drain(5U, 1UL, 2UL), DropDup)
  // Cancel epoch 1 -> further epoch 1 chunks dropped as canceled
  gate.cancel(5U, 1UL)
  assert_eq(gate.pre_admit(5U, 1UL, 4UL), DropCanceled)
  // New epoch 2 -> reset=true
  assert_eq(gate.admit_drain(5U, 2UL, 0UL), Accept(true, false))
  // UInt64.Max boundary MUST NOT wrap around to 0 and re-admit seq=0 or seq=Max!
  let u64_max = 18446744073709551615UL
  assert_eq(gate.admit_drain(5U, 2UL, u64_max), Accept(false, true))
  assert_eq(gate.pre_admit(5U, 2UL, u64_max), DropDup)
  assert_eq(gate.pre_admit(5U, 2UL, 0UL), DropDup)
  assert_eq(gate.admit_drain(5U, 2UL, u64_max), DropDup)
  assert_eq(gate.admit_drain(5U, 2UL, 0UL), DropDup)
  match gate.stats(5U) {
    Some(st) => {
      assert_eq(st.gap_count, 2UL)
      assert_eq(st.dropped_dup, 5UL)
      assert_eq(st.dropped_canceled, 1UL)
    }
    None => assert_true(false)
  }
}

///|
test "Phase 2 P2.3 compile_script DSL parser, quote-aware ;; splitting, and strict error checks" {
  let script =
    #|# Full DSL coverage
    #|frame 1000 accepted
    #|paste "hello;;world\u{1F680}"
    #|scroll_to 99 0.0 1_999_000.1
    #|stream_replace 10 1 5 "snap"
    #|stream_append 5 1 0 "tok0"
    #|stream_cancel 5 0
    #|ptr down x=10.5 y=20.25 seq=1 btn=primary mod=shift
    #|key down code=0 session=1 seq=1 unmod="a" ;; set_marked repl=-1,0 sel=0,2 text="ni;;hao" clause=0,2,selected clause=2,5,unselected ;; selector move_right ;; unmark
    #|frame 2000 retry
    #|scroll changed x=20 y=20 dx=0 dy=40 precise=1 momentum=none
    #|frame 3000 need_full 1600 1200 2.0
    #|signal focus 1
    #|frame 4000 need_reshape
    #|signal exposed
  let frames = @engine.compile_script(script)
  assert_eq(frames.length(), 4)
  assert_eq(frames[0].now_ns, 1000UL)
  assert_eq(frames[0].submit, Accepted)
  assert_eq(frames[0].ops.length(), 5)
  assert_eq(frames[0].ops[0], Paste("hello;;world🚀"))
  assert_eq(frames[0].ops[1], ScrollTo(99UL, 0.0, 1_999_000.1))
  let evs0 = @engine.decode_event_ring(frames[0].ring_bytes)
  assert_eq(evs0.length(), 2)
  assert_true(
    evs0[1]
    is Key(
      1U,
      1000UL,
      0U,
      0U,
      Down,
      false,
      false,
      1U,
      1UL,
      "a",
      [
        SetMarkedText(
          -1,
          0,
          0,
          2,
          "ni;;hao",
          [
            { start: 0U, len: 2U, style: 1U, },
            { start: 2U, len: 5U, style: 0U, },
          ],
        ),
        Selector(2U),
        UnmarkText,
      ],
    ),
  )
  assert_eq(frames[1].submit, Retry)
  assert_eq(frames[2].submit, NeedFull(1600, 1200, 2.0))
  assert_eq(frames[3].submit, NeedReshape)

  // Negative checks: bare '\r', interleaved paste, duplicate paste, non-monotonic timestamp
  let expect_err = fn(src : String) -> Bool {
    let mut failed = false
    let _ = @engine.compile_script(src) catch {
      _ => {
        failed = true
        []
      }
    }
    failed
  }
  assert_true(expect_err("frame 1000 accepted\r\n"))
  assert_true(
    expect_err("frame 1000 accepted\nptr down x=1 y=1\npaste \"late\""),
  )
  assert_true(expect_err("frame 1000 accepted\npaste \"a\"\npaste \"b\""))
  assert_true(expect_err("frame 2000 accepted\nframe 1000 accepted"))
}

///|
test "wire mouse button numbers are stable" {
  let buttons : Array[@engine.PointerButton] = [
    Primary,
    Secondary,
    Aux,
    Back,
    Forward,
  ]
  for i, b in buttons {
    let wire = @engine.encode_event_ring([
      Pointer(1U, 2UL, 3U, Down, b, 0U, 5, 5),
    ])
    assert_eq(wire[21].to_int(), i)
    assert_true(
      @engine.decode_event_ring(wire) is [Pointer(_, _, _, Down, got, _, _, _)] &&
      got == b,
    )
  }
}

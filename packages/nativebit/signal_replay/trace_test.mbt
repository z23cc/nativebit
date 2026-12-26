///|
test "trace controls never flush and query trace runs only a pending frame" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("query trace"), "ok trace=off events=0")
  assert_eq(send("frame 1000 accepted"), "ok")
  for
    line in [
      "trace", "trace unknown", "trace on extra", "trace off extra", "trace clear extra",
    ] {
    assert_eq(send(line), "err trace_requires_on_off_or_clear")
  }
  assert_eq(send("query trace extra"), "err query_requires_one_target")
  assert_eq(send("trace on"), "ok trace=on")
  assert_eq(send("trace clear"), "ok trace=cleared")
  assert_eq(send("trace off"), "ok trace=off")
  assert_true(cursor.has_open_frame())
  assert_eq(cursor.executed_frames(), 0)
  assert_eq(replay.submits(), 0)
  assert_eq(send("query trace"), "ok trace=off events=0")
  assert_eq(cursor.executed_frames(), 1)
  assert_eq(replay.submits(), 1)

  assert_eq(send("frame 2000 accepted"), "ok")
  assert_eq(send("ptr down x=130 y=10"), "ok")
  assert_eq(send("trace on"), "ok trace=on")
  assert_true(cursor.has_open_frame())
  let scene = replay.signal_host().host().driver().scene()
  let label = scene.find_unique_by_key(4294967297UL)
  let reply = "ok trace=on events=1 seq=1 kind=PointerDown frame=1 target=\{label.idx}:\{label.gen} key=none"
  assert_eq(send("query trace"), reply)
  assert_eq(send("query trace"), reply)
  assert_false(cursor.has_open_frame())
  assert_eq(cursor.executed_frames(), 2)
  assert_eq(send("trace off"), "ok trace=off")
  assert_eq(send("query trace"), "ok trace=off events=0")
}

///|
test "trace records metadata without payloads and clear preserves sequence" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("frame 1000 accepted"), "ok")
  assert_eq(send("commit"), "ok frame=0 result=accepted")
  let driver = replay.signal_host().host().driver()
  let root = driver.root().unwrap()
  assert_true(driver.register_action(root, 15, payload=() => "private action"))
  assert_eq(send("frame 2000 accepted"), "ok")
  assert_eq(send("key down code=48"), "ok")
  assert_eq(send("query trace"), "ok trace=off events=0")
  assert_eq(send("trace on"), "ok trace=on")
  assert_eq(send("query trace"), "ok trace=on events=0")
  assert_eq(send("frame 3000 accepted"), "ok")
  assert_eq(send("key down code=0 unmod=\"private input\""), "ok")
  assert_eq(send("ptr down x=2 y=2 seq=1"), "ok")
  assert_eq(send("ptr up x=2 y=2 seq=1"), "ok")
  let main = root.id()
  assert_eq(
    send("query trace"),
    "ok trace=on events=3" +
    " seq=1 kind=Key frame=2 target=none key=none" +
    " seq=2 kind=PointerDown frame=2 target=\{main.idx}:\{main.gen} key=99" +
    " seq=3 kind=PointerUp frame=2 target=\{main.idx}:\{main.gen} key=99",
  )
  assert_eq(send("trace clear"), "ok trace=cleared")
  assert_eq(send("query trace"), "ok trace=on events=0")
  let frame = driver.scene().accepted_frame_id()
  assert_eq(send("frame 4000 accepted"), "ok")
  assert_eq(send("ptr down x=500 y=500"), "ok")
  assert_eq(
    send("query trace"),
    "ok trace=on events=1 seq=4 kind=PointerDown frame=\{frame} target=none key=none",
  )
}

///|
test "trace attaches exclusively and a cursor cannot cross replays while tracing" {
  let (first, cursor) = inspector_replay()
  let (other, second) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(first, cursor, line)
  assert_eq(send("trace on"), "ok trace=on")
  assert_eq(
    @signal_replay.eval_agent_line(first, second, "trace on"),
    "err trace_busy",
  )
  assert_eq(
    @signal_replay.eval_agent_line(other, second, "trace on"),
    "ok trace=on",
  )
  assert_eq(send("frame 1000 accepted"), "ok")
  for
    line in [
      "trace on", "trace clear", "trace off", "query trace", "query dump", "commit",
      "flush", "frame 2000 accepted",
    ] {
    assert_eq(
      @signal_replay.eval_agent_line(other, cursor, line),
      "err trace_replay_mismatch",
    )
  }
  assert_true(cursor.has_open_frame())
  assert_eq(cursor.executed_frames(), 0)
  assert_eq(other.submits(), 0)
  assert_eq(send("query trace"), "ok trace=on events=0")
  assert_eq(send("frame 2000 accepted"), "ok")
  assert_eq(send("key down code=48"), "ok")
  assert_eq(
    send("query trace"),
    "ok trace=on events=1 seq=1 kind=Key frame=1 target=none key=none",
  )
  assert_eq(
    @signal_replay.eval_agent_line(other, second, "query trace"),
    "ok trace=on events=0",
  )
  assert_eq(send("trace off"), "ok trace=off")
  assert_eq(
    @signal_replay.eval_agent_line(other, second, "trace off"),
    "ok trace=off",
  )
  assert_eq(
    @signal_replay.eval_agent_line(first, second, "trace on"),
    "ok trace=on",
  )
  assert_eq(
    @signal_replay.eval_agent_line(first, second, "query trace"),
    "ok trace=on events=0",
  )
}

///|
test "query trace retains the newest 64 events in dispatch order" {
  let (replay, cursor) = inspector_replay()
  let send = line => @signal_replay.eval_agent_line(replay, cursor, line)
  assert_eq(send("frame 1000 accepted"), "ok")
  assert_eq(send("commit"), "ok frame=0 result=accepted")
  assert_eq(send("trace on"), "ok trace=on")
  assert_eq(send("frame 2000 accepted"), "ok")
  for _ in 0..<66 {
    assert_eq(send("key down code=48"), "ok")
  }
  let expected = StringBuilder()
  expected.write_string("ok trace=on events=64")
  for seq in 3..<67 {
    expected.write_string(" seq=\{seq} kind=Key frame=1 target=none key=none")
  }
  assert_eq(send("query trace"), expected.to_string())
}

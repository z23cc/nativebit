///|
test "disposing 1000 child scopes unregisters every append and replace sid" {
  let (_, bundle, work) = probe_replay()
  let root = bundle.host.driver().root_scope()
  for i in 1..<=1000 {
    let owner = root.child()
    let sid = i.reinterpret_as_uint()
    let replace = work.bind_replace(owner, sid, _ => ()).unwrap()
    work.bind_append(owner, sid + 1000U, _ => ()).unwrap() |> ignore
    assert_eq(replace.post(1UL, 1UL, "pending"), Done)
    owner.dispose()
  }
  for i in 1..<=2000 {
    assert_true(work.stream(i.reinterpret_as_uint()) is None, msg="sid \{i}")
  }
}

///|
test "replay reports MissingReplaceMapper after the replace owner is disposed" {
  let (replay, bundle, work) = probe_replay()
  let owner = bundle.host.driver().root_scope().child()
  work.bind_replace(owner, 1U, _ => ()).unwrap() |> ignore
  owner.dispose()
  assert_true(
    replay_error(replay, "frame 1 accepted\nstream_replace 1 1 0 \"lost\"")
    is MissingReplaceMapper(0, 1U),
  )
}

///|
test "replay accepts and drops append after its owner is disposed" {
  let (replay, bundle, work) = probe_replay()
  let owner = bundle.host.driver().root_scope().child()
  let seen = []
  work.bind_append(owner, 10U, batch => seen.push(batch.text)).unwrap()
  |> ignore
  owner.dispose()
  let cursor = @signal_replay.AgentCursor::new()
  for line in ["frame 1 accepted", "stream_append 10 1 0 \"lost\""] {
    assert_eq(@signal_replay.eval_agent_line(replay, cursor, line), "ok")
  }
  assert_eq(
    @signal_replay.eval_agent_line(replay, cursor, "commit"),
    "ok frame=0 result=accepted",
  )
  assert_eq(seen, [])
}

///|
test "a recording has an observable state, survives a stalled reader and releases its port on disposal" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let opened = []
  let closed = Ref(0)
  let state : Ref[Recording] = Ref(Requesting)
  let mic = Microphone::new(
    sc,
    input_port(() => Unknown, limit => {
      opened.push(limit)
      {
        state: () => state.val,
        rate: () => 48000,
        pull: () => b"\x00\x80\x02\x00",
        stop: () => state.val = Stopped,
        close: () => closed.val += 1,
      }
    }),
  )
  assert_eq(mic.permission(), Unknown)
  assert_eq(mic.state(), Idle)
  assert_true(opened.is_empty())
  mic.begin(0)
  mic.begin(10)
  assert_eq(opened, [0])
  assert_eq(mic.state(), Requesting)
  state.val = Recording
  mic.step()
  assert_eq(mic.state(), Recording)
  assert_eq(mic.sample_rate(), 48000)
  assert_eq(mic.pull().length(), 4)
  assert_eq(mic.level(), 1.0)
  state.val = Overrun
  mic.step()
  assert_eq(mic.state(), Overrun)
  assert_eq(mic.pull().length(), 4)
  assert_eq(mic.level(), 0.0)
  state.val = Stopped
  mic.begin(25)
  assert_eq(opened, [0, 25])
  state.val = Requesting
  sc.dispose()
  state.val = Recording
  mic.step()
  assert_eq(closed.val, 2)
  assert_eq(mic.state(), Closed)
  assert_true(mic.pull().is_empty())
}

///|
test "a WAV header counts the final frames, one file write or a typed failure" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let writes = []
  let port = @files.fake((_, q, emit) => {
    writes.push(q.data)
    emit(Err(Denied))
  })
  let answers = []
  for chunks in [[b"\x01\x02", b"\x03\x04\x05\x06"], [b"\x07"]] {
    let _ = write_wav(port, sc, "memo.wav", 48000, chunks, r => answers.push(r))
  }
  assert_eq(answers, [Err(Denied), Err(Invalid)])
  assert_eq(writes.length(), 1)
  assert_eq(writes[0].length(), 50)
  guard wave(writes[0]) is Ok(w) else { fail("wrong header") }
  assert_eq(w.frames, 3)
  assert_eq(w.hz, 48000)
  assert_eq(writes[0][49], 6)
}

///|
test "only a bound action requests input and observers see the scoped capture end" {
  let graph = @signal.Graph::new()
  let outer = @signal.Scope::root(graph)
  defer outer.dispose()
  let owner = outer.child()
  let driver = @signal.SceneDriver::new(graph)
  let root = driver.mount_root(1UL).unwrap()
  let node = @signal.NodeHandle::box(
    owner,
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(30)),
  )
  assert_true(root.append(node))
  node.bind_control_flags(() => @engine.ctrl_focusable)
  let offered = []
  let closed = Ref(false)
  let mic = Microphone::new(
    owner,
    input_port(() => Unknown, limit => {
      offered.push(limit)
      {
        state: () => Requesting,
        rate: () => 0,
        pull: () => b"",
        stop: () => (),
        close: () => closed.val = true,
      }
    }),
  )
  let seen = []
  outer.effect(() => seen.push(mic.state()))
  assert_false(mic.bind_start(driver, node, max_frames=0))
  assert_true(mic.bind_start(driver, node, max_frames=123))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(Accepted),
  )
  assert_true(offered.is_empty())
  let rect = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(rect.x + 1, rect.y + 1, Down)
  driver.push_pointer(rect.x + 1, rect.y + 1, Up)
  graph.flush() |> ignore
  assert_eq(offered, [123])
  owner.dispose()
  graph.flush() |> ignore
  assert_true(closed.val)
  assert_eq(seen, [Idle, Requesting, Closed])
}

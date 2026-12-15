///|
priv struct P50SessionFixture {
  session : @element.WindowSession[Unit, Unit]
  shaper : @engine.DeterministicMetricsShaper
  icons : @engine.DeterministicIconPort
  host : @element.NoopHostOutbound
  clipboard : @element.MemoryClipboard
}

///|
fn P50SessionFixture::new(
  caps~ : UInt32 = @engine.host_cap_none,
) -> P50SessionFixture {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) {
      @element.div()
      .key(1UL)
      .w_pt(160.0)
      .h_pt(100.0)
      .bg(@nb.Color::rgb(30, 41, 59))
      .radius(12.0)
      .clip_rounded()
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, (), 160.0, 100.0, 1.0)
  rt.set_host_caps(caps)
  {
    session: @element.WindowSession::new(rt, 1U),
    shaper: @engine.DeterministicMetricsShaper::new(),
    icons: @engine.DeterministicIconPort::new(),
    host: @element.NoopHostOutbound::new(),
    clipboard: @element.MemoryClipboard::new(),
  }
}

///|
fn P50SessionFixture::process(
  self : P50SessionFixture,
  now_ns : UInt64,
  items : Array[@element.DispatchItem],
  serial~ : UInt64 = 0UL,
) -> UInt64 raise @engine.PacketError {
  self.session.process(
    { items, max_barrier_serial: serial, },
    now_ns,
    self.shaper,
    self.icons,
    self.host,
    self.clipboard,
  )
}

///|
fn P50SessionFixture::render(
  self : P50SessionFixture,
  now_ns : UInt64,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  read_metrics~ : () -> (Int32, Int32, Float)? = fn() { None },
) -> @engine.SubmitResult? raise {
  self.session.render(
    now_ns,
    self.shaper,
    self.icons,
    self.host,
    self.clipboard,
    submit,
    read_metrics,
  )
}

///|
test "p50 own close exits and preserves the closing batch barrier" {
  let fixture = P50SessionFixture::new()
  let session = fixture.session
  let _ = fixture.process(1UL, [Events(2U, [Signal(2U, 1UL, CloseRequested)])])
  assert_false(session.exit_requested())
  assert_true(session.wants_frame())
  assert_eq(
    fixture.process(
      2UL,
      [Events(1U, [Signal(1U, 2UL, CloseRequested)])],
      serial=42UL,
    ),
    42UL,
  )
  assert_true(session.exit_requested())
  assert_eq(session.quit_token(), 0UL)
  assert_false(session.wants_frame())
}

///|
test "p50 app quit ignores zero and keeps the first nonzero token" {
  let fixture = P50SessionFixture::new()
  let session = fixture.session
  let _ = fixture.process(1UL, [Command(AppQuitRequested(0UL))])
  assert_eq(session.quit_token(), 0UL)
  assert_false(session.exit_requested())
  let _ = fixture.process(2UL, [
    Command(AppQuitRequested(17UL)),
    Command(AppQuitRequested(29UL)),
  ])
  assert_eq(session.quit_token(), 17UL)
  assert_true(session.exit_requested())
  assert_false(session.wants_frame())
  let _ = fixture.process(3UL, [
    Command(AppQuitRequested(0UL)),
    Command(AppQuitRequested(31UL)),
  ])
  assert_eq(session.quit_token(), 17UL)
}

///|
test "p50 toolbar actions are window scoped and read current state within a batch" {
  let app : @element.App[Int32, Int32] = {
    update: (state, msg) => state + msg,
    view: _ => @element.div(),
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(app, 0, 160.0, 100.0, 1.0)
  let clicks : Array[(Int32, UInt32)] = []
  let session = @element.WindowSession::new(rt, 1U, on_toolbar=(state, index) => {
    clicks.push((state, index))
    if state == 0 && index == 2U {
      Some(7)
    } else {
      None
    }
  })

  let _ = session.process(
    {
      items: [
        Command(ToolbarAction(2U, 2U)),
        Command(ToolbarAction(1U, 2U)),
        Command(ToolbarAction(1U, 2U)),
      ],
      max_barrier_serial: 0UL,
    },
    1UL,
    @engine.DeterministicMetricsShaper::new(),
    @engine.DeterministicIconPort::new(),
    @element.NoopHostOutbound::new(),
    @element.MemoryClipboard::new(),
  )
  assert_eq(clicks, [(0, 2U), (7, 2U)])
  assert_eq(rt.state(), 7)
}

///|
test "p50 constant Retry stalls exactly on the 120th render round" {
  let fixture = P50SessionFixture::new()
  let session = fixture.session
  let mut submits = 0
  let retry = fn(_, _) {
    submits += 1
    @engine.SubmitResult::Retry
  }
  assert_eq(@element.max_unaccepted_rounds, 120)
  for round in 1..<120 {
    assert_true(session.wants_frame())
    assert_eq(fixture.render(round.to_uint64(), retry), Some(Retry))
    assert_eq(session.unaccepted_rounds(), round)
  }
  assert_eq(submits, 119)
  let stalled = Ok(fixture.render(120UL, retry)) catch { err => Err(err) }
  assert_true(
    stalled is Err(@element.WindowRunError::SubmitStalled(Retry, 120)),
  )
  assert_eq(submits, 120)
  assert_eq(session.unaccepted_rounds(), 120)
}

///|
test "p50 mixed unaccepted results count and Accepted resets the consecutive rounds" {
  let fixture = P50SessionFixture::new()
  let session = fixture.session
  let script : Array[@engine.SubmitResult] = [
    Retry,
    Retry,
    Accepted,
    NeedFull,
    NeedReshape,
    Retry,
    Accepted,
  ]
  let expected_rounds = [1, 2, 0, 1, 2, 3, 0]
  let expected_metric_reads = [0, 0, 0, 1, 1, 1, 1]
  let mut metric_reads = 0
  let read_metrics : () -> (Int32, Int32, Float)? = fn() {
    metric_reads += 1
    Some((480, 300, 2.0))
  }
  for i, result in script {
    let now_ns = i.to_uint64() + 1UL
    if result is NeedFull {
      // Exposure dirties the otherwise clean runtime after the first acceptance.
      let _ = fixture.process(now_ns, [
        Events(1U, [Signal(1U, now_ns, WindowExposed)]),
      ])
    }
    assert_eq(
      fixture.render(now_ns, fn(_, _) { result }, read_metrics~),
      Some(result),
    )
    assert_eq(session.unaccepted_rounds(), expected_rounds[i])
    assert_eq(metric_reads, expected_metric_reads[i])
  }
  let packet = session.runtime().last_accepted_packet().unwrap()
  let header = @engine.decode_packet(packet).header
  assert_eq(
    (header.viewport_w_px, header.viewport_h_px, header.scale_factor),
    (480, 300, 2.0),
  )
}

///|
test "p50 rejected rounded-clip capability retries base and aborts with initial caps" {
  let caps = @engine.host_cap_rounded_clip
  let fixture = P50SessionFixture::new(caps~)
  let session = fixture.session
  let sidecars : Array[Bool] = []
  let rejected = Ok(
    fixture.render(1UL, fn(_, sidecar) {
      sidecars.push(sidecar.length() > 0)
      UnsupportedFeature
    }),
  ) catch {
    err => Err(err)
  }
  assert_eq(sidecars, [true, false])
  assert_eq(session.runtime().effective_caps(), @engine.host_cap_none)
  guard rejected is Err(@element.WindowRunError::RenderAborted(initial_caps)) else {
    fail("expected RenderAborted after sidecar and base rejection")
  }
  assert_eq(initial_caps, caps)
}

///|
test "p50 first UnsupportedFeature aborts immediately when host caps are empty" {
  let fixture = P50SessionFixture::new()
  let mut submits = 0
  let rejected = Ok(
    fixture.render(1UL, fn(_, _) {
      submits += 1
      UnsupportedFeature
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(rejected is Err(@element.WindowRunError::RenderAborted(0U)))
  assert_eq(submits, 1)
}

///|
test "p50 occlusion suppresses submissions and exposure resumes them" {
  let fixture = P50SessionFixture::new()
  let session = fixture.session
  assert_eq(fixture.render(1UL, fn(_, _) { Retry }), Some(Retry))
  assert_eq(session.unaccepted_rounds(), 1)
  let _ = fixture.process(2UL, [Events(1U, [Signal(1U, 2UL, WindowOccluded)])])
  assert_false(session.wants_frame())
  let mut submits = 0
  let accept = fn(_, _) {
    submits += 1
    @engine.SubmitResult::Accepted
  }
  assert_eq(fixture.render(2UL, accept), None)
  assert_eq(submits, 0)
  assert_eq(session.unaccepted_rounds(), 1)
  assert_false(session.wants_frame())
  let _ = fixture.process(3UL, [Events(1U, [Signal(1U, 3UL, WindowExposed)])])
  assert_true(session.wants_frame())
  assert_eq(fixture.render(3UL, accept), Some(Accepted))
  assert_eq(submits, 1)
  assert_eq(session.unaccepted_rounds(), 0)
}

///|
test "p50 first frame is pending and a request restores demand after acceptance" {
  let fixture = P50SessionFixture::new()
  let session = fixture.session
  assert_true(session.wants_frame())
  assert_eq(fixture.render(1UL, fn(_, _) { Accepted }), Some(Accepted))
  assert_false(session.wants_frame())
  session.request_frame()
  assert_true(session.wants_frame())
}

///|
test "p50 window size must be positive on each axis" {
  @element.validate_window_size(1, 1)
  for size in [(0, 20), (-1, 20), (20, 0), (20, -1)] {
    let (w, h) = size
    try @element.validate_window_size(w, h) catch {
      @element.WindowRunError::InvalidWindowSize(bad_w, bad_h) =>
        assert_eq((bad_w, bad_h), size)
      err => raise err
    } noraise {
      _ => fail("expected InvalidWindowSize for \{w} × \{h}")
    }
  }
}

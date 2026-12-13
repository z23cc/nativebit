///|
priv struct P52State {
  show_targets : Bool
  pending : Array[@element.AppCommand]
  results : Array[(UInt64, @element.CommandResult)]
  appends : Array[@element.AppendBatch]
}

///|
priv enum P52Msg {
  Queue(Array[@element.AppCommand])
  CommandFinished(UInt64, @element.CommandResult)
  ChunksAppended(@element.AppendBatch)
}

///|
let p52_scroll_key : UInt64 = 11UL

///|
let p52_duplicate_key : UInt64 = 12UL

///|
let p52_visible_key : UInt64 = 13UL

///|
let p52_stream_id : UInt32 = 52U

///|
fn p52_clip(key : UInt64) -> @element.Element[P52Msg] {
  @element.div()
  .key(key)
  .col()
  .w_pt(60.0)
  .h_pt(40.0)
  .overflow(Clip)
  .child(@element.div().w_pt(110.0).h_pt(140.0).flex_shrink(0.0))
}

///|
priv struct P52TrackingShaper {
  inner : @engine.DeterministicMetricsShaper
  live_shapes : Map[UInt32, UInt32]
}

///|
impl @engine.TextLayoutPort for P52TrackingShaper with fn font_epoch(self) {
  @engine.TextLayoutPort::font_epoch(self.inner)
}

///|
impl @engine.TextLayoutPort for P52TrackingShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  let paragraph = @engine.TextLayoutPort::shape_paragraph(
    self.inner,
    text,
    font_size_pt,
    max_w_pt,
  )
  if paragraph.shape_id != 0U {
    self.live_shapes[paragraph.shape_id] = paragraph.font_epoch
  }
  paragraph
}

///|
impl @engine.TextLayoutPort for P52TrackingShaper with fn release_shape(
  self,
  shape_id,
) {
  self.live_shapes.remove(shape_id)
  @engine.TextLayoutPort::release_shape(self.inner, shape_id)
}

///|
impl @engine.TextLayoutPort for P52TrackingShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  @engine.TextLayoutPort::caret_x_for_utf16(
    self.inner,
    shape_id,
    line_idx,
    abs_utf16,
  )
}

///|
impl @engine.TextLayoutPort for P52TrackingShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  @engine.TextLayoutPort::utf16_for_x(self.inner, shape_id, line_idx, x_pt)
}

///|
priv struct P52Fixture {
  rt : @element.Runtime[P52State, P52Msg]
  shaper : P52TrackingShaper
  icons : @engine.DeterministicIconPort
  host : @element.NoopHostOutbound
  clipboard : @element.MemoryClipboard
  copies : Array[(UInt64, String)]
}

///|
fn P52Fixture::new(
  input_commands~ : Array[@element.AppCommand] = [],
  copy_button~ : Bool = false,
  dispose_on_copy~ : Bool = false,
  scroll_targets~ : Bool = false,
  async_copies~ : Bool = false,
  append~ : Bool = false,
) -> P52Fixture {
  let app : @element.App[P52State, P52Msg] = {
    update: fn(s, msg) {
      match msg {
        Queue(commands) =>
          { ..s, show_targets: scroll_targets, pending: s.pending + commands, }
        CommandFinished(id, verdict) =>
          {
            ..s,
            pending: s.pending.filter(fn(cmd) { cmd.id != id }),
            results: s.results + [(id, verdict)],
          }
        ChunksAppended(batch) => { ..s, appends: s.appends + [batch], }
      }
    },
    view: fn(s) {
      let root = @element.div().row().w_pt(240.0).h_pt(100.0)
      let root = if dispose_on_copy {
        root.child(@element.text("Text that needs shaping"))
      } else {
        root
      }
      let root = if copy_button {
        root.child(
          @element.div()
          .key(14UL)
          .w_pt(60.0)
          .h_pt(30.0)
          .focusable()
          .on_click(Queue(input_commands))
          .ax(role=Button, label="Copy"),
        )
      } else {
        root
      }
      if s.show_targets {
        root
        .child(p52_clip(p52_scroll_key))
        .child(p52_clip(p52_duplicate_key))
        .child(@element.div().child(p52_clip(p52_duplicate_key)))
        .child(@element.div().key(p52_visible_key).w_pt(20.0).h_pt(20.0))
      } else {
        root
      }
    },
    on_host: fn(signal) {
      match signal {
        AppearanceChanged(true) => Some(Queue(input_commands))
        _ => None
      }
    },
  }
  let rt = @element.Runtime::new(
    app,
    { show_targets: false, pending: [], results: [], appends: [], },
    240.0,
    100.0,
    1.0,
  )
  let shaper : P52TrackingShaper = {
    inner: @engine.DeterministicMetricsShaper::new(),
    live_shapes: Map([]),
  }
  let icons = @engine.DeterministicIconPort::new()
  let copies : Array[(UInt64, String)] = []
  rt.enable_commands(
    {
      pending: fn(s) { s.pending },
      on_result: fn(id, result) { CommandFinished(id, result) },
      append: if append {
        Some((p52_stream_id, fn(batch) { ChunksAppended(batch) }))
      } else {
        None
      },
    },
    copy=if dispose_on_copy {
      fn(id, value) {
        copies.push((id, value))
        rt.dispose(shaper, icons)
        Some(Done)
      }
    } else {
      fn(id, value) {
        copies.push((id, value))
        if async_copies {
          None
        } else {
          Some(Done)
        }
      }
    },
  )
  {
    rt,
    shaper,
    icons,
    host: @element.NoopHostOutbound::new(),
    clipboard: @element.MemoryClipboard::new(),
    copies,
  }
}

///|
fn p52_input() -> Array[@engine.HostEvent] {
  [Signal(1U, 1UL, AppearanceChanged(true))]
}

///|
fn p52_batch() -> @element.DispatchBatch {
  { items: [Events(1U, p52_input())], max_barrier_serial: 19UL, }
}

///|
fn p52_copy_pair() -> Array[@element.AppCommand] {
  [{ id: 1UL, effect: Copy("first"), }, { id: 2UL, effect: Copy("second"), }]
}

///|
fn P52Fixture::assert_copy_pair(self : P52Fixture) -> Unit raise {
  assert_eq(self.copies, [(1UL, "first"), (2UL, "second")])
  assert_eq(self.rt.state().results, [(1UL, Done), (2UL, Done)])
  assert_true(self.rt.state().pending.is_empty())
}

///|
fn P52Fixture::frame(
  self : P52Fixture,
  now_ns : UInt64,
  events~ : Array[@engine.HostEvent] = [],
) -> Unit raise @engine.PacketError {
  let _ = self.rt.frame(events, now_ns, self.shaper, fn(_) { Accepted })
}

///|
fn P52Fixture::settle(self : P52Fixture, now_ns : UInt64) -> Unit raise {
  for tick in 0UL..<2UL {
    if self.rt.needs_tick() {
      self.frame(now_ns + tick)
    }
  }
  assert_false(self.rt.needs_tick())
}

///|
test "p52 WindowSession.process acknowledges both copies before rendering" {
  let f = P52Fixture::new(input_commands=p52_copy_pair())
  let session = @element.WindowSession::new(f.rt, 1U)
  let ack = session.process(
    p52_batch(),
    1UL,
    f.shaper,
    f.icons,
    f.host,
    f.clipboard,
  )
  assert_eq(ack, 19UL)
  assert_true(f.rt.last_accepted_packet() is None)
  f.assert_copy_pair()
  f.settle(2UL)
  f.assert_copy_pair()
}

///|
test "p52 step_window preserves both copies in a single input batch" {
  let f = P52Fixture::new(input_commands=p52_copy_pair())
  let mut copies_at_submit = 0
  let demand = @element.step_window(
    f.rt,
    1U,
    p52_batch(),
    1UL,
    f.shaper,
    f.icons,
    f.host,
    f.clipboard,
    fn(_) { () },
    fn(_, _) {
      copies_at_submit = f.copies.length()
      Accepted
    },
  )
  assert_eq(demand.max_ack_serial, 19UL)
  assert_eq(demand.submitted, Some(Accepted))
  assert_eq(copies_at_submit, 2)
  f.settle(2UL)
  f.assert_copy_pair()
}

///|
test "p52 headless frame delivers both copies in input order" {
  let f = P52Fixture::new(input_commands=p52_copy_pair())
  f.frame(1UL, events=p52_input())
  f.assert_copy_pair()
  f.settle(2UL)
  f.assert_copy_pair()
}

///|
fn P52Fixture::copy_press(self : P52Fixture) -> @element.AxAction raise {
  let snapshot = self.rt.capture_ax_snapshot().unwrap()
  let buttons = snapshot.nodes.filter(fn(node) {
    node.role is Button && node.label == "Copy" && node.pressable
  })
  guard buttons is [button] else { fail("expected one pressable Copy button") }
  Press(button.packed_id)
}

///|
test "p52 AX Press delivers Copy before the next frame" {
  for use_session in [false, true] {
    let f = P52Fixture::new(
      input_commands=[{ id: 1UL, effect: Copy("AX copy"), }],
      copy_button=true,
    )
    let rt = f.rt
    rt.set_ax_capture(true)
    assert_eq(rt.frame([], 1UL, f.shaper, fn(_) { Accepted }), Some(Accepted))
    let action = f.copy_press()
    assert_eq(f.copies, [])
    assert_eq(rt.state().results, [])
    let (_, _, encodes_before) = rt.stats()

    if use_session {
      let session = @element.WindowSession::new(rt, 1U)
      let ack = session.process(
        { items: [AxAction(1U, action)], max_barrier_serial: 19UL, },
        2UL,
        f.shaper,
        f.icons,
        f.host,
        f.clipboard,
      )
      assert_eq(ack, 19UL)
    } else {
      assert_true(rt.apply_ax_action(action))
    }

    assert_eq(f.copies, [(1UL, "AX copy")])
    assert_eq(rt.state().results, [(1UL, Done)])
    assert_true(rt.state().pending.is_empty())
    let (_, _, encodes_after) = rt.stats()
    assert_eq(encodes_after, encodes_before)
  }
}

///|
let p52_dispose_command : @element.AppCommand = {
  id: 1UL,
  effect: Copy("dispose"),
}

///|
fn p52_dispose_fixture(copy_button~ : Bool = false) -> P52Fixture {
  P52Fixture::new(
    input_commands=[p52_dispose_command],
    copy_button~,
    dispose_on_copy=true,
  )
}

///|
fn P52Fixture::assert_copy_disposed(self : P52Fixture) -> Unit raise {
  assert_true(self.rt.is_disposed())
  assert_eq(self.copies, [(1UL, "dispose")])
  assert_eq(self.rt.state().results, [])
  assert_eq(self.rt.state().pending, [p52_dispose_command])
  assert_eq(self.shaper.live_shapes.length(), 0)
  self.rt.dispose(self.shaper, self.icons)
  assert_eq(self.shaper.live_shapes.length(), 0)
}

///|
fn P52Fixture::render_session(
  self : P52Fixture,
  session : @element.WindowSession[P52State, P52Msg],
  now_ns : UInt64,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> @engine.SubmitResult? raise {
  session.render(
    now_ns,
    self.shaper,
    self.icons,
    self.host,
    self.clipboard,
    submit,
    fn() { None },
  )
}

///|
fn P52Fixture::process_session(
  self : P52Fixture,
  session : @element.WindowSession[P52State, P52Msg],
  now_ns : UInt64,
) -> UInt64 raise @engine.PacketError {
  session.process(
    p52_batch(),
    now_ns,
    self.shaper,
    self.icons,
    self.host,
    self.clipboard,
  )
}

///|
test "p52 disposal inside Copy stops a headless input frame" {
  let f = p52_dispose_fixture()
  let mut submits = 0
  let result = f.rt.frame(p52_input(), 1UL, f.shaper, fn(_) {
    submits += 1
    Accepted
  })
  assert_eq(result, None)
  assert_eq(submits, 0)
  f.assert_copy_disposed()
}

///|
test "p52 disposal inside Copy stops WindowSession.render and later calls" {
  let f = p52_dispose_fixture()
  let session = @element.WindowSession::new(f.rt, 1U)
  let mut submits = 0
  let submit = fn(_, _) {
    submits += 1
    @engine.SubmitResult::Accepted
  }
  assert_eq(f.render_session(session, 1UL, submit), Some(Accepted))
  assert_eq(submits, 1)
  assert_true(f.shaper.live_shapes.length() > 0)

  f.rt.dispatch_msg(Queue([p52_dispose_command]))
  assert_eq(f.render_session(session, 2UL, submit), None)
  assert_eq(submits, 1)
  f.assert_copy_disposed()

  assert_eq(f.process_session(session, 3UL), 19UL)
  assert_false(session.wants_frame())
  assert_eq(f.render_session(session, 4UL, submit), None)
  assert_eq(submits, 1)
  f.assert_copy_disposed()
}

///|
test "p52 disposal inside Copy during WindowSession.process prevents rendering" {
  let f = p52_dispose_fixture()
  let session = @element.WindowSession::new(f.rt, 1U)
  assert_eq(f.process_session(session, 1UL), 19UL)
  f.assert_copy_disposed()

  let mut submits = 0
  let result = f.render_session(session, 2UL, fn(_, _) {
    submits += 1
    Accepted
  })
  assert_eq(result, None)
  assert_eq(submits, 0)
}

///|
test "p52 disposal inside Copy during AX Press stops reconciliation and rendering" {
  let f = p52_dispose_fixture(copy_button=true)
  let rt = f.rt
  let session = @element.WindowSession::new(rt, 1U)
  rt.set_ax_capture(true)
  let mut submits = 0
  let submit = fn(_, _) {
    submits += 1
    @engine.SubmitResult::Accepted
  }
  assert_eq(f.render_session(session, 1UL, submit), Some(Accepted))
  assert_true(f.shaper.live_shapes.length() > 0)
  let stats_before = rt.stats()

  assert_true(rt.apply_ax_action(f.copy_press()))
  assert_eq(rt.stats(), stats_before)
  f.assert_copy_disposed()
  assert_eq(f.render_session(session, 2UL, submit), None)
  assert_eq(submits, 1)
}

///|
test "p52 async copy waits without ticks and delivers Denied once" {
  let f = P52Fixture::new(async_copies=true)
  let rt = f.rt
  let cmd : @element.AppCommand = { id: 1UL, effect: Copy("async"), }
  rt.dispatch_msg(Queue([cmd]))
  f.frame(1UL)
  assert_eq(f.copies, [(1UL, "async")])
  assert_eq(rt.state().pending, [cmd])
  assert_eq(rt.state().results, [])
  assert_false(rt.needs_tick())

  rt.finish_copy(99UL, Done)
  assert_false(rt.needs_tick())
  rt.finish_copy(1UL, Denied)
  rt.finish_copy(1UL, Done)
  assert_true(rt.needs_tick())
  assert_eq(rt.state().results, [])

  f.frame(2UL)
  assert_eq(rt.state().results, [(1UL, Denied)])
  assert_true(rt.state().pending.is_empty())
  f.settle(3UL)
  rt.finish_copy(1UL, Done)
  assert_false(rt.needs_tick())
  f.frame(5UL)
  assert_eq(rt.state().results, [(1UL, Denied)])
  assert_eq(f.copies, [(1UL, "async")])
}

///|
test "p52 async copies finish out of order and disposal drops completions" {
  let f = P52Fixture::new(async_copies=true)
  let rt = f.rt
  rt.dispatch_msg(Queue(p52_copy_pair()))
  f.frame(1UL)
  assert_false(rt.needs_tick())
  rt.finish_copy(2UL, Done)
  rt.finish_copy(1UL, Denied)
  f.frame(2UL)
  assert_eq(f.copies, [(1UL, "first"), (2UL, "second")])
  assert_eq(rt.state().results, [(2UL, Done), (1UL, Denied)])
  assert_true(rt.state().pending.is_empty())
  f.settle(3UL)

  rt.dispatch_msg(
    Queue([
      { id: 3UL, effect: Copy("buffered"), },
      { id: 4UL, effect: Copy("waiting"), },
    ]),
  )
  f.frame(5UL)
  assert_eq(f.copies, [
    (1UL, "first"),
    (2UL, "second"),
    (3UL, "buffered"),
    (4UL, "waiting"),
  ])
  rt.finish_copy(3UL, Done)
  assert_true(rt.needs_tick())
  rt.dispose(f.shaper, f.icons)
  rt.finish_copy(4UL, Denied)
  assert_false(rt.needs_tick())
  f.frame(6UL)
  assert_eq(rt.state().results, [(2UL, Done), (1UL, Denied)])
}

///|
test "p52 render Retry does not replay Copy or report ScrollTo twice" {
  let f = P52Fixture::new(scroll_targets=true, input_commands=[
    { id: 1UL, effect: Copy("once"), },
    { id: 2UL, effect: ScrollTo(p52_scroll_key, 25.0), },
  ])
  let session = @element.WindowSession::new(f.rt, 1U)
  let _ = session.process(
    p52_batch(),
    1UL,
    f.shaper,
    f.icons,
    f.host,
    f.clipboard,
  )
  let results_at_submit : Array[Array[(UInt64, @element.CommandResult)]] = []
  let first = session.render(
    2UL,
    f.shaper,
    f.icons,
    f.host,
    f.clipboard,
    fn(_, _) {
      results_at_submit.push(f.rt.state().results)
      Retry
    },
    fn() { None },
  )
  assert_eq(first, Some(Retry))
  assert_eq(f.rt.state().results, [(1UL, Done)])
  let second = session.render(
    3UL,
    f.shaper,
    f.icons,
    f.host,
    f.clipboard,
    fn(_, _) {
      results_at_submit.push(f.rt.state().results)
      Accepted
    },
    fn() { None },
  )
  assert_eq(second, Some(Accepted))
  assert_eq(results_at_submit, [[(1UL, Done)], [(1UL, Done), (2UL, Done)]])
  f.settle(4UL)
  assert_eq(f.copies, [(1UL, "once")])
  assert_eq(f.rt.state().results, [(1UL, Done), (2UL, Done)])
  assert_true(f.rt.state().pending.is_empty())
}

///|
test "p52 ScrollTo clamps after layout and reports ordered verdicts on the following frame" {
  let f = P52Fixture::new(scroll_targets=true)
  let rt = f.rt
  f.frame(1UL)
  let scene = rt.scene()
  assert_false(scene.find_unique_by_key(p52_scroll_key).is_present())

  rt.dispatch_msg(
    Queue([{ id: 1UL, effect: ScrollTo(p52_scroll_key, 900.0), }]),
  )
  f.frame(2UL)
  let target = scene.find_unique_by_key(p52_scroll_key)
  assert_true(target.is_present())
  assert_eq(scene.scroll_offset_d(target), Some((0.0, 100.0)))
  assert_eq(rt.state().results, [])
  assert_eq(rt.state().pending.length(), 1)
  assert_true(rt.needs_tick())
  f.frame(3UL)
  assert_eq(rt.state().results, [(1UL, Done)])

  assert_true(scene.find_by_key(p52_duplicate_key).is_present())
  assert_false(scene.find_unique_by_key(p52_duplicate_key).is_present())
  scene.set_scroll_offset_d(target, 15.0, 100.0)
  assert_eq(scene.scroll_offset_d(target), Some((15.0, 100.0)))

  rt.dispatch_msg(
    Queue([
      { id: 2UL, effect: ScrollTo(p52_scroll_key, 100.0), },
      { id: 3UL, effect: ScrollTo(99UL, 20.0), },
      { id: 4UL, effect: ScrollTo(p52_duplicate_key, 20.0), },
      { id: 5UL, effect: ScrollTo(p52_visible_key, 20.0), },
      { id: 6UL, effect: ScrollTo(p52_scroll_key, 70.0), },
      { id: 7UL, effect: ScrollTo(p52_scroll_key, 40.0), },
    ]),
  )
  f.frame(4UL)
  assert_true(scene.find_unique_by_key(p52_visible_key).is_present())
  assert_eq(scene.scroll_offset_d(target), Some((15.0, 40.0)))
  assert_eq(rt.state().results, [(1UL, Done)])
  assert_true(rt.needs_tick())

  f.frame(5UL)
  assert_eq(rt.state().results, [
    (1UL, Done),
    (2UL, Done),
    (3UL, MissingTarget),
    (4UL, MissingTarget),
    (5UL, MissingTarget),
    (6UL, Done),
    (7UL, Done),
  ])
  assert_true(rt.state().pending.is_empty())
  f.settle(6UL)
}

///|
test "p52 Append backpressure allows retry with a fresh command id after drain" {
  let f = P52Fixture::new(append=true)
  let rt = f.rt
  // The cap fits one single-character chunk, including its record overhead.
  rt.set_max_append_pending_bytes(18)
  rt.dispatch_msg(
    Queue([
      { id: 1UL, effect: Append(1UL, 1UL, "A"), },
      { id: 2UL, effect: Append(1UL, 2UL, "B"), },
    ]),
  )
  f.frame(1UL)
  assert_eq(rt.state().results, [(1UL, Done), (2UL, Backpressured)])
  if rt.state().appends.is_empty() {
    assert_true(rt.needs_tick())
    f.frame(2UL)
  }
  let first : @element.AppendBatch = {
    epoch: 1UL,
    first_seq: 1UL,
    last_seq: 1UL,
    text: "A",
    reset: false,
    missing_before: false,
  }
  assert_eq(rt.state().appends, [first])
  rt.dispatch_msg(Queue([{ id: 3UL, effect: Append(1UL, 2UL, "B"), }]))
  f.frame(3UL)
  assert_eq(rt.state().results, [(1UL, Done), (2UL, Backpressured), (3UL, Done)])
  if rt.state().appends.length() == 1 {
    assert_true(rt.needs_tick())
    f.frame(4UL)
  }
  assert_eq(rt.state().appends, [
    first,
    { ..first, first_seq: 2UL, last_seq: 2UL, text: "B", },
  ])
  assert_true(rt.state().pending.is_empty())
  f.settle(5UL)
}

///|
test "p52 CancelThrough discards queued chunks and disposal closes the append stream" {
  let f = P52Fixture::new(append=true)
  let rt = f.rt
  rt.dispatch_msg(
    Queue([
      { id: 1UL, effect: Append(1UL, 1UL, "discard me"), },
      { id: 2UL, effect: CancelThrough(1UL), },
    ]),
  )
  f.frame(1UL)
  assert_eq(rt.state().results, [(1UL, Done), (2UL, Done)])
  assert_eq(rt.state().appends, [])

  rt.dispatch_msg(
    Queue([
      { id: 3UL, effect: Append(1UL, 2UL, "stale"), },
      { id: 4UL, effect: Append(2UL, 1UL, "new epoch"), },
    ]),
  )
  f.frame(2UL)
  assert_eq(rt.state().results, [
    (1UL, Done),
    (2UL, Done),
    (3UL, Dropped),
    (4UL, Done),
  ])
  f.settle(3UL)
  let delivered : Array[@element.AppendBatch] = [
    {
      epoch: 2UL,
      first_seq: 1UL,
      last_seq: 1UL,
      text: "new epoch",
      reset: false,
      missing_before: false,
    },
  ]
  assert_eq(rt.state().appends, delivered)
  assert_true(rt.state().pending.is_empty())

  assert_eq(
    rt.post_stream_append_status(p52_stream_id, 2UL, 2UL, "queued"),
    Accepted,
  )
  assert_true(rt.has_pending_streams())
  rt.dispose(f.shaper, f.icons)
  assert_false(rt.has_pending_streams())
  assert_false(rt.needs_tick())
  assert_eq(
    rt.post_stream_append_status(p52_stream_id, 3UL, 1UL, "closed"),
    Dropped,
  )
  f.frame(5UL)
  assert_eq(rt.state().appends, delivered)
  assert_eq(rt.state().results, [
    (1UL, Done),
    (2UL, Done),
    (3UL, Dropped),
    (4UL, Done),
  ])
}

///|
test "p52 Append reports a gap when sequence 3 follows sequence 1" {
  let f = P52Fixture::new(append=true)
  let rt = f.rt
  rt.dispatch_msg(Queue([{ id: 1UL, effect: Append(1UL, 1UL, "A"), }]))
  f.frame(1UL)
  f.settle(2UL)
  rt.dispatch_msg(Queue([{ id: 2UL, effect: Append(1UL, 3UL, "C"), }]))
  f.frame(4UL)
  f.settle(5UL)
  assert_eq(rt.state().results, [(1UL, Done), (2UL, Done)])
  let first : @element.AppendBatch = {
    epoch: 1UL,
    first_seq: 1UL,
    last_seq: 1UL,
    text: "A",
    reset: false,
    missing_before: false,
  }
  assert_eq(rt.state().appends, [
    first,
    { ..first, first_seq: 3UL, last_seq: 3UL, text: "C", missing_before: true, },
  ])
}

///|
test "p52 Append drops sequence zero without delivering a batch" {
  let f = P52Fixture::new(append=true)
  let rt = f.rt
  rt.dispatch_msg(Queue([{ id: 1UL, effect: Append(1UL, 0UL, "invalid"), }]))
  f.frame(1UL)
  f.settle(2UL)
  assert_eq(rt.state().results, [(1UL, Dropped)])
  assert_eq(rt.state().appends, [])
  assert_true(rt.state().pending.is_empty())
}

///|
test "p52 Append resets when a higher epoch follows a delivered epoch" {
  let f = P52Fixture::new(append=true)
  let rt = f.rt
  rt.dispatch_msg(Queue([{ id: 1UL, effect: Append(1UL, 1UL, "before"), }]))
  f.frame(1UL)
  f.settle(2UL)
  let first : @element.AppendBatch = {
    epoch: 1UL,
    first_seq: 1UL,
    last_seq: 1UL,
    text: "before",
    reset: false,
    missing_before: false,
  }
  assert_eq(rt.state().appends, [first])

  rt.dispatch_msg(Queue([{ id: 2UL, effect: Append(2UL, 1UL, "after"), }]))
  f.frame(4UL)
  f.settle(5UL)
  assert_eq(rt.state().results, [(1UL, Done), (2UL, Done)])
  assert_eq(rt.state().appends, [
    first,
    { ..first, epoch: 2UL, text: "after", reset: true, },
  ])
}

///|
test "p52 Append without a stream binding returns Unavailable" {
  let f = P52Fixture::new()
  let rt = f.rt
  rt.dispatch_msg(Queue([{ id: 1UL, effect: Append(1UL, 1UL, "unbound"), }]))
  f.frame(1UL)
  assert_eq(rt.state().results, [(1UL, Unavailable)])
  assert_eq(rt.state().appends, [])
  assert_true(rt.state().pending.is_empty())
  f.settle(2UL)
}

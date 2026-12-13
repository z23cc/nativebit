///|
priv struct P63SearchState {
  pending : (String, Int32)?
  steps : Array[(String, Int32)]
}

///|
priv enum P63SearchMsg {
  Search(String, Int32)
  Cancel
  Step(String, Int32)
  CommandFinished
}

///|
fn p63_search_runtime(
  pending : (String, Int32)?,
) -> @element.Runtime[P63SearchState, P63SearchMsg] {
  let app : @element.App[P63SearchState, P63SearchMsg] = {
    update: fn(state, msg) {
      match msg {
        Search(query, remaining) =>
          { ..state, pending: Some((query, remaining)), }
        Cancel => { ..state, pending: None, }
        Step(query, remaining) =>
          {
            pending: if remaining > 1 {
              Some((query, remaining - 1))
            } else {
              None
            },
            steps: state.steps + [(query, remaining)],
          }
        CommandFinished => state
      }
    },
    view: fn(state) {
      @element.div()
      .w_pt(120.0)
      .h_pt(40.0)
      .on_click(Cancel)
      .child(@element.text("Steps: \{state.steps.length()}"))
    },
    on_host: fn(_) { None },
  }
  let select = fn(state : P63SearchState) -> P63SearchMsg? {
    state.pending.map(fn(job) { Step(job.0, job.1) })
  }
  @element.Runtime::new(
    app,
    { pending, steps: [], },
    120.0,
    40.0,
    1.0,
    frame_task=select,
  )
}

///|
test "p63 frame task advances once per render through Retry and wakes a clean scene" {
  let rt = p63_search_runtime(Some(("query", 3)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clipboard = @element.NoopClipboard::new()

  rt.process_events_with_host([], 1UL, shaper, host, clipboard)
  assert_true(rt.needs_tick())
  assert_true(rt.needs_tick())
  assert_eq(rt.state().steps, [])

  assert_eq(rt.frame([], 2UL, shaper, fn(_) { Accepted }), Some(Accepted))
  assert_eq(rt.state().steps, [("query", 3)])
  assert_eq(rt.scene().dirty_flags(), 0U)
  assert_true(rt.needs_tick())
  rt.process_events_with_host([], 3UL, shaper, host, clipboard)
  assert_true(rt.needs_tick())
  assert_eq(rt.state().steps, [("query", 3)])

  let seen_at_submit = []
  let attempts : Array[(UInt64, @engine.SubmitResult)] = [
    (4UL, Retry),
    (5UL, Accepted),
  ]
  for (now, result) in attempts {
    assert_eq(
      rt.frame_with_host_ext([], now, shaper, icons, host, clipboard, fn(_, _) {
        seen_at_submit.push(rt.state().steps)
        result
      }),
      Some(result),
    )
  }
  assert_eq(seen_at_submit, [
    [("query", 3), ("query", 2)],
    [("query", 3), ("query", 2), ("query", 1)],
  ])
  assert_eq(rt.state().steps, [("query", 3), ("query", 2), ("query", 1)])
  assert_false(rt.needs_tick())
  assert_eq(rt.frame([], 6UL, shaper, fn(_) { Accepted }), None)
}

///|
test "p63 frame task sees cancellation and external posts before driving commands" {
  let rt = p63_search_runtime(None)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let copies = []
  rt.enable_commands(
    {
      pending: fn(state) {
        let n = state.steps.length()
        if n == 0 {
          []
        } else {
          [{ id: n.to_uint64(), effect: Copy(state.steps[n - 1].0), }]
        }
      },
      on_result: fn(_, _) { CommandFinished },
      append: None,
    },
    copy=fn(_, text) {
      copies.push(text)
      Some(Done)
    },
  )
  assert_eq(rt.frame([], 1UL, shaper, fn(_) { Accepted }), Some(Accepted))
  rt.dispatch_msg(Search("canceled by input", 2))
  ignore(
    rt.frame(
      [
        Pointer(1U, 2UL, 1U, Down, Primary, 0U, 10.0, 10.0),
        Pointer(1U, 3UL, 1U, Up, Primary, 0U, 10.0, 10.0),
      ],
      3UL,
      shaper,
      fn(_) { Accepted },
    ),
  )
  assert_eq(rt.state().pending, None)
  assert_eq(rt.state().steps, [])
  assert_eq(copies, [])

  rt.dispatch_msg(Search("direct", 2))
  rt.open_replace_stream(21U)
  assert_true(rt.post_stream_replace(21U, 1UL, 0UL, Search("canceled post", 2)))
  rt.cancel_stream(21U, 1UL)
  assert_eq(rt.frame([], 4UL, shaper, fn(_) { Accepted }), Some(Accepted))
  assert_eq(rt.state().steps, [("direct", 2)])
  assert_eq(copies, ["direct"])

  assert_true(rt.post_stream_replace(21U, 2UL, 0UL, Search("replacement", 1)))
  assert_eq(rt.frame([], 5UL, shaper, fn(_) { Accepted }), Some(Accepted))
  assert_eq(rt.state().steps, [("direct", 2), ("replacement", 1)])
  assert_eq(copies, ["direct", "replacement"])
}

///|
test "p63 frame task pauses while occluded and stops on dispose" {
  let rt = p63_search_runtime(Some(("query", 3)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let accept = fn(_ : FixedArray[Byte]) -> @engine.SubmitResult { Accepted }

  assert_eq(rt.frame([], 1UL, shaper, accept), Some(Accepted))
  assert_eq(
    rt.frame([Signal(1U, 2UL, WindowOccluded)], 2UL, shaper, accept),
    None,
  )
  assert_false(rt.needs_tick())
  assert_eq(rt.frame([], 3UL, shaper, accept), None)
  assert_eq(rt.state().steps, [("query", 3)])

  assert_eq(
    rt.frame([Signal(1U, 4UL, WindowExposed)], 4UL, shaper, accept),
    Some(Accepted),
  )
  assert_eq(rt.state().steps, [("query", 3), ("query", 2)])
  assert_true(rt.needs_tick())

  rt.dispose(shaper, icons)
  assert_false(rt.needs_tick())
  assert_eq(rt.frame([], 5UL, shaper, accept), None)
  assert_eq(rt.state().steps, [("query", 3), ("query", 2)])
}

///|
test "p63 stream disposal ends the batch before any task step" {
  let rt = p63_search_runtime(Some(("test", 2)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  rt.open_append_stream(21U, _ => {
    rt.dispose(shaper, icons)
    CommandFinished
  })
  assert_true(rt.post_stream_append(21U, 1UL, 0UL, "close"))
  let res = rt.frame([], 2UL, shaper, fn(_) { Accepted })
  assert_true(rt.is_disposed())
  assert_eq(rt.state().steps, [])
  assert_true(res is None)
  rt.close_stream(21U)
}

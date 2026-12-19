///|
test "default close and quit each end the run and only quit supplies a token" {
  let (closing, _, _) = list_host()
  closing.handle_events([Signal(1U, 0UL, CloseRequested)])
  assert_true(closing.exit_requested())
  assert_eq(closing.quit_token(), 0UL)
  assert_eq(closing.shutdown(), 0)

  let (quitting, _, _) = list_host()
  quitting.process(ax_batch([Command(AppQuitRequested(17UL))])) |> ignore
  assert_true(quitting.exit_requested())
  assert_eq(quitting.quit_token(), 17UL)
  assert_eq(quitting.shutdown(), 0)
}

///|
test "refused quits cancel immediately and a new token asks again" {
  let cancelled = []
  let mut asks = 0
  let mut allow = false
  let (desktop, _, _) = list_host(
    on_close=() => {
      asks += 1
      allow
    },
    cancel_quit=token => cancelled.push(token),
  )
  desktop.handle_events([Signal(1U, 0UL, CloseRequested)])
  assert_false(desktop.exit_requested())
  assert_eq(asks, 1)
  assert_eq(cancelled, [])
  desktop.process(ax_batch([Command(AppQuitRequested(41UL))])) |> ignore
  assert_false(desktop.exit_requested())
  assert_eq(asks, 2)
  assert_eq(cancelled, [41UL])
  assert_eq(desktop.quit_token(), 0UL)
  allow = true
  desktop.process(ax_batch([Command(AppQuitRequested(42UL))])) |> ignore
  assert_eq(asks, 3)
  assert_true(desktop.exit_requested())
  assert_eq(desktop.quit_token(), 42UL)
  assert_eq(cancelled, [41UL])
  assert_eq(desktop.shutdown(), 0)
}

///|
test "quit after an accepted close records the token without another prompt" {
  let mut asks = 0
  let (desktop, _, _) = list_host(on_close=() => {
    asks += 1
    true
  })
  desktop.handle_events([Signal(1U, 0UL, CloseRequested)])
  assert_true(desktop.exit_requested())
  assert_eq(asks, 1)
  desktop.process(ax_batch([Command(AppQuitRequested(51UL))])) |> ignore
  assert_eq(desktop.quit_token(), 51UL)
  assert_eq(asks, 1)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "request_exit stops frame demand and allows shutdown after a refused close" {
  let (desktop, _, _) = list_host(on_close=() => false)
  assert_eq(desktop.step(@engine.DeterministicMetricsShaper::new()), 0)
  desktop.handle_events([Signal(1U, 0UL, CloseRequested)])
  assert_false(desktop.exit_requested())
  desktop.handle_events([Signal(1U, 0UL, ViewportChanged(480, 320, 1.0))])
  assert_true(desktop.needs_frame())
  desktop.request_exit()
  assert_true(desktop.exit_requested())
  assert_false(desktop.needs_frame())
  assert_eq(desktop.shutdown(), 0)
}

///|
test "toolbar actions require a matching nonzero window id" {
  for id in [0U, 7U] {
    let actions = []
    let (desktop, _, _) = list_host(id~, on_toolbar_action=i => actions.push(i))
    desktop.process(
      ax_batch([
        Command(ToolbarAction(0U, 1U)),
        Command(ToolbarAction(8U, 2U)),
        Command(ToolbarAction(7U, 3U)),
      ]),
    )
    |> ignore
    assert_eq(actions, if id == 0U { [] } else { [3U] })
    assert_eq(desktop.shutdown(), 0)
  }
}

///|
test "close and toolbar callbacks settle Signal writes and wake an idle host" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let state = driver.root_scope().signal(0U)
  let (desktop, _, _) = list_host(
    driver~,
    on_close=() => {
      state.set(1U)
      false
    },
    on_toolbar_action=i => state.set(i),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let root = driver.root().unwrap()
  let seen = []
  root.bind_paint(() => {
    let value = state.get()
    seen.push(value)
    if value == 1U {
      Some(@engine.PaintStyle::default())
    } else {
      None
    }
  })
  desktop.step(shaper) |> ignore
  assert_false(desktop.needs_frame())
  desktop.handle_events([Signal(1U, 0UL, CloseRequested)])
  assert_eq(state.peek(), 1U)
  assert_eq(seen, [0U, 1U])
  assert_true(desktop.needs_frame())
  assert_eq(desktop.step(shaper), 0)
  assert_false(desktop.needs_frame())
  desktop.process(ax_batch([Command(ToolbarAction(1U, 4U))])) |> ignore
  assert_eq(state.peek(), 4U)
  assert_eq(seen, [0U, 1U, 4U])
  assert_true(desktop.needs_frame())
  assert_eq(desktop.shutdown(), 0)
}

///|
test "host pointer forwarding preserves seq_id so unrelated sequences do not touch a drag" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let (desktop, _, _) = list_host(driver~)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let root = driver.root().unwrap()
  let box = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    901UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(60.0)),
  )
  root.append(box) |> ignore
  let phases : Array[@engine.PointerPhase] = []
  assert_true(driver.on_drag(box, ev => phases.push(ev.phase)))
  assert_eq(desktop.step(shaper), 0)
  let rect = driver.scene().abs_rect(box.id()).unwrap()
  let x = rect.x + 10.0
  let y = rect.y + 10.0
  desktop.handle_events([
    Pointer(1U, 100UL, 7U, Down, Primary, 0U, x, y),
    Pointer(1U, 120UL, 99U, Move, Primary, 0U, x + 20.0, y),
    Pointer(1U, 140UL, 99U, Up, Primary, 0U, x + 20.0, y),
    Pointer(1U, 160UL, 99U, Cancel, Primary, 0U, x + 20.0, y),
  ])
  assert_eq(phases, [Down])
  assert_true(driver.dragging())
  desktop.handle_events([
    Pointer(1U, 180UL, 7U, Move, Primary, 0U, x + 30.0, y),
    Pointer(1U, 200UL, 7U, Up, Primary, 0U, x + 30.0, y),
  ])
  assert_eq(phases, [Down, Move, Up])
  assert_false(driver.dragging())
  assert_eq(desktop.shutdown(), 0)
}

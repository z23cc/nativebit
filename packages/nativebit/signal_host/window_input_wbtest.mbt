///|
test "a pending external drag keeps stepping, completes once and cancels on shutdown" {
  let (desktop, _, _) = input_window()
  let d = desktop.host().driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let requests = []
  let results : Array[@signal.DragResult] = []
  let done = r => results.push(r)
  let status = Ref(0)
  d.set_drag_writer(
    Some((k, png, paths, text) => {
      if k < 0 {
        return status.val
      }
      requests.push((k, png.length(), paths, text))
      1
    }),
  )
  assert_false(d.drag_out(Data(Png(b"invalid")), done))
  assert_false(d.drag_out(Text("a\u{0}b"), done))
  assert_true(d.drag_out(Url("https://example.org/"), done))
  assert_eq(desktop.wait_ms(), 8)
  assert_eq(desktop.step(shaper), 0)
  assert_true(d.drag_pending())
  status.val = 1
  assert_eq(desktop.step_report(shaper).error, 0)
  assert_false(d.drag_pending())
  assert_true(d.drag_out(Data(Files(["/a", "/b"])), done))
  status.val = -1
  assert_eq(desktop.step_report(shaper).error, 0)
  assert_true(d.drag_out(Data(Png(b"\x89PNG\r\n\x1a\n")), done))
  assert_eq(desktop.shutdown(), 0)
  assert_eq(results, [Unsupported, Unsupported, Copied, Cancelled, Cancelled])
  assert_eq(requests, [
    (2, 0, "", "https://example.org/"),
    (1, 0, "/a\u{0}/b", ""),
    (1, 8, "", ""),
  ])
}

///|
fn input_window() -> (SignalHost, CapsWindow, @signal.NodeHandle) raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let bar : Ref[@signal.NodeHandle?] = Ref(None)
  let config = @runtime_abi.HostConfig::new(
    contract_version="c@1",
    platform="windows",
    mount_root=(d, sc, key, layout) => {
      let main = d.mount_layered_root_in(sc, key, layout~).unwrap()
      let strip = @signal.NodeHandle::box(sc, d.scene(), 800UL)
      strip.bind_layout(() => {
        ..@engine.LayoutStyle::default()
        .with_w(Pt(320))
        .with_h(Pt(d.titlebar_insets().height)),
        direction: Row,
        pad_l: 40.0,
        gap: 8.0,
      })
      main.append(strip) |> ignore
      bar.val = Some(strip)
      Some(main)
    },
  )
  let host = @runtime_abi.RuntimeHost::new(driver, config)
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let win = CapsWindow::new()
  win.gen = 7U
  win.insets = (36.0, 24.0)
  win.safe_right = 48.0
  let desktop = SignalHost::new(
    host,
    win,
    unified_titlebar=true,
    width_pt=320.0,
    height_pt=500.0,
  )
  assert_eq(host.mount(), 0)
  let strip = bar.val.unwrap()
  assert_true(driver.window_drag_region(strip))
  (desktop, win, strip)
}

///|
fn strip_child(bar : @signal.NodeHandle, key : UInt64) -> @signal.NodeHandle {
  let node = @signal.NodeHandle::box(
    bar.scope(),
    bar.scene(),
    key,
    layout=@engine.LayoutStyle::default().with_w(Pt(20)).with_h(Pt(24)),
  )
  bar.append(node) |> ignore
  node
}

///|
test "unified drag regions exclude safe edges and interactive children on accepted frames" {
  let (desktop, win, bar) = input_window()
  let d = desktop.host().driver()
  assert_true(win.unified)
  let insets = d.titlebar_insets()
  assert_eq(
    (insets.height, insets.safe_left, insets.safe_right),
    (36.0, 24.0, 48.0),
  )
  let button = strip_child(bar, 801UL)
  let field = strip_child(bar, 802UL)
  let drag = strip_child(bar, 803UL)
  let menu = strip_child(bar, 804UL)
  let barrier = strip_child(bar, 805UL)
  let label = strip_child(bar, 806UL)
  let scroll = strip_child(bar, 807UL)
  assert_true(d.register_action(button, 1))
  field.bind_control_flags(() => {
    @engine.ctrl_focusable | @engine.ctrl_text_input
  })
  assert_true(d.on_drag(drag, _ => ()))
  assert_true(d.on_context_menu(menu, (_, _) => ()))
  scroll.bind_control_flags(() => @engine.ctrl_scroll_only)
  barrier.bind_control_flags(() => @engine.ctrl_pointer_barrier)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  assert_eq(desktop.step(shaper), 1)
  assert_true(win.drag_calls.is_empty())
  win.answer = Accepted
  assert_eq(desktop.step(shaper), 0)
  assert_eq(win.drag_calls.length(), 1)
  let (gen, rects) = win.drag_calls[0]
  assert_eq(gen, 7U)
  let covers = (x, y) => {
    rects.any(r => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h)
  }
  assert_true(covers(24.0, 4.0) && covers(271.0, 35.0))
  assert_false(
    covers(23.0, 4.0) ||
    covers(24.0, 3.0) ||
    covers(272.0, 35.0) ||
    covers(24.0, 36.0),
  )
  for n in [button, field, drag, menu, barrier, scroll] {
    let r = d.scene().abs_rect(n.id()).unwrap()
    assert_false(covers(r.x + 10.0, r.y + 10.0))
    assert_true(covers(r.x + 10.0, r.y + 26.0))
  }
  assert_true(covers(d.scene().abs_rect(label.id()).unwrap().x + 10.0, 10.0))
  // Force an accepted repaint without changing any drag geometry.
  desktop.handle_events([Signal(win.id, 0UL, ViewportChanged(320, 510, 1.0))])
  assert_true(desktop.step_report(shaper).submitted is Some(Accepted))
  assert_eq(win.drag_calls.length(), 1)
  win.gen = 8U
  desktop.handle_events([Signal(win.id, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(desktop.step(shaper), 0)
  assert_eq(win.drag_calls[1], (8U, rects))
  win.insets = (44.0, 32.0)
  win.safe_right = 54.0
  assert_eq(desktop.step(shaper), 0)
  assert_eq(d.scene().abs_rect(bar.id()).unwrap().h, 44.0)
  assert_eq(win.drag_calls.length(), 3)
  let (_, changed) = win.drag_calls[2]
  assert_true(changed.any(r => r.x == 32.0))
  assert_true(changed.any(r => r.x + r.w == 266.0))
  assert_eq(desktop.shutdown(), 0)
}

///|
test "leave removes a tooltip and its deadline, preserves drag regions and goes idle" {
  for hidden in [false, true] {
    let (desktop, win, bar) = input_window()
    let d = desktop.host().driver()
    let anchor = strip_child(bar, 810UL)
    assert_true(d.register_action(anchor, 1))
    let work = @signal_work.FrameWork::install(d).unwrap()
    let cancelled = Ref(0)
    assert_true(
      d.tooltip(
        bar.scope(),
        811UL,
        810UL,
        (sc, content) => {
          content.append(@signal.NodeHandle::text(sc, d.scene(), 812UL, "Tip"))
          |> ignore
          let tasks : @signal_work.ScopedTasks[Unit, String] = work
            .tasks(sc, 1, _ => cancelled.val += 1, (_, _) => ())
            .unwrap()
          tasks.start(1, () => (), timeout=(1050UL, "expired")) |> ignore
        },
        placement=BottomStart,
      ),
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_eq(desktop.step(shaper), 0)
    let initial = win.drag_calls[0]
    assert_false(initial.1.is_empty())
    let r = d.scene().abs_rect(anchor.id()).unwrap()
    desktop.handle_events([
      Pointer(win.id, 0UL, 0U, Move, Primary, 0U, r.x + 8.0, r.y + 8.0),
    ])
    desktop.step(shaper) |> ignore
    assert_eq(d.scene().hovered_id(), anchor.id())
    assert_true(d.scene().find_by_key(812UL).is_present())
    assert_eq(desktop.wait_ms(), 50)
    assert_eq(win.drag_calls, [initial])
    desktop.handle_events([
      Pointer(win.id, 0UL, 0U, Move, Primary, 0U, -1.0, -1.0),
    ])
    if hidden {
      desktop.handle_events([Signal(win.id, 0UL, WindowOccluded)])
      assert_true(desktop.step_report(shaper).submitted is None)
      assert_false(d.scene().hovered_id().is_present())
      assert_false(desktop.needs_frame())
      assert_eq(desktop.wait_ms(), 250)
      desktop.handle_events([Signal(win.id, 0UL, WindowExposed)])
    }
    desktop.step(shaper) |> ignore
    assert_false(d.scene().hovered_id().is_present())
    assert_false(d.scene().find_by_key(812UL).is_present())
    assert_eq(cancelled.val, 1)
    assert_eq(win.drag_calls, [initial])
    assert_false(desktop.needs_frame())
    assert_eq(desktop.wait_ms(), 250)
    assert_eq(desktop.shutdown(), 0)
  }
}

///|
test "an outside release ends the captured drag before the unsequenced leave" {
  let (desktop, win, _, _, box) = caps_host()
  let d = desktop.host().driver()
  let phases = []
  let (_, y) = caps_press_box(desktop, win, box, phases)
  desktop.handle_events([
    Pointer(win.id, 0UL, 7U, Move, Primary, 0U, 310.0, y),
    Pointer(win.id, 0UL, 7U, Up, Primary, 0U, 310.0, y),
    Pointer(win.id, 0UL, 0U, Move, Primary, 0U, -1.0, -1.0),
  ])
  assert_eq(phases, [Down, Move, Up])
  assert_false(d.dragging())
  desktop.step(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_false(d.scene().hovered_id().is_present())
  assert_false(desktop.needs_frame())
  assert_eq(desktop.shutdown(), 0)
}

///|
test "only an unmodified real Alt release in a focused window invokes the handler" {
  let (desktop, win, _, _, _) = caps_host()
  let d = desktop.host().driver()
  let releases = Ref(0)
  let owner = d.root_scope().child()
  assert_true(d.on_alt_release(owner, () => releases.val += 1))
  assert_false(d.on_alt_release(owner, () => releases.val += 2))
  let alt : @engine.HostEvent = Key(
    win.id,
    0UL,
    0x3AU,
    0U,
    Up,
    false,
    false,
    0U,
    0UL,
    "",
    [],
  )
  desktop.handle_events([
    Key(win.id, 0UL, 0x3AU, 0U, Down, false, false, 0U, 0UL, "", []),
    Key(win.id, 0UL, 0x3AU, 1U, Up, false, false, 0U, 0UL, "", []),
    Key(win.id, 0UL, 0x3AU, 0U, Up, true, false, 0U, 0UL, "", []),
    Key(win.id, 0UL, 0x3AU, 0U, Up, false, true, 0U, 0UL, "", []),
    Key(win.id, 0UL, 0x3DU, 0U, Up, false, false, 0U, 0UL, "", []),
    Signal(win.id, 0UL, WindowFocusChanged(false)),
    alt,
  ])
  assert_eq(releases.val, 0)
  desktop.handle_events([Signal(win.id, 0UL, WindowFocusChanged(true)), alt])
  assert_eq(releases.val, 1)
  owner.dispose()
  desktop.handle_events([alt])
  assert_eq(releases.val, 1)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "window buttons use accepted paint order and actions stay with their window" {
  let (desktop, win, bar) = input_window()
  let d = desktop.host().driver()
  let b = strip_child(bar, 860UL)
  assert_true(d.register_action(b, 44))
  assert_true(d.window_control(b, Maximize))
  assert_true(d.window_drag_region(b))
  let inner = @signal.NodeHandle::box(
    bar.scope(),
    d.scene(),
    861UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(8)).with_h(Pt(24)),
  )
  b.append(inner) |> ignore
  assert_true(d.register_action(inner, 45))
  let seen = []
  bar.scope().effect(() => seen.push(d.window_maximized()))
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  assert_eq(desktop.step(shaper), 1)
  assert_true(win.controls.is_empty())
  win.answer = Accepted
  assert_eq(desktop.step(shaper), 0)
  assert_eq(win.controls, [(7U, [(Maximize, @nb.Rect::new(48, 4, 12, 20))])])
  assert_false(
    win.drag_calls[0].1.any(r => {
      r.intersect(@nb.Rect::new(40, 4, 20, 20)) is Some(_)
    }),
  )
  assert_true(d.toggle_maximize_window())
  desktop.step(shaper) |> ignore
  assert_eq(seen, [false, true])
  assert_eq(win.controls.length(), 1)
  assert_true(d.minimize_window())
  let closed = Ref(false)
  assert_true(d.on_window_closing(bar.scope(), () => closed.val = true))
  assert_true(d.close_window())
  assert_eq(win.actions, [Maximize, Minimize, Close])
  assert_false(closed.val)
  desktop.handle_events([Signal(win.id, 0UL, CloseRequested)])
  assert_eq(desktop.shutdown(), 0)
  assert_true(closed.val)
  assert_false(d.close_window())
}

///|
test "without a window the control operations are inert" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  assert_false(
    d.window_maximized() ||
    d.close_window() ||
    d.minimize_window() ||
    d.toggle_maximize_window(),
  )
}

///|
impl SignalWindowPort for CapsWindow with fn draws_window_controls(_) {
  true
}

///|
test "only a unified window with client-side buttons asks the app to draw them" {
  let (plain, _, _, _, _) = caps_host()
  assert_false(plain.host().driver().draws_window_controls())
  plain.shutdown() |> ignore
  let (unified, _, _) = input_window()
  let driver = unified.host().driver()
  assert_true(driver.draws_window_controls())
  unified.shutdown() |> ignore
  assert_false(driver.draws_window_controls())
}

///|
test "one poll per active frame, short tap, dead zone, disconnect and disposal" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  d.mount_root(1UL) |> ignore
  let sc = d.root_scope().child()
  let w = @signal_work.FrameWork::install(d).unwrap()
  let mut polls = 0
  let mut online = false
  let mut active = false
  let mut dirty = false
  let port : Port = {
    active: b => active = b,
    ready: () => dirty,
    poll: () => {
      polls += 1
      dirty = false
    },
    read: (s, data) => {
      if online && s == 0 {
        data[17] = 0.1
        data[18] = -0.625
        data[21] = 1
        data[22] = -1
        ("pad", 2)
      } else {
        ("", 0)
      }
    },
    motors: (_, x, y) => active && x == 1 && y == 0,
  }
  let edges = []
  let axes = []
  let mut connected = 0
  assert_true(
    listen(
      d,
      w,
      sc,
      port,
      e => {
        match e {
          Connected(_, _) => connected += 1
          Disconnected(_) => connected -= 1
          Button(_, _, b) => edges.push(b)
          State(_, _, a) => axes.push(a)
        }
      },
      dead_zone=0.25,
    ),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  fn frame() {
    d.frame(shaper) |> ignore
  }
  frame()
  frame()
  assert_eq(polls, 1)
  assert_false(d.needs_frame())
  online = true
  dirty = true
  assert_true(d.needs_frame())
  frame()
  assert_eq(polls, 2)
  assert_eq(connected, 1)
  assert_eq(edges, [true, false])
  assert_eq(axes[0], [0.0F, -0.5F, 0.0F, 0.0F])
  assert_true(port.rumble(0, 3, -2))
  online = false
  frame()
  assert_eq(connected, 0)
  d.push_window_focus(false)
  frame()
  dirty = true
  frame()
  assert_eq(polls, 3)
  assert_false(active)
  d.push_window_focus(true)
  frame()
  assert_true(active)
  sc.dispose()
  assert_false(active)
}

///|
test "D-pad and A activate a focused control only with navigation enabled" {
  for navigation in [false, true] {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let sc = d.root_scope()
    let scene = d.scene()
    let layout = @engine.LayoutStyle::default()
      .with_w(Pt(80.0))
      .with_h(Pt(30.0))
    let root = d.mount_root(1UL, layout~).unwrap()
    let button = @signal.NodeHandle::box(sc, scene, 2UL, layout~)
    assert_true(root.append(button))
    assert_true(scene.set_control_flags(button.id(), @engine.ctrl_focusable))
    let mut count = 0
    assert_true(d.on_action(button, () => count += 1))
    let w = @signal_work.FrameWork::install(d).unwrap()
    let shaper = @engine.DeterministicMetricsShaper::new()
    d.frame(shaper) |> ignore
    let pad : Port = {
      active: _ => (),
      ready: () => false,
      poll: () => (),
      read: (slot, data) => {
        if slot != 0 {
          return ("", 0)
        }
        data[21] = 14
        data[22] = -14
        data[23] = 1
        data[24] = -1
        ("pad", 4)
      },
      motors: (_, _, _) => false,
    }
    assert_true(listen(d, w, sc, pad, _ => (), navigation~))
    d.frame(shaper) |> ignore
    assert_eq(scene.focused_id() == button.id(), navigation)
    assert_eq(count, if navigation { 1 } else { 0 })
  }
}

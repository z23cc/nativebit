///|
fn leaving_row(
  m : MotionFixture,
  scope : @signal.Scope,
  key : UInt64,
  x : Float,
) -> @signal.NodeHandle {
  let row = @signal.NodeHandle::box(
    scope,
    m.f.scene(),
    key,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(60)).with_h(Pt(24)),
      margin_l: x,
      flex_shrink: 0,
    },
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(50, 60, 70), },
  )
  row.bind_control_flags(() => @engine.ctrl_focusable)
  m.ext.exit(row, Timed(100, Linear)) |> ignore
  row
}

///|
test "exit detaches child scope, hits, AX, keys and focus immediately and keeps one shaped text" {
  let m = motion_fixture()
  let s = m.f.scene()
  let baseline = s.live_node_count()
  let rows = []
  let show = m.f.scope.signal(true)
  let counter = m.f.scope.signal(0)
  let mut calls = 0
  @signal.show_in(m.f.scope, m.f.root, () => show.get(), sc => {
    let row = leaving_row(m, sc, 30, 0)
    rows.push(row)
    let child = @signal.NodeHandle::text(sc.child(), s, 31UL, "Saved")
    row.append(child) |> ignore
    sc.effect(() => {
      counter.get() |> ignore
      calls += 1
    })
    row
  })
  motion_frame(m)
  let row = rows[0]
  assert_true(s.focus_id(row.id(), 480, 640))
  let original = @engine.decode_packet(m.ext.last_accepted().unwrap().0)
  show.set(false)
  motion_frame(m)
  assert_true(row.scope().is_disposed())
  assert_false(row.is_alive())
  assert_false(s.find_unique_by_key(30).is_present())
  assert_false(s.focused_id().is_present())
  assert_false(s.hit_test_accepted_ext(5, 48, require_action=false) == row.id())
  assert_false(
    s.collect_ax_scene_nodes().any(a => a.id == row.id() || a.text == "Saved"),
  )
  let exiting = @engine.decode_packet(m.ext.last_accepted().unwrap().0)
  assert_eq(exiting.cmds, original.cmds)
  assert_eq(exiting.quads, original.quads)
  counter.set(1)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(calls, 1)
  let a = glide_quads(m)[0].fill.a()
  assert_true(a == 127 || a == 128)
  motion_frame(m, dt=50_000_000UL, result=Retry)
  assert_eq(s.live_node_count(), baseline + 2)
  motion_frame(m, dt=0UL)
  assert_eq(s.live_node_count(), baseline)
  motion_idle(m)
}

///|
test "exit same key gets a fresh scope, last accepted alpha and moving box" {
  let m = motion_fixture()
  let rows = []
  let keys = m.f.scope.signal([55UL])
  @signal.for_each_in(m.f.scope, m.f.root, () => keys.get(), (sc, k) => {
    let row = leaving_row(m, sc, k, if rows.is_empty() { 0 } else { 80 })
    rows.push(row)
    row
  })
  motion_frame(m)
  keys.set([])
  motion_frame(m)
  motion_frame(m, dt=50_000_000UL)
  let old = glide_quads(m)
  keys.set([55UL])
  motion_frame(m)
  assert_eq(glide_quads(m), old)
  assert_true(rows[0].scope().is_disposed() && rows[1].is_alive())
  assert_eq(m.ext.presented_rect(rows[1]).unwrap().x, 80)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(glide_quads(m)[0].x, 40)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(glide_quads(m)[0].fill.a(), 255)
  motion_idle(m)
}

///|
test "exit batch of 500 stays bounded and reduced motion clears all" {
  let m = motion_fixture()
  let baseline = m.f.scene().live_node_count()
  let keys = m.f.scope.signal(Array::makei(500, i => i.to_uint64() + 100UL))
  @signal.for_each_in(m.f.scope, m.f.root, () => keys.get(), (sc, k) => {
    leaving_row(m, sc, k, 0)
  })
  motion_frame(m)
  keys.set([])
  motion_frame(m)
  assert_eq(m.f.scene().live_node_count(), baseline + 16)
  assert_eq(glide_quads(m).length(), 16)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  assert_eq(m.f.scene().live_node_count(), baseline)
  assert_true(glide_quads(m).is_empty())
  motion_idle(m)
}

///|
test "exit releases on parent removal and direct disposal honours reduced motion" {
  for still in [false, true] {
    let m = motion_fixture(reduced=still)
    let baseline = m.f.scene().live_node_count()
    let sc = m.node.scope().child()
    let row = leaving_row(m, sc, 30, 0)
    assert_true(m.node.append(row))
    assert_false(m.ext.exit(row, Timed(100, Linear)))
    motion_frame(m)
    sc.dispose()
    motion_frame(m)
    assert_eq(glide_quads(m).length(), if still { 0 } else { 1 })
    m.node.scope().dispose()
    motion_frame(m)
    assert_eq(m.f.scene().live_node_count(), baseline - 1)
    motion_idle(m)
  }
}

///|
test "exit after refusal uses last accepted layout even with no glide" {
  let m = motion_fixture()
  let sc = m.f.scope.child()
  let row = leaving_row(m, sc, 30, 0)
  assert_true(m.f.root.append(row))
  motion_frame(m)
  assert_true(
    row.write_layout({
      ..@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
      margin_l: 80,
    }),
  )
  motion_frame(m, result=NeedFull)
  sc.dispose()
  motion_frame(m)
  let q = glide_quads(m)[0]
  assert_eq((q.x, q.w, q.h), (0.0F, 60.0F, 24.0F))
}

///|
test "exit subtree is unreachable by pointer even before a replacement packet is accepted" {
  let m = motion_fixture()
  let sc = m.f.scope.child()
  let node = leaving_row(m, sc, 70UL, 0)
  assert_true(m.f.root.append(node))
  motion_frame(m)
  let hit = () => m.f.scene().hit_test_accepted_ext(10, 45)
  assert_true(hit() == node.id())
  sc.dispose()
  assert_false(hit() == node.id())
  motion_frame(m, result=Retry)
  assert_false(hit() == node.id())
  motion_frame(m)
  assert_false(hit() == node.id())
}

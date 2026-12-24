///|
fn shared_box(
  m : MotionFixture,
  sc : @signal.Scope,
  key : UInt64,
  x : Float,
  w : Float,
  top~ : Float = 0,
) -> @signal.NodeHandle {
  let n = @signal.NodeHandle::box(
    sc,
    m.f.scene(),
    key,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(28)),
      margin_l: x,
      margin_t: top,
      flex_shrink: 0,
    },
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(29, 91, 37), },
  )
  m.ext.glide(n, Timed(100, Linear), shared=77UL) |> ignore
  n
}

///|
fn shared_rects(m : MotionFixture) -> Array[(Float, Float, Float)] raise {
  glide_quads(m).filter(q => q.fill.g() == 91).map(q => (q.x, q.y, q.w))
}

///|
test "shared element uses destination alone, keeps final hits and reverses from the accepted rectangle" {
  let m = motion_fixture()
  let nodes = []
  let keys = m.f.scope.signal([30UL])
  @signal.for_each_in(m.f.scope, m.f.root, () => keys.get(), (sc, k) => {
    let n = if k == 30 {
      shared_box(m, sc, k, 0, 60)
    } else {
      shared_box(m, sc, k, 180, 120)
    }
    m.ext.exit(n, Timed(100, Linear)) |> ignore
    nodes.push(n)
    n
  })
  motion_frame(m)
  let original = shared_rects(m)
  keys.set([31UL])
  motion_frame(m, result=NeedFull)
  motion_frame(m)
  assert_eq(shared_rects(m), original)
  assert_true(
    m.f.scene().hit_test_accepted_ext(200, 45, require_action=false) ==
    nodes[1].id(),
  )
  motion_frame(m, dt=50_000_000UL)
  let middle = shared_rects(m)
  assert_eq(middle, [(90.0F, 40.0F, 90.0F)])
  keys.set([30UL])
  motion_frame(m)
  assert_eq(shared_rects(m), middle)
  motion_frame(m, dt=100_000_000UL)
  assert_eq(shared_rects(m), original)
  motion_idle(m)
}

///|
test "shared missing, ambiguous or offscreen targets do not borrow the source" {
  for keys in ([[], [31UL, 32UL], [33UL]] : Array[Array[UInt64]]) {
    let m = motion_fixture()
    let state = m.f.scope.signal([30UL])
    @signal.for_each_in(m.f.scope, m.f.root, () => state.get(), (s, k) => {
      shared_box(m, s, k, 0, 60, top=if k == 33 { 700 } else { 0 })
    })
    motion_frame(m)
    state.set(keys)
    motion_frame(m)
    assert_true(shared_rects(m).is_empty())
    if keys.length() == 2 {
      motion_frame(m, dt=100_000_000UL)
      assert_eq(shared_rects(m).length(), 2)
    }
    motion_idle(m)
  }
}

///|
test "shared navigation push and pop match only the visible page" {
  let m = motion_fixture()
  let pages = m.f.scope.signal([1UL])
  let pane = m.f.ui.surface(
    m.f.scope,
    m.f.root,
    layout=@engine.LayoutStyle::default().with_h(Pt(240)).with_w(Pt(400)),
  )
  m.f.ui.nav_stack(
    m.f.scope,
    pane,
    500UL,
    () => pages.get(),
    p => pages.set(p),
    _ => "Details",
    (sc, body, id) => {
      let node = shared_box(
        m,
        sc,
        id + 90UL,
        if id == 1 {
          10
        } else {
          150
        },
        60,
      )
      body.append(node) |> ignore
    },
    header=false,
  )
  |> ignore
  motion_frame(m)
  let first = shared_rects(m)
  assert_eq(first.length(), 1)
  pages.set([1UL, 2UL])
  motion_frame(m)
  assert_eq(shared_rects(m), first)
  motion_frame(m, dt=50_000_000UL)
  let mid = shared_rects(m)
  assert_eq(mid[0].0, first[0].0 + 70)
  pages.set([1UL])
  motion_frame(m)
  assert_eq(shared_rects(m), mid)
  motion_frame(m, dt=100_000_000UL)
  assert_eq(shared_rects(m), first)
}

///|
test "shared delivery in a dialog stays in its layer and never takes from main" {
  for cross in [false, true] {
    let f = layered_fx()
    let ext = @signal.WorkbenchExt::new(f.driver)
    assert_true(ext.install())
    let m = MotionFixture::{
      f,
      ext,
      node: f.root,
      target: f.scope.signal(0.0F),
      now: 1_000_000_000UL,
    }
    let open = f.scope.signal(!cross)
    let detail = f.scope.signal(false)
    if cross {
      @signal.show_in(f.scope, f.root, () => !open.get(), sc => {
        shared_box(m, sc, 45UL, 0, 50)
      })
    }
    assert_true(
      f.ui.dialog(
        f.scope,
        410UL,
        () => open.get(),
        "Shipping",
        (sc, body) => {
          @signal.for_each_in(
            sc,
            body,
            () => if detail.get() { [42UL] } else { [41UL] },
            (s, k) => shared_box(m, s, k, if k == 41 { 10 } else { 80 }, 60),
          )
        },
        _ => (),
      ),
    )
    motion_frame(m)
    let first = shared_rects(m)
    assert_eq(first.length(), 1)
    open.set(true)
    detail.set(true)
    motion_frame(m)
    assert_eq(shared_rects(m), if cross { [] } else { first })
    motion_frame(m, dt=100_000_000UL)
    assert_eq(shared_rects(m).length(), 1)
    assert_true(shared_rects(m) != first)
  }
}

///|
test "shared handoff measures across scroll positions and follows live scroll once" {
  let m = motion_fixture()
  m.node.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(240)).with_h(Pt(180)),
    overflow: Clip,
  })
  let keys = m.f.scope.signal([30UL])
  @signal.for_each_in(m.f.scope, m.node, () => keys.get(), (s, k) => {
    shared_box(m, s, k, 0, 60, top=if k == 30 { 40 } else { 140 })
  })
  let filler = @signal.NodeHandle::box(m.node.scope(), m.f.scene(), 99UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(400)),
    flex_shrink: 0,
  })
  assert_true(m.node.append(filler))
  motion_frame(m)
  let scene = m.f.scene()
  scene.set_scroll_offset(m.node.id(), 0, 20)
  scene.mark_dirty(@engine.dirty_paint)
  motion_frame(m)
  assert_eq(shared_rects(m)[0].1, 20)
  scene.set_scroll_offset(m.node.id(), 0, 60)
  keys.set([31UL])
  motion_frame(m)
  assert_eq(shared_rects(m)[0].1, 20)
  scene.set_scroll_offset(m.node.id(), 0, 70)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(shared_rects(m)[0].1, 40)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(shared_rects(m)[0].1, 70)
  motion_idle(m)
}

///|
test "shared target removed during Retry leaves no paint, reduced motion skips the handoff" {
  for still in [true, false] {
    let m = motion_fixture(reduced=still)
    let keys = m.f.scope.signal([30UL])
    @signal.for_each_in(m.f.scope, m.f.root, () => keys.get(), (s, k) => {
      shared_box(m, s, k, if k == 30 { 0 } else { 120 }, 60)
    })
    motion_frame(m)
    keys.set([31UL])
    motion_frame(m)
    if still {
      assert_eq(shared_rects(m)[0].0, 120)
      motion_idle(m)
    } else {
      motion_frame(m, dt=50_000_000UL, result=Retry)
      keys.set([])
      assert_true(motion_begin(m) is HeldForRetry)
      m.f.driver.on_submit_result_ext(Accepted)
      assert_eq(shared_rects(m)[0].0, 60)
      motion_frame(m)
      assert_true(shared_rects(m).is_empty())
      motion_idle(m)
    }
  }
}

///|
test "shared resize keeps one destination text shape and scale under its changing clip" {
  let m = motion_fixture()
  let keys = m.f.scope.signal([30UL])
  @signal.for_each_in(m.f.scope, m.f.root, () => keys.get(), (s, k) => {
    let node = shared_box(m, s, k, 0, if k == 30 { 50 } else { 150 })
    node.append(@signal.NodeHandle::text(s, m.f.scene(), k + 100UL, "NB 482"))
    |> ignore
    node
  })
  motion_frame(m)
  keys.set([31UL])
  let shapes = fn() raise {
    let packet = @engine.decode_packet(m.ext.last_accepted().unwrap().0)
    packet.cmds.filter(cmd => cmd is DrawShape(_, _, _, _, _, _, _, _))
  }
  motion_frame(m)
  let first = shapes()
  assert_false(first.is_empty())
  motion_frame(m, dt=50_000_000UL)
  assert_eq(shapes(), first)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(shapes(), first)
  motion_idle(m)
}

///|
test "a returning key without glide only borrows motion until the handoff settles" {
  let m = motion_fixture()
  let nodes = []
  let show = m.f.scope.signal(true)
  @signal.show_in(m.f.scope, m.f.root, () => show.get(), sc => {
    let row = leaving_row(m, sc, 30UL, 0)
    nodes.push(row)
    row
  })
  motion_frame(m)
  show.set(false)
  motion_frame(m)
  motion_frame(m, dt=50_000_000UL)
  show.set(true)
  motion_frame(m)
  motion_frame(m, dt=100_000_000UL)
  assert_true(m.ext.glide(nodes[1], Timed(100, Linear), shared=77UL))
}

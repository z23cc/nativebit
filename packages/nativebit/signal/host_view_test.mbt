///|
priv struct FakeViews {
  d : @signal.SceneDriver
  root : @signal.NodeHandle
  views : @signal.HostViews
  ext : @signal.WorkbenchExt
  made : Array[@signal.HostViewId]
  destroyed : Array[@signal.HostViewId]
  changes : Array[Bool]
  enters : Array[@signal.HostDirection?]
  released : Array[@signal.HostViewId]
  factory : @signal.HostViewFactory
}

///|
fn fake_views(
  layers~ : Bool = false,
  session~ : UInt64 = 5UL,
  initial~ : @signal.HostReadiness = Ready(true),
  opacity~ : Bool = true,
  rounds~ : Int32 = 9,
  caps~ : UInt32 = @engine.host_cap_all,
) -> FakeViews {
  let (d, root) = if layers {
    layered()
  } else {
    let (driver, main, _) = canvas_window()
    (driver, main)
  }
  let ext = @signal.WorkbenchExt::new(d, host_caps=caps, metrics_gen=() => 9U)
  let views = ext
    .install_host_views(session~, window=7UL, opacity~, rounds~)
    .unwrap()
  let made = []
  let destroyed = []
  let changes = []
  let enters = []
  let released = []
  let factory : @signal.HostViewFactory = {
    create: id => {
      made.push(id)
      initial
    },
    suspend: (_, v) => changes.push(v),
    enter: (_, dir) => enters.push(dir),
    destroy: id => destroyed.push(id),
    give_up: id => released.push(id),
  }
  { d, root, ext, views, made, destroyed, changes, enters, released, factory, }
}

///|
fn FakeViews::add(
  f : FakeViews,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> @signal.NodeHandle {
  f.views.host_view(sc, parent, key, f.factory, label="Map", radius=3.0, layout={
    ..canvas_box(40.0, 20.0),
    flex_shrink: 0.0,
  }).0
}

///|
test "host refusal preserves the accepted scene and restages current placements" {
  let f = fake_views()
  let a = f.add(f.root.scope(), f.root, 2UL)
  let scale = f.root.scope().signal(1.0)
  f.ext.bind_zoom(a, () => (scale.get(), 0.0, 0.0))
  assert_true(canvas_frame(f.d) is Staged(_))
  let first = f.views.accepted().unwrap()
  assert_eq(first.placements[0].box.bounds.w, 40.0)
  scale.set(1.5)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let result = f.d.frame_ext(shaper, submit=bytes => {
    let staged = f.views.staged().unwrap()
    let packet = f.d.staged_ext_packet().unwrap()
    let decoded = try! @engine.decode_packet(packet.base)
    try! assert_eq(packet.base, bytes)
    try! assert_eq(staged.metrics_gen, 9U)
    try! assert_eq(staged.frame_id, decoded.header.frame_id)
    let box = staged.placements[0].box
    try! assert_eq(box.bounds.w, 60.0)
    try! assert_eq(box.zoom, 1.5)
    try! assert_true(decoded.cmds[box.command] is DrawQuadRange(_, 1U))
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_true(f.views.staged() is None)
  assert_eq(f.views.accepted().unwrap().frame_id, first.frame_id)
  scale.set(2.0)
  let second = f.d.frame_ext(shaper, submit=_ => {
    try! assert_eq(f.views.staged().unwrap().placements[0].box.bounds.w, 80.0)
    NeedFull
  })
  assert_true(second is Staged(NeedFull))
  assert_true(f.views.staged() is None)
  assert_eq(f.views.accepted().unwrap().frame_id, first.frame_id)
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  assert_eq(f.views.accepted().unwrap().placements[0].box.bounds.w, 80.0)
}

///|
test "a picture in a window with a host view is painted in the frame that places the view" {
  let f = fake_views()
  let port = @engine.MockPixelPort::new()
  f.d.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let level = f.root.scope().signal(7)
  let node = @signal.NodeHandle::box(
    f.root.scope(),
    f.d.scene(),
    3UL,
    layout=canvas_box(8, 8),
  )
  assert_true(f.root.append(node))
  let paints = Ref(0)
  f.d.bind_canvas(node, size => {
    paints.val += 1
    level.get() |> ignore
    size.buffer()
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  let result = f.d.frame_ext(shaper, submit=_ => {
    try! assert_eq(port.upload_count(), 1)
    try! assert_true(f.d.scene().node_surface(node.id()) is Some(_))
    let table = f.views.staged().unwrap()
    let packet = try! @engine.decode_packet(
      f.d.staged_ext_packet().unwrap().base,
    )
    try! assert_eq(table.frame_id, packet.header.frame_id)
    try! assert_true(
      packet.cmds[table.placements[0].box.command] is DrawQuadRange(_, 1U),
    )
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  assert_eq((paints.val, port.upload_count()), (1, 1))
  level.set(8)
  canvas_frame(f.d) |> ignore
  assert_eq(port.upload_count(), 2)
}

///|
/// The window has a hole where the view is, and would blur nothing but black.
test "a box that would blur a host view is flat" {
  let f = fake_views()
  let port = @engine.MockPixelPort::new()
  f.d.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  f.ext.set_host_caps(383U)
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let panel = @signal.NodeHandle::box(
    f.root.scope(),
    f.d.scene(),
    3UL,
    layout=canvas_box(40, 20),
  )
  assert_true(f.root.append(panel))
  panel.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), backdrop_blur_pt: 1, })
  })
  let down = f.root.scope().signal(0.0)
  f.ext.bind_zoom(panel, () => (1.0, 0.0, down.get()))
  // It reads three pixels beyond its box.
  for case in [(0.0, 0, 1), (2.0, 0, 1), (3.0, 1, 0), (-20.0, 0, 1)] {
    let (y, drawn, refused) = case
    down.set(y)
    canvas_frame(f.d) |> ignore
    let cost = f.d.blur_cost()
    assert_eq((cost.drawn, cost.refused), (drawn, refused))
    assert_eq(f.views.accepted().unwrap().placements.length(), 1)
  }
}

///|
test "scroll and rounded ancestor clips use the same device pixels as drawing" {
  let f = fake_views()
  let clip = picture_scroller(f.d, f.root)
  clip.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(6.0),
      opacity: 0.5,
    })
  })
  f.d.scene().set_control_flags(clip.id(), @engine.ctrl_clip_rounded) |> ignore
  let node = f.add(f.root.scope(), clip, 2UL)
  canvas_frame(f.d, scale=2.0) |> ignore
  assert_eq(f.views.accepted().unwrap().placements.length(), 0)
  f.d.scene().set_scroll_offset(clip.id(), 0.0, 10.0)
  canvas_frame(f.d, scale=2.0) |> ignore
  let row = f.views.accepted().unwrap().placements[0]
  assert_eq(row.id.node, node.id())
  assert_eq(row.box.opacity, 0.5)
  assert_eq(row.box.bounds.h, 40.0)
  assert_eq(row.box.scissor.h, 20.0)
  assert_eq(row.box.rounds.length(), 2)
  assert_eq(row.box.rounds[0].1.tl, 12.0)
  assert_eq(row.box.rounds[1].1.tl, 6.0)
}

///|
test "paint order isolates a host command and an overlapping lower host falls back" {
  let f = fake_views()
  let a = f.add(f.root.scope(), f.root, 2UL)
  let b = f.add(f.root.scope(), f.root, 3UL)
  canvas_frame(f.d) |> ignore
  let rows = f.views.accepted().unwrap().placements
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].id.node, a.id())
  assert_eq(rows[1].id.node, b.id())
  assert_true(rows[0].box.command < rows[1].box.command)
  let delta = rows[0].box.bounds.y - rows[1].box.bounds.y
  f.ext.bind_zoom(b, () => (1.0, 0.0, delta.to_double()))
  canvas_frame(f.d) |> ignore
  let shown = f.views.accepted().unwrap().placements
  assert_eq(shown.length(), 1)
  assert_eq(shown[0].id.node, b.id())
  assert_eq(f.views.state(f.made[0]), Some(Failed(Overlap)))
}

///|
test "an unmounted view stops callbacks before the covering frame releases it" {
  let f = fake_views()
  let scope = f.root.scope().child()
  f.add(scope, f.root, 2UL) |> ignore
  canvas_frame(f.d) |> ignore
  let first = f.made[0]
  assert_true(f.views.with_live(first, () => scope.dispose()))
  assert_false(f.views.with_live(first, () => abort("stale")))
  assert_true(f.destroyed.is_empty())
  let result = f.d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    try! assert_eq(f.views.staged().unwrap().placements.length(), 0)
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_true(f.destroyed.is_empty())
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  assert_eq(f.destroyed, [first])
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  assert_true(first != f.made[1])
  assert_false(f.views.with_live(first, () => abort("old generation")))
  let other = fake_views(session=6UL)
  other.add(other.root.scope(), other.root, 2UL) |> ignore
  assert_false(other.views.with_live(first, () => abort("old session")))
}

///|
test "destroying a window inside a host callback waits for its outer return" {
  let f = fake_views()
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let id = f.made[0]
  canvas_frame(f.d) |> ignore
  let events = []
  assert_true(
    f.views.with_live(id, () => {
      f.d.set_frame_ext(None) |> ignore
      events.push(f.destroyed.length())
      if f.views.with_live(id, () => ()) {
        abort("reentered a closed window")
      }
    }),
  )
  assert_eq(events, [0])
  assert_eq(f.destroyed, [id])
  assert_true(f.views.accepted() is None)
  f.root.scope().dispose()
  assert_eq(f.destroyed, [id])
}

///|
test "unsupported factory and an unused host hook keep ordinary opaque bytes" {
  fn frame(enabled : Bool, rounded : Bool) {
    let (d, root, _) = canvas_window()
    let ext = @signal.WorkbenchExt::new(d, host_caps=@engine.host_cap_all)
    if enabled {
      ext.install_host_views(session=1UL, window=1UL) |> ignore
    } else {
      ext.install() |> ignore
    }
    let parent = if rounded {
      let clip = picture_scroller(d, root)
      clip.bind_paint(() => {
        Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(4.0), })
      })
      clip.bind_control_flags(() => @engine.ctrl_clip_rounded)
      clip
    } else {
      root
    }
    let leaf = image_box(d, root.scope(), 2UL)
    leaf.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(24, 32, 64), })
    })
    parent.append(leaf) |> ignore
    canvas_frame(d) |> ignore
    if d.staged_ext_packet() is Some(packet) {
      (packet.base, packet.sidecar)
    } else {
      (d.staged_packet().unwrap(), None)
    }
  }
  assert_eq(frame(false, false), frame(true, false))
  let clipped = frame(false, true)
  assert_true(clipped.1 is Some(bytes) && bytes.length() > 0)
  assert_eq(clipped, frame(true, true))
  let f = fake_views(initial=Failed(Unsupported))
  let node = f.add(f.root.scope(), f.root, 3UL)
  canvas_frame(f.d) |> ignore
  assert_true(f.views.accepted().unwrap().placements.is_empty())
  assert_eq(f.views.state(f.made[0]), Some(Failed(Unsupported)))
  f.check_group(node)
}

///|
fn FakeViews::check_group(
  f : FakeViews,
  node : @signal.NodeHandle,
) -> Unit raise {
  let (nodes, _) = ax_view(f.d.encode_ax_packet_v7(1U).unwrap())
  let group = nodes[ax_find(nodes, node.id())]
  assert_eq(group.role, 1U)
  assert_eq(group.label, "Map")
  assert_eq(group.packed, f.made[0].ax_id())
}

///|
test "asynchronous readiness crosses refusal but cannot revive an unmounted view" {
  let f = fake_views(initial=Creating)
  let sc = f.root.scope().child()
  let n = f.add(sc, f.root, 2UL)
  let id = f.made[0]
  canvas_frame(f.d) |> ignore
  f.check_group(n)
  assert_eq(f.views.state(id), Some(Creating))
  assert_true(f.views.accepted().unwrap().placements.is_empty())
  canvas_frame(f.d, answer=NeedFull) |> ignore
  assert_true(f.views.report(id, Ready(true)))
  canvas_frame(f.d, answer=NeedFull) |> ignore
  assert_true(f.views.accepted().unwrap().placements.is_empty())
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.accepted().unwrap().placements.length(), 1)
  assert_eq(f.views.state(id), Some(Ready))
  f.check_group(n)
  sc.dispose()
  assert_false(f.views.report(id, Ready(true)))
  canvas_frame(f.d) |> ignore
  assert_eq(f.destroyed, [id])
  let g = fake_views(initial=Creating)
  let other = g.root.scope().child()
  g.add(other, g.root, 4UL) |> ignore
  other.dispose()
  assert_false(g.views.report(g.made[0], Ready(true)))
  assert_eq(g.destroyed, g.made)
}

///|
test "readiness reported during submit leaves the current placeholder intact" {
  let f = fake_views(initial=Creating)
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let result = f.d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    try! assert_true(f.views.report(f.made[0], Ready(false)))
    try! assert_true(f.views.staged().unwrap().placements.is_empty())
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_true(f.views.accepted().unwrap().placements.is_empty())
  assert_eq(f.views.state(f.made[0]), Some(Creating))
  assert_true(f.d.ext_needs_frame())
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.accepted().unwrap().placements.length(), 1)
}

///|
test "only accepted visibility and window hiding change suspension" {
  let f = fake_views()
  let sc = f.root.scope()
  let n = f.add(sc, f.root, 2UL)
  let visible = sc.signal(true)
  n.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if visible.get() {
        1.0
      } else {
        0.0
      },
      bg: @nb.Color::rgb(1, 2, 3),
    })
  })
  canvas_frame(f.d) |> ignore
  visible.set(false)
  canvas_frame(f.d, answer=Retry) |> ignore
  assert_eq(f.changes, [])
  assert_true(canvas_frame(f.d, answer=NeedFull) is Staged(NeedFull))
  assert_eq(f.changes, [])
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.state(f.made[0]), Some(Suspended))
  f.check_group(n)
  f.d.set_occluded(true)
  visible.set(true)
  f.d.set_occluded(false)
  canvas_frame(f.d) |> ignore
  assert_eq(f.changes, [true, false])
  f.d.set_occluded(true)
  f.d.set_occluded(true)
  f.d.set_occluded(false)
  canvas_frame(f.d, answer=Retry) |> ignore
  assert_eq(f.changes, [true, false, true])
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  assert_eq(f.changes, [true, false, true, false])
  n.bind_layout(() => canvas_box(0.0, 0.0))
  canvas_frame(f.d) |> ignore
  assert_eq(f.changes, [true, false, true, false, true])
}

///|
test "interaction removes later interactive bounds and preserves rounded corners" {
  let f = fake_views()
  let sc = f.root.scope()
  f.add(sc, f.root, 2UL) |> ignore
  let overlay = @signal.NodeHandle::box(
    sc,
    f.d.scene(),
    3UL,
    layout=canvas_box(14.0, 20.0),
  )
  overlay.bind_control_flags(() => @engine.ctrl_pointer_barrier)
  f.root.append(overlay) |> ignore
  f.ext.bind_zoom(overlay, () => (1.0, 0.0, -20.0))
  canvas_frame(f.d) |> ignore
  let p = f.views.accepted().unwrap().placements[0]
  assert_eq(p.box.subtract.length(), 1)
  assert_false(p.contains(6.0, 8.0))
  assert_true(p.contains(20.0, 8.0))
  assert_false(p.contains(39.9, 0.1))
}

///|
test "a turned host view keeps its placeholder, and what is turned above one takes its upright box" {
  let caps = @engine.host_cap_all | @engine.host_cap_turn
  let turn : @engine.TransformStyle = {
    ..@engine.TransformStyle::default(),
    rotate: 90.0,
  }
  let f = fake_views(caps~)
  let page = @signal.NodeHandle::box(
    f.root.scope(),
    f.d.scene(),
    2UL,
    layout=canvas_box(100.0, 60.0),
  )
  f.root.append(page) |> ignore
  f.add(f.root.scope(), page, 3UL) |> ignore
  let on = f.root.scope().signal(false)
  f.ext.bind_transform(page, () => {
    if on.get() {
      turn
    } else {
      @engine.TransformStyle::default()
    }
  })
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.state(f.made[0]), Some(Ready))
  on.set(true)
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.state(f.made[0]), Some(Failed(NonAxisAligned)))
  assert_true(f.views.accepted().unwrap().placements.is_empty())
  let g = fake_views(caps~)
  let sc = g.root.scope()
  g.add(sc, g.root, 2UL) |> ignore
  let overlay = @signal.NodeHandle::box(sc, g.d.scene(), 3UL, layout={
    ..canvas_box(20.0, 4.0),
    margin_t: -12.0,
    margin_b: 8.0,
    overflow: Clip,
  })
  // It reaches past the box that clips it.
  let barrier = @signal.NodeHandle::box(sc, g.d.scene(), 4UL, layout={
    ..canvas_box(40.0, 4.0),
    margin_l: -10.0,
    flex_shrink: 0.0,
  })
  barrier.bind_control_flags(() => @engine.ctrl_pointer_barrier)
  overlay.append(barrier) |> ignore
  g.root.append(overlay) |> ignore
  g.ext.bind_transform(overlay, () => turn)
  canvas_frame(g.d) |> ignore
  // Laid out from (0, 8) to (20, 12), shown from (8, 0) to (12, 20).
  let p = g.views.accepted().unwrap().placements[0]
  // The box itself, which can scroll, and the barrier.
  assert_eq(p.box.subtract.length(), 2)
  for cut in p.box.subtract {
    assert_eq(cut.scissor, @nb.Rect::new(8.0, 0.0, 4.0, 20.0))
  }
  assert_true(p.contains(5.0, 10.0))
  assert_false(p.contains(10.0, 3.0))
}

///|
test "a host reports why a visible node kept its placeholder" {
  assert_eq(@engine.host_transform(1.0, 1.0, 0.1, 0.0), NonAxisAligned)
  assert_eq(@engine.host_transform(0.0, 0.0, 1.0, -1.0), NonAxisAligned)
  let f = fake_views(rounds=0)
  let n = f.add(f.root.scope(), f.root, 2UL)
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.state(f.made[0]), Some(Failed(Clip)))
  f.ext.bind_transform(n, () => {
    ..@engine.TransformStyle::default(),
    scale_y: 2.0,
  })
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.state(f.made[0]), Some(Failed(NonUniformScale)))
  let g = fake_views(opacity=false)
  let v = g.add(g.root.scope(), g.root, 4UL)
  v.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: 0.5,
      bg: @nb.Color::rgb(1, 2, 3),
    })
  })
  canvas_frame(g.d) |> ignore
  assert_eq(g.views.state(g.made[0]), Some(Failed(Opacity)))
  assert_true(g.views.accepted().unwrap().placements.is_empty())
}

///|
test "both tab directions cross a view once and skip an empty native subtree" {
  let f = fake_views()
  let sc = f.root.scope()
  let before = image_box(f.d, sc, 4UL)
  before.bind_control_flags(() => @engine.ctrl_focusable)
  f.root.append(before) |> ignore
  let a = f.add(sc, f.root, 2UL)
  f.add(sc, f.root, 3UL) |> ignore
  f.views.report(f.made[1], Ready(false)) |> ignore
  let after = image_box(f.d, sc, 5UL)
  after.bind_control_flags(() => @engine.ctrl_focusable)
  f.root.append(after) |> ignore
  canvas_frame(f.d) |> ignore
  assert_true(f.d.focus_id(before.id()))
  f.views.tab(Forward)
  assert_eq(f.d.scene().focused_id(), a.id())
  assert_true(f.views.leave(f.made[0], Forward))
  assert_eq(f.d.scene().focused_id(), after.id())
  f.views.tab(Backward)
  assert_true(f.views.leave(f.made[0], Backward))
  assert_eq(f.d.scene().focused_id(), before.id())
  assert_eq(f.enters, [Some(Forward), Some(Backward)])
}

///|
test "a scroll viewport above a host owns the wheel" {
  let f = fake_views()
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let clip = picture_scroller(f.d, f.root)
  let tail = @signal.NodeHandle::box(f.root.scope(), f.d.scene(), 12UL, layout={
    ..canvas_box(40, 20),
    flex_shrink: 0.0,
  })
  clip.append(tail) |> ignore
  f.ext.bind_zoom(clip, () => (1.0, 0.0, -20.0))
  canvas_frame(f.d) |> ignore
  assert_false(f.views.accepted().unwrap().placements[0].contains(8, 8))
}

///|
test "a later drag handler or pointer observer takes its own region" {
  for drag in [true, false] {
    let f = fake_views()
    f.add(f.root.scope(), f.root, 2UL) |> ignore
    let overlay = @signal.NodeHandle::box(
      f.root.scope(),
      f.d.scene(),
      3UL,
      layout=canvas_box(14, 20),
    )
    f.root.append(overlay) |> ignore
    if drag {
      assert_true(f.d.on_drag(overlay, _ => ()))
    } else {
      f.d.watch_pointer(overlay) |> ignore
    }
    f.ext.bind_zoom(overlay, () => (1.0, 0.0, -20.0))
    canvas_frame(f.d) |> ignore
    let row = f.views.accepted().unwrap().placements[0]
    assert_false(row.contains(8, 8))
    assert_true(row.contains(20, 8))
  }
}

///|
test "a modal or dismissing menu takes the whole press above the main view" {
  for modal in [true, false] {
    let f = fake_views(layers=true)
    let sc = f.d.root_scope()
    f.add(sc, f.root, 2UL) |> ignore
    let open = sc.signal(false)
    assert_true(
      f.d.show_layer(
        sc,
        () => open.get(),
        @signal.LayerSpec::new(30UL, modal~, dismiss_on_outside=!modal),
        (s, mount) => lbtn(f.d, s, mount, 31UL, 20) |> ignore,
        on_dismiss=_ => open.set(false),
      ),
    )
    canvas_frame(f.d) |> ignore
    let before = f.views.accepted().unwrap().placements[0]
    assert_true(before.contains(8, 8))
    open.set(true)
    let result = f.d.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=300,
      viewport_h=200,
      submit=_ => {
        try! assert_true(f.views.staged().unwrap().placements[0].box.inert)
        try! assert_false(
          f.views.staged().unwrap().placements[0].contains(8, 8),
        )
        Retry
      },
    )
    assert_true(result is Staged(Retry))
    assert_true(f.views.accepted().unwrap().placements[0].contains(8, 8))
    assert_true(canvas_frame(f.d) is Staged(Accepted))
    assert_false(f.views.accepted().unwrap().placements[0].contains(8, 8))
    if !modal {
      lclick_at(f.d, 8, 8)
      assert_false(open.peek())
      assert_eq(f.enters, [])
      canvas_frame(f.d) |> ignore
      assert_true(f.views.accepted().unwrap().placements[0].contains(8, 8))
    }
  }
}

///|
test "a ready view behind its first placeholder sleeps but a failed factory never does" {
  let f = fake_views(rounds=0)
  let n = f.add(f.root.scope(), f.root, 2UL)
  canvas_frame(f.d, answer=Retry) |> ignore
  assert_eq(f.changes, [])
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  assert_eq(f.changes, [true])
  n.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(1, 2, 3), })
  })
  canvas_frame(f.d) |> ignore
  assert_eq(f.changes, [true, false])
  assert_true(f.views.report(f.made[0], Failed(Unsupported)))
  canvas_frame(f.d) |> ignore
  assert_eq(f.changes, [true, false])
}

///|
test "a visible host command is independent of background paint" {
  let f = fake_views()
  let (n, _) = f.views.host_view(
    f.root.scope(),
    f.root,
    2UL,
    f.factory,
    label="Map",
    layout=canvas_box(40, 20),
    placeholder=@nb.Color::transparent(),
  )
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.accepted().unwrap().placements.length(), 1)
  n.bind_paint(() => None)
  canvas_frame(f.d) |> ignore
  assert_eq(f.views.accepted().unwrap().placements.length(), 1)
}

///|
test "programmatic focus enters exactly once" {
  let f = fake_views()
  let a = f.add(f.root.scope(), f.root, 2UL)
  canvas_frame(f.d) |> ignore
  assert_true(f.d.focus_id(a.id()))
  assert_true(f.d.focus_id(a.id()))
  assert_eq(f.enters, [None])
}

///|
test "app flags and host focusability survive each other's changes" {
  let f = fake_views()
  let n = f.add(f.root.scope(), f.root, 2UL)
  let extra = f.root.scope().signal(@engine.ctrl_pointer_barrier)
  n.bind_control_flags(() => extra.get())
  canvas_frame(f.d) |> ignore
  let owned = @engine.ctrl_focusable |
    @engine.ctrl_host_view |
    @engine.ctrl_clip_rounded |
    @engine.ctrl_pointer_barrier
  assert_eq(
    f.d.scene().control_flags_of(n.id()),
    owned | @engine.ctrl_pointer_barrier,
  )
  extra.set(@engine.ctrl_scroll_only)
  canvas_frame(f.d) |> ignore
  assert_eq(
    f.d.scene().control_flags_of(n.id()),
    owned | @engine.ctrl_scroll_only,
  )
  f.views.report(f.made[0], Ready(false)) |> ignore
  canvas_frame(f.d) |> ignore
  assert_eq(
    f.d.scene().control_flags_of(n.id()),
    @engine.ctrl_host_view |
    @engine.ctrl_clip_rounded |
    @engine.ctrl_scroll_only |
    @engine.ctrl_pointer_barrier,
  )
}

///|
test "a native click synchronizes focus without echo and a field press releases it" {
  let f = fake_views()
  let a = f.add(f.root.scope(), f.root, 2UL)
  let field = image_box(f.d, f.root.scope(), 3UL)
  field.bind_control_flags(() => {
    @engine.ctrl_focusable | @engine.ctrl_text_input
  })
  f.root.append(field) |> ignore
  canvas_frame(f.d) |> ignore
  let id = f.made[0]
  assert_true(f.views.native_focus(id))
  assert_eq(f.d.scene().focused_id(), a.id())
  assert_eq(f.enters, [])
  lclick(f.d, field)
  assert_eq(f.d.scene().focused_id(), field.id())
  assert_eq(f.released, [id])
  assert_eq(f.enters, [])
  f.d.push_key(@signal.KeyInput::key(@engine.vk_tab, mods=@engine.mod_shift))
  |> ignore
  assert_eq(f.enters, [Some(Backward)])
}

///|
test "a delayed ready while hidden sleeps until a placement is accepted" {
  let f = fake_views(initial=Creating)
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  canvas_frame(f.d) |> ignore
  f.d.set_occluded(true)
  assert_true(f.views.report(f.made[0], Ready(true)))
  assert_eq(f.changes, [true])
  f.d.set_occluded(false)
  canvas_frame(f.d, answer=Retry) |> ignore
  assert_eq(f.changes, [true])
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  assert_eq(f.changes, [true, false])
}

///|
test "a disabled card above native content blocks the press" {
  let f = fake_views()
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let card = @signal.NodeHandle::box(
    f.root.scope(),
    f.d.scene(),
    3UL,
    layout=canvas_box(16, 20),
  )
  f.root.append(card) |> ignore
  card.bind_control_flags(() => @engine.ctrl_disabled)
  f.ext.bind_zoom(card, () => (1.0, 0.0, -20.0))
  canvas_frame(f.d) |> ignore
  let row = f.views.accepted().unwrap().placements[0]
  assert_false(row.contains(8, 8))
  assert_true(row.contains(24, 8))
}

///|
fn drag_over_child(disabled : Bool) -> Bool {
  let (d, root, _) = canvas_window()
  d.window_drag_region(root) |> ignore
  let child = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=canvas_box(40, 20),
  )
  root.append(child) |> ignore
  if disabled {
    child.bind_control_flags(() => @engine.ctrl_disabled)
  } else {
    d.watch_pointer(child) |> ignore
  }
  canvas_frame(d) |> ignore
  d
  .window_drag_rects()
  .unwrap()
  .iter()
  .any(r => r.x <= 8 && r.x + r.w > 8 && r.y <= 8 && r.y + r.h > 8)
}

///|
test "a disabled button alone leaves title bar dragging unchanged" {
  assert_true(drag_over_child(true))
}

///|
test "watching pointer position leaves the title bar draggable" {
  assert_true(drag_over_child(false))
}

///|
test "only native tab stop reenters once in traversal direction" {
  let f = fake_views()
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  canvas_frame(f.d) |> ignore
  let id = f.made[0]
  assert_true(f.views.native_focus(id))
  assert_true(f.views.leave(id, Forward))
  assert_true(f.views.leave(id, Backward))
  assert_eq(f.enters, [Some(Forward), Some(Backward)])
  assert_eq(f.released, [])
}

///|
test "synchronous creation while hidden sleeps before a frame exists" {
  let f = fake_views()
  f.d.set_occluded(true)
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  assert_eq(f.changes, [true])
  f.d.set_occluded(false)
  canvas_frame(f.d) |> ignore
  assert_eq(f.changes, [true, false])
}

///|
test "a later panel only subtracts the part inside this view" {
  let f = fake_views()
  let sc = f.root.scope()
  f.add(sc, f.root, 2UL) |> ignore
  let panel = @signal.NodeHandle::box(
    sc,
    f.d.scene(),
    3UL,
    layout=canvas_box(40, 20),
  )
  panel.bind_control_flags(() => @engine.ctrl_pointer_barrier)
  f.root.append(panel) |> ignore
  f.ext.bind_zoom(panel, () => (1, 30, -10))
  canvas_frame(f.d) |> ignore
  let p = f.views.accepted().unwrap().placements[0]
  let cut = p.box.subtract[0].scissor
  assert_eq((cut.x, cut.y, cut.w, cut.h), (30, 10, 10, 10))
}

///|
test "closing a menu or modal restores the focused native view" {
  for modal in [true, false] {
    for autofocus in [true, false] {
      let f = fake_views(layers=true)
      let sc = f.d.root_scope()
      let a = f.add(sc, f.root, 2UL)
      let open = sc.signal(false)
      f.d.show_layer(
        sc,
        () => open.get(),
        @signal.LayerSpec::new(
          30UL,
          modal~,
          autofocus~,
          restore_focus=true,
          dismiss_on_outside=!modal,
        ),
        (s, mount) => lbtn(f.d, s, mount, 31UL, 20) |> ignore,
        on_dismiss=_ => open.set(false),
      )
      |> ignore
      canvas_frame(f.d) |> ignore
      f.views.native_focus(f.made[0]) |> ignore
      open.set(true)
      canvas_frame(f.d) |> ignore
      canvas_frame(f.d) |> ignore
      assert_eq(f.released, [f.made[0]])
      assert_false(f.views.native_focus(f.made[0]))
      open.set(false)
      canvas_frame(f.d) |> ignore
      canvas_frame(f.d) |> ignore
      assert_eq(f.d.scene().focused_id(), a.id())
      assert_eq(f.enters, [None])
    }
  }
}

///|
test "a native click proves a newly enabled tab stop" {
  let f = fake_views(initial=Ready(false))
  let n = f.add(f.root.scope(), f.root, 2UL)
  canvas_frame(f.d) |> ignore
  assert_true(f.views.native_focus(f.made[0]))
  lclick_at(f.d, 250, 150)
  assert_eq(f.d.scene().focused_id(), n.id())
  assert_eq(f.enters, [])
}

///|
test "a native leaf without a tab stop still excludes title bar drag" {
  let f = fake_views(initial=Ready(false))
  f.d.window_drag_region(f.root) |> ignore
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  canvas_frame(f.d) |> ignore
  assert_false(
    f.d
    .window_drag_rects()
    .unwrap()
    .iter()
    .any(r => r.x <= 8 && r.x + r.w > 8 && r.y <= 8 && r.y + r.h > 8),
  )
}

///|
test "a native press closes outside listeners without arming a scene click" {
  let f = fake_views()
  f.add(f.root.scope(), f.root, 2UL) |> ignore
  let other = image_box(f.d, f.root.scope(), 3UL)
  f.root.append(other) |> ignore
  let calls = Ref(0)
  f.d.on_press_outside(other, () => {
    calls.val += 1
    true
  })
  |> ignore
  canvas_frame(f.d) |> ignore
  f.views.observe_press(8, 8)
  assert_eq(calls.val, 1)
  assert_eq(f.enters, [])
}

///|
test "tab does not land on an inert child behind a dismissing menu" {
  let f = fake_views(layers=true)
  let sc = f.d.root_scope()
  let node = f.add(sc, f.root, 2UL)
  f.d.show_layer(
    sc,
    () => true,
    @signal.LayerSpec::new(30UL, dismiss_on_outside=true, autofocus=false),
    (s, mount) => lbtn(f.d, s, mount, 31UL, 20) |> ignore,
  )
  |> ignore
  canvas_frame(f.d) |> ignore
  canvas_frame(f.d) |> ignore
  f.views.tab(Forward)
  assert_true(f.d.scene().focused_id().is_present())
  assert_false(f.d.scene().focused_id() == node.id())
  assert_eq(f.enters, [])
}

///|
test "a page can queue its first load while the host controller is creating" {
  let f = fake_views(initial=Creating)
  let sc = f.root.scope().child()
  let mounted = Ref(false)
  let page = @signal.WebPage::new(sc, {
    capabilities: {
      ..@signal.WebCapabilities::desktop(),
      document_messages: false,
    },
    factory: f.factory,
    origin: "",
    mount: (_, _) => {
      mounted.val = true
      true
    },
    close: () => mounted.val = false,
    command: _ => mounted.val,
  }).unwrap()
  f.views.host_view(
    sc,
    f.root,
    7UL,
    page.factory(),
    label="Page",
    layout=@engine.LayoutStyle::default().with_w(Pt(90)).with_h(Pt(52)),
  )
  |> ignore
  assert_true(page.inline_html("Report"))
  sc.dispose()
  assert_false(mounted.val)
}

///|
test "window points of a drag find the drop target on Move and on Up alike" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let grip = f.add(11UL, zoom_box(100.0, 20.0))
  let target = f.add(12UL, zoom_box(100.0, 20.0))
  let over = []
  f.driver.on_drag(grip, e => {
    let path = f.driver.drop_path(e.window_x, e.window_y)
    over.push((path.contains(target.id()), e.window_y, e.y))
  })
  |> ignore
  f.frame()
  f.driver.push_pointer(70.0, 60.0, Down)
  f.driver.push_pointer(70.0, 100.0, Move)
  f.driver.push_pointer(70.0, 100.0, Up)
  assert_eq(over, [
    (false, 60.0, 35.0),
    (true, 100.0, 55.0),
    (true, 100.0, 55.0),
  ])
}

///|
test "a press is read with the zoom on screen, and keeps it while the zoom changes under it" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let grip = f.add(11UL, zoom_box(100.0, 20.0))
  let seen = []
  f.driver.on_drag(grip, e => seen.push((e.start_x - e.rect.x, e.x - e.start_x)))
  |> ignore
  f.frame()
  let scene = f.driver.scene()
  scene.set_node_zoom(f.page.id(), 3.0, 10.0, 20.0) |> ignore
  f.driver.push_pointer(110.0, 60.0, Down)
  assert_eq(seen, [(30.0, 0.0)])
  f.frame()
  f.driver.push_pointer(130.0, 60.0, Move)
  f.driver.push_pointer(130.0, 60.0, Up)
  assert_eq(seen, [(30.0, 0.0), (30.0, 10.0), (30.0, 10.0)])
}

///|
test "a gesture begun in a scroller stays there when the pointer leaves it, momentum included" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let heard = []
  f.driver.on_wheel(f.page, e => {
    heard.push(e.dy)
    true
  })
  |> ignore
  let list = f.add(11UL, { ..zoom_box(100.0, 50.0), overflow: Clip, })
  list.append(
    @signal.NodeHandle::box(
      f.scope,
      f.driver.scene(),
      12UL,
      layout=zoom_box(100.0, 200.0),
    ),
  )
  |> ignore
  f.frame()
  let d = f.driver
  // A finger that only touches chooses nobody yet.
  d.push_scroll(50.0, 150.0, 0.0, 0.0, phase=Began) |> ignore
  d.push_scroll(50.0, 40.0, 0.0, 5.0, phase=Changed) |> ignore
  d.push_scroll(50.0, 150.0, 0.0, 6.0, phase=Changed) |> ignore
  d.push_scroll(50.0, 150.0, 0.0, 7.0, momentum=Changed) |> ignore
  assert_eq(d.scene().scroll_offset(list.id()).unwrap().1, 18.0)
  assert_true(heard.is_empty())
  d.push_scroll(50.0, 150.0, 0.0, 8.0, phase=Began) |> ignore
  assert_eq(heard, [8.0])
}

///|
test "a gesture whose handler is gone moves nothing, and the next one starts anew" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let sc = f.scope.child()
  let sub = @signal.NodeHandle::box(
    sc,
    f.driver.scene(),
    45UL,
    layout=zoom_box(120.0, 80.0),
  )
  f.page.append(sub) |> ignore
  let inner = Ref(0)
  let outer = Ref(0)
  f.driver.on_wheel(sub, _ => {
    inner.val += 1
    true
  })
  |> ignore
  f.driver.on_wheel(f.page, _ => {
    outer.val += 1
    true
  })
  |> ignore
  f.frame()
  f.driver.push_scroll(60.0, 50.0, 0.0, 5.0, phase=Began) |> ignore
  sc.dispose()
  f.frame()
  f.driver.push_scroll(60.0, 50.0, 0.0, 5.0, phase=Changed) |> ignore
  assert_eq((inner.val, outer.val), (1, 0))
  f.driver.push_scroll(60.0, 50.0, 0.0, 5.0, phase=Began) |> ignore
  assert_eq((inner.val, outer.val), (1, 1))
}

///|
test "a wheel over a zoom comes in the points of whoever gets it, a scroller or a handler" {
  let f = zoom_fx(() => (2.0, 0.0, 0.0))
  let list = f.add(11UL, { ..zoom_box(100.0, 50.0), overflow: Clip, })
  let row = @signal.NodeHandle::box(
    f.scope,
    f.driver.scene(),
    12UL,
    layout=zoom_box(100.0, 200.0),
  )
  list.append(row) |> ignore
  let heard = []
  f.driver.on_wheel(f.page, e => {
    heard.push((e.x, e.y, e.dy))
    true
  })
  |> ignore
  f.frame()
  let top = () => f.ext.presented_rect(row).unwrap().y
  let y = top()
  f.driver.push_scroll(50.0, 40.0, 0.0, 10.0, phase=Began) |> ignore
  f.frame()
  assert_eq(top() - y, -10.0)
  f.driver.push_scroll(60.0, 170.0, 0.0, 10.0, phase=Began) |> ignore
  assert_eq(heard, [(10.0, 70.0, 5.0)])
}

///|
test "a transform takes the zoom of its node away, and the zoom can be set again" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let box = f.add(11UL, zoom_box(40.0, 20.0))
  f.frame()
  let scene = f.driver.scene()
  let widths = () => {
    (
      scene.window_rect(box.id()).unwrap().w,
      f.ext.presented_rect(box).unwrap().w,
    )
  }
  assert_eq(widths(), (80.0, 80.0))
  scene.set_node_transform(f.page.id(), @engine.TransformStyle::default(), [])
  |> ignore
  f.frame()
  assert_eq(widths(), (40.0, 40.0))
  assert_true(scene.set_node_zoom(f.page.id(), 2.0, 10.0, 20.0))
  f.frame()
  assert_eq(widths(), (80.0, 80.0))
}

///|
test "a handler of a node disabled just before the wheel is not called" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL, layout=zoom_box(300.0, 300.0)).unwrap()
  let sc = root.scope()
  let on = sc.signal(true)
  let node = @signal.NodeHandle::box(
    sc,
    d.scene(),
    2UL,
    layout=zoom_box(180.0, 160.0),
  )
  root.append(node) |> ignore
  node.bind_control_flags(() => {
    if on.get() {
      0U
    } else {
      @engine.ctrl_disabled
    }
  })
  let n = Ref(0)
  d.on_wheel(node, _ => {
    n.val += 1
    true
  })
  |> ignore
  watch_frame(d, 1UL)
  on.set(false)
  d.push_scroll(50.0, 50.0, 0.0, 5.0) |> ignore
  assert_eq(n.val, 0)
}

///|
test "a press where a zoomed anchor was laid out but is not shown is outside its layer" {
  let f = zoom_fx(() => (2.0, 120.0, 0.0))
  let trigger = f.add(30UL, zoom_box(40.0, 20.0))
  f.driver.show_layer(
    f.scope,
    () => true,
    @signal.LayerSpec::new(
      31UL,
      anchor_key=30UL,
      placement=BottomStart,
      gap_pt=4.0,
      dismiss_on_outside=true,
    ),
    (_, mount) => mount.write_layout(zoom_box(30.0, 10.0)) |> ignore,
  )
  |> ignore
  f.frame()
  let scene = f.driver.scene()
  assert_eq(scene.window_rect(trigger.id()).unwrap().x, 160.0)
  assert_true(
    scene.check_outside_click_accepted(45.0, 35.0) is DismissOutside(_, _, _),
  )
  assert_false(
    scene.check_outside_click_accepted(170.0, 35.0) is DismissOutside(_, _, _),
  )
}

///|
test "text a transform moves into view inside a zoom is drawn" {
  let f = zoom_fx(() => (2.0, 0.0, 0.0))
  let node = @signal.NodeHandle::text(
    f.scope,
    f.driver.scene(),
    42UL,
    "Hello",
    layout={ ..zoom_box(100.0, 30.0), margin_l: 400.0, },
  )
  f.page.append(node) |> ignore
  let glyphs = fn() raise {
    let (base, _, _) = f.ext.last_accepted().unwrap()
    @engine.decode_packet(base).cmds.any(c => {
      c is DrawShape(_, _, _, _, _, _, _, _)
    })
  }
  f.frame()
  assert_false(glyphs())
  f.ext.bind_transform(node, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: -400.0,
  })
  f.frame()
  assert_eq(f.ext.presented_rect(node).unwrap().x, 40.0)
  assert_true(glyphs())
}

///|
test "without an extension a scroller keeps its gesture too, and points count from the node's corner" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL, layout=zoom_box(300.0, 300.0)).unwrap()
  let sc = root.scope()
  let add = (parent : @signal.NodeHandle, key, layout) => {
    let node = @signal.NodeHandle::box(sc, d.scene(), key, layout~)
    parent.append(node) |> ignore
    node
  }
  let page = add(root, 2UL, {
    ..zoom_box(200.0, 200.0),
    margin_l: 30.0,
    margin_t: 20.0,
  })
  let list = add(page, 3UL, { ..zoom_box(100.0, 50.0), overflow: Clip, })
  add(list, 4UL, zoom_box(100.0, 200.0)) |> ignore
  let heard = []
  d.on_wheel(page, e => {
    heard.push((e.x, e.y, e.dy))
    true
  })
  |> ignore
  let at = d.watch_pointer(page)
  watch_frame(d, 1UL)
  d.push_scroll(50.0, 40.0, 0.0, 5.0, precise=true, phase=Began) |> ignore
  d.push_scroll(50.0, 150.0, 0.0, 6.0, precise=true, phase=Changed) |> ignore
  d.push_scroll(50.0, 150.0, 0.0, 7.0, precise=true, momentum=Changed) |> ignore
  assert_eq(d.scene().scroll_offset(list.id()).unwrap().1, 18.0)
  assert_true(heard.is_empty())
  d.push_scroll(50.0, 150.0, 0.0, 8.0, precise=true, phase=Began) |> ignore
  assert_eq(heard, [(20.0, 130.0, 8.0)])
  d.push_pointer(50.0, 150.0, Move)
  assert_eq(at(), Some((20.0, 130.0)))
}

///|
test "a wheel across the only way a scroller moves goes to the handler around it" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let row = f.add(11UL, { ..zoom_box(100.0, 50.0), overflow: Clip, })
  row.append(
    @signal.NodeHandle::box(
      f.scope,
      f.driver.scene(),
      12UL,
      layout=zoom_box(300.0, 50.0),
    ),
  )
  |> ignore
  let heard = []
  f.driver.on_wheel(f.page, e => {
    heard.push(e.dy)
    true
  })
  |> ignore
  f.frame()
  f.driver.push_scroll(50.0, 40.0, 0.5, 5.0, phase=Began) |> ignore
  assert_eq(heard, [5.0])
  f.driver.push_scroll(50.0, 40.0, 5.0, 0.5, phase=Began) |> ignore
  assert_eq(heard, [5.0])
  assert_eq(f.driver.scene().scroll_offset(row.id()).unwrap().0, 5.0)
}

///|
test "watch_pointer reads the pointer in the points of a zoomed node" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let box = f.add(11UL, zoom_box(100.0, 20.0))
  let at = f.driver.watch_pointer(box)
  f.frame()
  // Shown at (50, 50).
  f.driver.push_pointer(70.0, 60.0, Move)
  assert_eq(at(), Some((10.0, 5.0)))
}

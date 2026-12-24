///|
/// A box of 200 by 200 points turned by `rotate`, and where the window shows a place of it.
fn turned_box(
  f : Fx,
  rotate : Float,
) -> (@signal.NodeHandle, (Float, Float) -> (Float, Float)) {
  let page = f.ui.surface(f.scope, f.root, layout={
    ..zoom_box_layout(200.0, 200.0),
    direction: Column,
    margin_l: 120.0,
    margin_t: 160.0,
  })
  f.driver
  .surface_ext()
  .bind_transform(page, () => {
    ..@engine.TransformStyle::default(),
    rotate,
    skew: rotate / 4.0,
  })
  let at = (x, y) => {
    let shown = f.scene().accepted_node(page.id()).unwrap()
    shown.window_point(x, y)
  }
  (page, at)
}

///|
test "a pointer meets the lines of a turned stroke layer, and none where they are cut off" {
  for rotate in ([0.0, 30.0, 90.0, 200.0] : Array[Float]) {
    let f = turning_fx()
    let (page, at) = turned_box(f, rotate)
    let layer = f.ui.strokes(
      f.scope,
      page,
      () => [across(20.0), across(40.0), across(95.0)],
      layout=zoom_box_layout(80.0, 80.0),
    )
    f.picture_frames()
    let hit = (x : Float, y : Float) => {
      let (x, y) = at(x, y)
      layer.hit_window(x, y)
    }
    for x in ([3.0, 40.0, 77.0] : Array[Float]) {
      assert_eq(hit(x, 20.0), Some(0), msg="\{rotate}")
      assert_eq(hit(x, 23.0), Some(0), msg="\{rotate}")
      assert_eq(hit(x, 30.0), None, msg="\{rotate}")
      assert_eq(hit(x, 40.0), Some(1), msg="\{rotate}")
      assert_eq(hit(x, 95.0), None, msg="\{rotate}")
    }
    assert_eq(hit(84.0, 20.0), None, msg="\{rotate}")
    assert_eq(layer.hit(40.0, 40.0), Some(1), msg="\{rotate}")
  }
}

///|
test "a turned stroke layer is hit only in what an upright box around it leaves" {
  let f = turning_fx()
  let around = f.ui.surface(
    f.scope,
    f.root,
    layout=zoom_box_layout(200.0, 240.0),
  )
  let (page, at) = turned_box({ ..f, root: around, }, 30.0)
  let layer = f.ui.strokes(
    f.scope,
    page,
    () => [across(40.0)],
    layout=zoom_box_layout(80.0, 80.0),
  )
  f.picture_frames()
  let mut inside = 0
  for i in 0..<16 {
    let (x, y) = at(Float::from_int(i * 5) + 2.0, 40.0)
    let open = x >= 0.0 && y >= 0.0 && x < 200.0 && y < 240.0
    if open {
      inside += 1
    }
    assert_eq(layer.hit_window(x, y) is Some(_), open)
  }
  assert_true(inside > 2 && inside < 14, msg="\{inside}")
}

///|
test "a card dropped in a turned box lands on the row under the pointer" {
  for rotate in ([0.0, 30.0, 90.0, 200.0] : Array[Float]) {
    let f = turning_fx()
    let (page, at) = turned_box(f, rotate)
    let g = @widgets.DragGroup::new()
    let dropped = []
    let row = zoom_box_layout(80.0, 14.0)
    let src = f.ui.surface(f.scope, page, layout=row)
    f.ui.draggable(src, g, () => 1) |> ignore
    for i in 1..<4 {
      let target = f.ui.surface(f.scope, page, layout=row)
      f.ui.drop_target(target, g, _ => true, _ => dropped.push(i)) |> ignore
    }
    f.picture_frames()
    f.drag(at(70.0, 7.0), at(75.0, 47.0))
    f.drag(at(70.0, 7.0), at(75.0, 62.0))
    f.drag(at(70.0, 7.0), at(5.0, 21.0))
    assert_eq(dropped, [3, 1], msg="\{rotate}")
  }
}

///|
test "a sorted row scrolls its turned list at the list's own edge" {
  for rotate in ([0.0, 30.0, 90.0, 200.0] : Array[Float]) {
    let f = turning_fx()
    let (page, at) = turned_box(f, rotate)
    let group = @widgets.SortGroup::new(f.scope, (_, _) => ())
    let area = f.ui.scroll_area(
      f.scope,
      page,
      20UL,
      height=100.0,
      auto_hide=false,
    )
    p33_slots(f, area, 100UL, 10, group)
    f.picture_frames()
    let push = (y : Float, phase : @engine.PointerPhase) => {
      let (x, y) = at(20.0, y)
      f.driver.push_pointer(x, y, phase)
      let scrolled = f.scene().scroll_offset(area.viewport.id()).unwrap().1
      // The first move opens the layer of the card.
      f.picture_frames()
      scrolled
    }
    assert_eq(push(30.0, Down), 0.0)
    assert_eq(push(75.0, Move), 0.0, msg="\{rotate}")
    assert_eq(push(90.0, Move), 9.0, msg="\{rotate}")
    push(90.0, Cancel) |> ignore
  }
}

///|
test "Tab pans a turned page as far as an upright one" {
  let pans = []
  for rotate in ([0.0, 30.0, 90.0, 200.0] : Array[Float]) {
    let f = turning_fx()
    let (page, _) = turned_box(f, rotate)
    let view = @widgets.ZoomPan::new(f.scope, fitted=false)
    let root = f.ui.zoom_pan(
      f.scope,
      page,
      10UL,
      () => "Plan",
      view,
      (sc, page) => {
        let far = f.ui.surface(sc, page, layout={
          ..@engine.LayoutStyle::default(),
          pad_l: 800.0,
          pad_t: 500.0,
          flex_shrink: 0.0,
        })
        f.ui.button(sc, far, 11UL, () => "Far", () => ()) |> ignore
      },
      size=() => (1000.0, 600.0),
      layout=zoom_box_layout(200.0, 100.0),
    )
    f.picture_frames()
    view.pan_by(5000.0, 5000.0) |> ignore
    f.picture_frames()
    assert_true(f.driver.focus_id(root.id()))
    f.press(@engine.vk_tab) |> ignore
    f.picture_frames()
    assert_eq(f.focused(), f.scene().find_unique_by_key(11UL))
    pans.push(view.offset())
  }
  assert_true(pans[0].0 < -600.0 && pans[0].1 < -400.0)
  for pan in pans {
    assert_true(zoom_near(pan, pans[0]), msg="\{pan.0} \{pan.1}")
  }
}

///|
test "a node is in view when its turned box is, not when its upright one would be" {
  let f = turning_fx()
  let turn = f.scope.signal((0.0 : Float))
  let bar = f.ui.surface(f.scope, f.root, layout={
    ..zoom_box_layout(600.0, 20.0),
    direction: Row,
    margin_l: 100.0,
    margin_t: 200.0,
  })
  let head = f.ui.surface(f.scope, bar, layout=zoom_box_layout(20.0, 20.0))
  let tail = f.ui.surface(f.scope, bar, layout={
    ..zoom_box_layout(20.0, 20.0),
    margin_l: 560.0,
  })
  f.driver
  .surface_ext()
  .bind_transform(bar, () => {
    ..@engine.TransformStyle::default(),
    rotate: turn.get(),
  })
  let seen = () => {
    [head, tail].map(n => f.scene().in_view(n.id(), 480.0, 640.0))
  }
  f.picture_frames()
  assert_eq(seen(), [true, false])
  turn.set(90.0)
  f.picture_frames()
  // The head is above the window now, the tail 500 pt down.
  assert_eq(seen(), [false, true])
  turn.set(60.0)
  f.picture_frames()
  // The tail is past the right edge too.
  assert_eq(seen(), [false, false])
}

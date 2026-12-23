///|
/// A root with an installed extension: a 300 x 200 `view` at (40, 30) with one node `page` in it.
priv struct ZoomFx {
  driver : @signal.SceneDriver
  ext : @signal.WorkbenchExt
  scope : @signal.Scope
  page : @signal.NodeHandle
  shaper : @engine.DeterministicMetricsShaper
}

///|
fn zoom_box(w : Float, h : Float) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    direction: Column,
    align_items: Start,
    flex_shrink: 0.0,
  }
}

///|
fn zoom_fx(zoom : () -> (Double, Double, Double)) -> ZoomFx {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_layered_root(1UL, layout={
      ..zoom_box(480.0, 320.0),
      pad_l: 40.0,
      pad_t: 30.0,
    })
    .unwrap()
  let scope = root.scope()
  let ext = @signal.WorkbenchExt::new(driver)
  assert_true(ext.install()) catch {
    _ => panic()
  }
  let view = @signal.NodeHandle::box(scope, driver.scene(), 2UL, layout={
    ..zoom_box(300.0, 200.0),
    overflow: Clip,
  })
  root.append(view) |> ignore
  let page = @signal.NodeHandle::box(
    scope,
    driver.scene(),
    3UL,
    layout=zoom_box(200.0, 150.0),
  )
  view.append(page) |> ignore
  ext.bind_zoom(page, zoom)
  {
    driver,
    ext,
    scope,
    page,
    shaper: @engine.DeterministicMetricsShaper::new(),
  }
}

///|
fn ZoomFx::add(
  self : ZoomFx,
  key : UInt64,
  layout : @engine.LayoutStyle,
) -> @signal.NodeHandle {
  let node = @signal.NodeHandle::box(
    self.scope,
    self.driver.scene(),
    key,
    layout~,
  )
  self.page.append(node) |> ignore
  node
}

///|
fn ZoomFx::frame(self : ZoomFx) -> Unit raise {
  let out = self.driver.frame_ext(
    self.shaper,
    viewport_w=480.0,
    viewport_h=320.0,
  )
  assert_true(out is (Staged(_) | Unchanged))
}

///|
fn near(a : @nb.Rect, b : @nb.Rect) -> Bool {
  (a.x - b.x).abs() < 0.01 &&
  (a.y - b.y).abs() < 0.01 &&
  (a.w - b.w).abs() < 0.01 &&
  (a.h - b.h).abs() < 0.01
}

///|
test "a zoom draws the shapes that layout made: 120 steps call the shaper for nothing" {
  let f = zoom_fx(() => (2.5, -30.0, -20.0))
  let style = { ..@engine.TextStyle::default(), wrap: true, }
  let text = @signal.NodeHandle::text(
    f.scope,
    f.driver.scene(),
    10UL,
    "one two three four five six seven",
    style~,
    layout=@engine.LayoutStyle::default().with_w(Pt(90.0)),
  )
  f.page.append(text) |> ignore
  let shaper = EpochAuditShaper::new()
  let frame = fn() raise {
    let out = f.driver.frame_ext(shaper, viewport_w=480.0, viewport_h=320.0)
    assert_true(out is (Staged(_) | Unchanged))
  }
  frame()
  let scene = f.driver.scene()
  let shape = scene.shaped_paragraph(text.id()).unwrap().shape_id
  let calls = shaper.shape_calls
  let live = shaper.live_current_epoch_shapes().length()
  for i in 0..<120 {
    scene.set_node_zoom(f.page.id(), 0.2 + i.to_double() * 0.05, -30.0, -20.0)
    |> ignore
    frame()
  }
  assert_eq(shaper.shape_calls, calls)
  assert_eq(shaper.live_current_epoch_shapes().length(), live)
  assert_eq(scene.shaped_paragraph(text.id()).unwrap().shape_id, shape)
  assert_false(f.driver.ext_needs_frame())
  // Layout did not move.
  assert_eq(scene.abs_rect(text.id()).unwrap().x, 40.0)
  assert_eq(scene.window_rect(text.id()).unwrap().x, 10.0)
  scene.release_all_shapes(shaper)
  assert_true(shaper.live_current_epoch_shapes().is_empty())
}

///|
test "hits, the press of a button and presented bounds follow a zoom" {
  let f = zoom_fx(() => (2.0, -50.0, -40.0))
  let spacer = f.add(10UL, zoom_box(60.0, 40.0))
  ignore(spacer)
  let button = f.add(11UL, zoom_box(50.0, 20.0))
  let presses = Ref(0)
  f.driver.on_action(button, () => presses.val = presses.val + 1) |> ignore
  f.frame()
  // Laid out at (40, 70): shown at 40 - 50 + 0, 30 - 40 + 80.
  let shown = @nb.Rect::new(-10.0, 70.0, 100.0, 40.0)
  assert_true(near(f.ext.presented_rect(button).unwrap(), shown))
  assert_true(near(f.driver.scene().window_rect(button.id()).unwrap(), shown))
  let press = (x : Float, y : Float) => {
    f.driver.push_pointer(x, y, Down)
    f.driver.push_pointer(x, y, Up)
  }
  press(85.0, 105.0)
  assert_eq(presses.val, 1)
  // Where it is laid out but not shown, and where it is shown but clipped away.
  press(85.0, 65.0)
  press(35.0, 90.0)
  assert_eq(presses.val, 1)
}

///|
test "a drag in a zoom reports the points the node was laid out in" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let grip = f.add(11UL, zoom_box(100.0, 20.0))
  let last : Ref[@signal.DragEvent?] = Ref(None)
  f.driver.on_drag(grip, e => last.val = Some(e)) |> ignore
  f.frame()
  // Shown at (50, 50), 200 x 40.
  f.driver.push_pointer(70.0, 60.0, Down)
  f.driver.push_pointer(110.0, 60.0, Move)
  let e = last.val.unwrap()
  assert_true(near(e.rect, @nb.Rect::new(40.0, 30.0, 100.0, 20.0)))
  assert_true((e.start_x - 50.0).abs() < 0.01)
  assert_true((e.x - e.start_x - 20.0).abs() < 0.01)
}

///|
test "the caret of a zoomed field is placed by a press, drawn and given to the IME where it is shown" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let buffer = @signal.TextBuffer::new(f.scope, initial="hello world")
  let field = f.driver.mount_text_field(f.scope, f.page, 20UL, buffer).unwrap()
  f.frame()
  let scene = f.driver.scene()
  let box = scene.window_rect(field.id()).unwrap()
  f.driver.push_pointer(box.x + 1.0, box.y + 4.0, Down)
  f.driver.push_pointer(box.x + 1.0, box.y + 4.0, Up)
  f.frame()
  let (_, start) = f.driver.ime_caret_rect().unwrap()
  assert_true((start.x - box.x).abs() < 1.0)
  // A press on the shown middle of a glyph run lands on the offset drawn there.
  f.driver.push_pointer(box.x + 60.0, box.y + 4.0, Down)
  f.driver.push_pointer(box.x + 60.0, box.y + 4.0, Up)
  f.frame()
  let (at, caret) = f.driver.ime_caret_rect().unwrap()
  assert_true(at > 0 && at < 11)
  assert_true((caret.x - (box.x + 60.0)).abs() < 9.0)
  assert_true((caret.h - start.h).abs() < 0.01)
  // Twice the 14 pt line the field is laid out with.
  assert_true(caret.h > 28.0)
}

///|
test "a press in a field inside a drag selects text and drags nothing" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let phases = []
  f.driver.on_drag(f.page, e => phases.push(e.phase)) |> ignore
  let buffer = @signal.TextBuffer::new(f.scope, initial="hello world")
  f.driver.mount_text_field(f.scope, f.page, 20UL, buffer) |> ignore
  f.frame()
  f.driver.push_pointer(42.0, 34.0, Down)
  f.driver.push_pointer(80.0, 34.0, Move)
  f.driver.push_pointer(80.0, 34.0, Up)
  assert_true(phases.is_empty())
  let (a, b) = buffer.state().selection_range()
  assert_true(b > a)
  // Beside the field the page still drags.
  f.driver.push_pointer(42.0, 150.0, Down)
  f.driver.push_pointer(42.0, 150.0, Up)
  assert_eq(phases, [Down, Up])
}

///|
test "claim_drag inside a zoom keeps the drag and drops the click of its press" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let presses = Ref(0)
  let button = f.add(11UL, zoom_box(50.0, 20.0))
  f.driver.on_action(button, () => presses.val = presses.val + 1) |> ignore
  let phases = []
  f.driver.on_drag(f.page, e => {
    phases.push(e.phase)
    assert_true(e.press.on_control) catch {
      _ => panic()
    }
    if e.phase is Move {
      f.driver.claim_drag() |> ignore
    }
  })
  |> ignore
  f.frame()
  f.driver.push_pointer(45.0, 35.0, Down)
  f.driver.push_pointer(46.0, 35.0, Move)
  f.driver.push_pointer(46.0, 35.0, Up)
  assert_eq(phases, [Down, Move, Up])
  assert_eq(presses.val, 0)
}

///|
test "a layer anchored inside a zoom is placed at what is shown" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  f.add(30UL, zoom_box(40.0, 20.0)) |> ignore
  f.driver.show_layer(
    f.scope,
    () => true,
    @signal.LayerSpec::new(
      31UL,
      anchor_key=30UL,
      placement=BottomStart,
      gap_pt=4.0,
    ),
    (_, mount) => mount.write_layout(zoom_box(30.0, 10.0)) |> ignore,
  )
  |> ignore
  f.frame()
  let scene = f.driver.scene()
  let layer = scene.abs_rect(scene.find_unique_by_key(31UL)).unwrap()
  // The anchor is shown at (50, 50), 80 x 40.
  assert_eq((layer.x, layer.y), (50.0, 94.0))
}

///|
test "Tab reaches a node laid out beyond the box its zoom is shown in, and it is asked into view" {
  let f = zoom_fx(() => (2.0, -260.0, 0.0))
  f.page.write_layout({ ..zoom_box(600.0, 150.0), overflow: Clip, }) |> ignore
  let far = f.add(11UL, { ..zoom_box(40.0, 20.0), margin_l: 500.0, })
  f.driver.scene().set_control_flags(far.id(), @engine.ctrl_focusable) |> ignore
  let asked = []
  f.driver.on_reveal(f.page, r => {
    asked.push(r)
    r
  })
  |> ignore
  f.frame()
  f.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(f.driver.scene().focused_id(), far.id())
  f.frame()
  // In the points of the page, whatever it is zoomed to.
  assert_eq(asked.length(), 1)
  assert_true(near(asked[0], @nb.Rect::new(500.0, 0.0, 40.0, 20.0)))
  f.driver.push_pointer(300.0, 250.0, Move)
  f.frame()
  assert_eq(asked.length(), 1)
}

///|
/// A box that drags, 200 pt wide, with a button at its left end and a text field at its right.
priv struct ClaimFx {
  driver : @signal.SceneDriver
  field : @signal.NodeHandle
  log : Array[String]
  record : @signal.Signal[UInt64]
}

///|
fn claim_fx(claim~ : (@signal.DragEvent) -> Bool = _ => false) -> ClaimFx raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let sc = root.scope()
  let scene = driver.scene()
  let log : Array[String] = []
  let record = sc.signal(7UL)
  let row = (node : @signal.NodeHandle, w : Float) => {
    node.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(20.0)),
      direction: Row,
      flex_shrink: 0.0,
    })
  }
  let outer = @signal.NodeHandle::box(sc, scene, 2UL)
  row(outer, 200.0)
  assert_true(root.append(outer))
  let button = @signal.NodeHandle::box(sc, scene, 3UL)
  row(button, 60.0)
  assert_true(outer.append(button))
  let buffer = @signal.TextBuffer::new(sc, initial="some text")
  let field = driver.mount_text_field(sc, outer, 4UL, buffer).unwrap()
  row(field, 100.0)
  // What shows the record.
  outer.bind_paint(() => {
    let v = record.get().to_int()
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(v, v, v), })
  })
  assert_true(driver.bind_record_key(outer, () => Some(record.get())))
  assert_true(
    driver.on_drag(outer, e => {
      log.push("\{phase_name(e.phase)} \{e.record.unwrap_or(0UL)}")
      if claim(e) {
        assert_or_abort(driver.claim_drag())
      }
    }),
  )
  assert_true(driver.on_action(button, () => log.push("click")))
  let fx = { driver, field, log, record, }
  fx.frame()
  fx
}

///|
fn phase_name(phase : @engine.PointerPhase) -> String {
  match phase {
    Down => "Down"
    Move => "Move"
    Up => "Up"
    Cancel => "Cancel"
  }
}

///|
fn assert_or_abort(ok : Bool) -> Unit {
  if !ok {
    abort("no session to claim")
  }
}

///|
fn ClaimFx::frame(self : ClaimFx) -> Unit {
  for _ in 0..<3 {
    if self.driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_) {
      self.driver.on_submit_result(Accepted)
    }
  }
}

///|
test "a claimed press clicks nothing, whenever it was claimed" {
  let phases : Array[@engine.PointerPhase] = [Down, Move, Up]
  for claimed in phases {
    let fx = claim_fx(claim=e => e.phase == claimed)
    fx.driver.push_pointer(10.0, 10.0, Down)
    fx.driver.push_pointer(14.0, 10.0, Move)
    fx.driver.push_pointer(14.0, 10.0, Up)
    assert_false(fx.log.contains("click"))
    assert_eq(fx.log.length(), 3)
    // The claim is over with the press.
    assert_false(fx.driver.claim_drag())
  }
  let fx = claim_fx()
  fx.driver.push_pointer(10.0, 10.0, Down)
  fx.driver.push_pointer(14.0, 10.0, Move)
  fx.driver.push_pointer(14.0, 10.0, Up)
  assert_true(fx.log.contains("click"))
}

///|
test "a press that is held can be claimed from outside its handler" {
  let fx = claim_fx()
  fx.driver.push_pointer(10.0, 10.0, Down)
  assert_true(fx.driver.claim_drag())
  fx.driver.push_pointer(10.0, 10.0, Up)
  assert_false(fx.log.contains("click"))
}

///|
test "a text field in a drag keeps its press, unless the field itself drags" {
  let fx = claim_fx()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  let (x, y) = (r.x + 5.0, r.y + 5.0)
  fx.driver.push_pointer(x, y, Down)
  fx.driver.push_pointer(x + 30.0, y, Move)
  fx.driver.push_pointer(x + 30.0, y, Up)
  assert_eq(fx.log, [])
  assert_true(
    fx.driver.on_drag(fx.field, e => fx.log.push("field \{phase_name(e.phase)}")),
  )
  fx.driver.push_pointer(x, y, Down)
  fx.driver.push_pointer(x, y, Up)
  assert_eq(fx.log, ["field Down", "field Up"])
}

///|
test "a drag names the record of the frame it was pressed on" {
  let fx = claim_fx()
  fx.record.set(8UL)
  fx.driver.push_pointer(10.0, 10.0, Down)
  fx.frame()
  fx.driver.push_pointer(20.0, 10.0, Move)
  fx.driver.push_pointer(200.0, 100.0, Up)
  assert_eq(fx.log, ["Down 7", "Move 7", "Up 7"])
  fx.log.clear()
  fx.driver.push_pointer(10.0, 10.0, Down)
  assert_eq(fx.log, ["Down 8"])
}

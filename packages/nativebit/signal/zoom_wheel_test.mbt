///|
/// A 100 x 50 pt list in the page with 150 pt more to scroll.
fn ZoomFx::list(
  self : ZoomFx,
  scope : @signal.Scope,
  key : UInt64,
) -> @signal.NodeHandle {
  let scene = self.driver.scene()
  let list = @signal.NodeHandle::box(scope, scene, key, layout={
    ..zoom_box(100.0, 50.0),
    overflow: Clip,
  })
  self.page.append(list) |> ignore
  list.append(
    @signal.NodeHandle::box(
      scope,
      scene,
      key + 1UL,
      layout=zoom_box(100.0, 200.0),
    ),
  )
  |> ignore
  list
}

///|
fn ZoomFx::scrolled(self : ZoomFx, list : @signal.NodeHandle) -> Float {
  self.driver.scene().scroll_offset(list.id()).unwrap().1
}

///|
test "a list whose own handler declines keeps scrolling to the end of the gesture" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let list = f.list(f.scope, 11UL)
  let asked = []
  f.driver.on_wheel(list, e => {
    asked.push(e.dy)
    false
  })
  |> ignore
  f.frame()
  f.driver.push_scroll(50.0, 40.0, 0.0, 5.0, phase=Began) |> ignore
  f.driver.push_scroll(50.0, 40.0, 0.0, 6.0, phase=Changed) |> ignore
  f.driver.push_scroll(50.0, 40.0, 0.0, 7.0, momentum=Changed) |> ignore
  assert_eq(f.scrolled(list), 18.0)
  assert_eq(asked, [5.0])
}

///|
test "the engine hears the end of a gesture whose list is gone" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let button = f.add(10UL, zoom_box(100.0, 60.0))
  f.driver.on_action(button, () => ()) |> ignore
  let scope = f.scope.child()
  f.list(scope, 11UL) |> ignore
  f.driver.on_wheel(f.page, _ => true) |> ignore
  f.frame()
  let hover = () => {
    f.driver.push_pointer(60.0, 50.0, Move)
    f.driver.scene().hovered_id() == button.id()
  }
  assert_true(hover())
  f.driver.push_scroll(60.0, 100.0, 0.0, 5.0, phase=Began) |> ignore
  f.driver.push_scroll(60.0, 100.0, 0.0, 5.0, momentum=Began) |> ignore
  // Nothing lights up under a pointer that rests while content flies past.
  assert_false(hover())
  scope.dispose()
  f.frame()
  f.driver.push_scroll(60.0, 100.0, 0.0, 0.0, momentum=Ended) |> ignore
  assert_true(hover())
}

///|
test "a wheel with Ctrl that no handler wants scrolls nothing" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let list = f.list(f.scope, 11UL)
  f.driver.on_wheel(f.page, _ => false) |> ignore
  f.frame()
  let mods = @engine.mod_ctrl
  f.driver.push_scroll(50.0, 40.0, 0.0, 15.0, phase=Began, mods~) |> ignore
  // Letting go of the key halfway does not change what the gesture is.
  f.driver.push_scroll(50.0, 40.0, 0.0, 15.0, phase=Changed) |> ignore
  f.driver.push_scroll(50.0, 40.0, 0.0, 15.0, precise=false, mods~) |> ignore
  assert_eq(f.scrolled(list), 0.0)
  f.driver.push_scroll(50.0, 40.0, 0.0, 15.0, phase=Began) |> ignore
  assert_eq(f.scrolled(list), 15.0)
}

///|
test "scrolling is as it was once the last wheel handler is gone" {
  // How far each of two lists scrolls when the pointer crosses over during one gesture.
  let cross = (used : Bool, open : Bool) => {
    let f = zoom_fx(() => (1.0, 0.0, 0.0))
    let a = f.list(f.scope, 11UL)
    let b = f.list(f.scope, 21UL)
    if used {
      let scope = f.scope.child()
      let gone = @signal.NodeHandle::box(
        scope,
        f.driver.scene(),
        31UL,
        layout=zoom_box(100.0, 20.0),
      )
      f.page.append(gone) |> ignore
      f.driver.on_wheel(gone, _ => true) |> ignore
      f.frame()
      if open {
        f.driver.push_scroll(50.0, 135.0, 0.0, 5.0, phase=Began) |> ignore
      }
      scope.dispose()
      if open {
        // The rest of the gesture belongs to what is gone.
        f.driver.push_scroll(50.0, 40.0, 0.0, 5.0, phase=Changed) |> ignore
        assert_eq(f.scrolled(a), 0.0)
      }
    }
    f.frame()
    f.driver.push_scroll(50.0, 40.0, 0.0, 5.0, phase=Began) |> ignore
    f.driver.push_scroll(50.0, 90.0, 0.0, 6.0, phase=Changed) |> ignore
    (f.scrolled(a), f.scrolled(b))
  }
  let before = cross(false, false)
  assert_eq(before, (5.0, 6.0))
  assert_eq(cross(true, false), before)
  assert_eq(cross(true, true), before)
}

///|
test "a wheel handler hears modifiers, yields a plain wheel to a scroller inside it and keeps a gesture" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let heard : Array[(Float, UInt32)] = []
  let took = Ref(true)
  f.driver.on_wheel(f.page, e => {
    heard.push((e.dy, e.mods))
    took.val
  })
  |> ignore
  let list = f.add(11UL, { ..zoom_box(100.0, 50.0), overflow: Clip, })
  let tall = @signal.NodeHandle::box(
    f.scope,
    f.driver.scene(),
    12UL,
    layout=zoom_box(100.0, 200.0),
  )
  list.append(tall) |> ignore
  f.frame()
  // Over the list: plain scrolls the list, with Ctrl the handler is asked.
  assert_true(f.driver.push_scroll(50.0, 40.0, 0.0, 5.0))
  assert_true(heard.is_empty())
  assert_true(f.driver.push_scroll(50.0, 40.0, 0.0, 6.0, mods=@engine.mod_ctrl))
  assert_eq(heard, [(6.0, @engine.mod_ctrl)])
  f.frame()
  // Beside it, a trackpad gesture stays with the handler when the pointer comes over the list.
  heard.clear()
  f.driver.push_scroll(50.0, 150.0, 0.0, 1.0, phase=Began) |> ignore
  f.driver.push_scroll(50.0, 40.0, 0.0, 2.0, phase=Changed) |> ignore
  f.driver.push_scroll(50.0, 40.0, 0.0, 3.0, momentum=Changed) |> ignore
  assert_eq(heard.map(h => h.0), [1.0, 2.0, 3.0])
  // Unused, the event goes on; there is nothing to scroll here.
  took.val = false
  assert_false(f.driver.push_scroll(50.0, 150.0, 0.0, 4.0))
}

///|
test "a wheel behind a frame in flight keeps its modifiers" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let heard = []
  f.driver.on_wheel(f.page, e => {
    heard.push(e.mods)
    true
  })
  |> ignore
  f.frame()
  f.driver.scene().mark_dirty(@engine.dirty_paint)
  let out = f.driver.begin_frame_ext(
    480.0,
    320.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    f.shaper,
  )
  assert_true(out is Staged(_))
  assert_false(
    f.driver.push_scroll(50.0, 40.0, 0.0, 5.0, mods=@engine.mod_meta),
  )
  assert_true(heard.is_empty())
  f.driver.on_submit_result_ext(Accepted)
  assert_eq(heard, [@engine.mod_meta])
}

///|
test "pinch takes the innermost picture, with a dimensionless factor, even in a zoomed list" {
  let f = zoom_fx(() => (2.0, 0.0, 0.0))
  let list = f.list(f.scope, 11UL)
  let phases = []
  let points = []
  let d = f.driver
  d.on_pinch(f.page, _ => {
    phases.push("outer")
    true
  })
  |> ignore
  d.on_pinch(list, e => {
    phases.push(
      match e.phase {
        Began => "begin"
        Changed => "change"
        Ended => "end"
        _ => "other"
      },
    )
    points.push((e.x, e.y, e.factor))
    true
  })
  |> ignore
  d.on_wheel(list, _ => {
    phases.push("wheel")
    true
  })
  |> ignore
  f.frame()
  assert_true(d.push_pinch(60, 50, 1, Began))
  assert_true(d.push_pinch(70, 150, 1.25, Changed))
  assert_true(d.push_pinch(70, 150, 1, Ended))
  assert_eq(phases, ["begin", "change", "end"])
  assert_eq(points[1], (15.0, 60.0, 1.25))
  assert_eq(f.scrolled(list), 0.0)
  phases.clear()
  assert_false(d.push_pinch(60, 50, 0, Changed))
  assert_false(d.push_pinch(ax_v6_nan, 50, 1, Changed))
  assert_true(d.push_scroll(60, 50, 0, -2, mods=@engine.mod_ctrl))
  assert_eq(phases, ["begin", "change", "end"])
  assert_eq(points[4].2, @engine.wheel_factor(-2, true))
  assert_eq(f.scrolled(list), 0.0)
}

///|
test "rotation and Force Touch keep independent owners and unscaled readings" {
  let f = zoom_fx(() => (2.0, 0.0, 0.0))
  let list = f.list(f.scope, 11UL)
  let d = f.driver
  let rotation = []
  let pressure = []
  assert_true(
    d.on_rotate(list, e => {
      rotation.push((e.x, e.y, e.degrees, e.phase))
      true
    }),
  )
  assert_true(
    d.on_pressure(f.page, e => {
      pressure.push((e.stage, e.pressure, e.phase))
      true
    }),
  )
  f.frame()
  d.push_scroll(60, 50, 0, 0, mods=0x2000U, phase=Began) |> ignore
  d.push_scroll(60, 50, 1, 0.7, mods=0x1000U, phase=Began) |> ignore
  d.push_scroll(70, 150, 0, -5, mods=0x2000U, phase=Changed) |> ignore
  d.push_scroll(70, 150, 2, 1.2, mods=0x1000U, phase=Changed) |> ignore
  d.push_scroll(70, 150, 2, 0.1, mods=0x1000U, phase=Changed) |> ignore
  d.push_scroll(70, 150, 0, 0, mods=0x2000U, phase=Cancelled) |> ignore
  d.push_scroll(70, 150, 0, 0, mods=0x1000U, phase=Ended) |> ignore
  assert_eq(rotation.length(), 3)
  assert_true(rotation[1] is (15, 60, -5, Changed))
  assert_true(rotation[2].3 is Cancelled)
  assert_eq(pressure.length(), 3)
  assert_true(pressure[1] is (2, 0.1, Changed))
  assert_true(pressure[2].2 is Ended)
  assert_eq(f.scrolled(list), 0)
}

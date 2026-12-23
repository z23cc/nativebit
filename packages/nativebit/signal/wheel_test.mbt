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

///|
/// A page with one button that makes the mistake under test, and one that works.
fn mistake_page(
  start : (@widgets.Ui, @signal.Scope, @signal.NodeHandle) -> () -> Unit,
  clicks~ : Ref[Int32] = Ref(0),
) -> @testkit.App raise {
  @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      gap: 8.0,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    let act = start(ui, sc, page)
    ui.button(sc, page, 10UL, () => "Go", act) |> ignore
    ui.button(sc, page, 11UL, () => "Count", () => clicks.val += 1) |> ignore
  })
}

///|
/// An effect that counts itself up once it is switched on.
fn runaway(
  _ui : @widgets.Ui,
  sc : @signal.Scope,
  _page : @signal.NodeHandle,
) -> () -> Unit {
  let on = sc.signal(false)
  let n = sc.signal(0)
  sc.effect(() => if on.get() { n.set(n.get() + 1) })
  () => on.set(true)
}

///|
test "panic an app mistake stops the test at the step that made it" {
  let app = mistake_page(runaway)
  app.press(Role(Button, "Go"))
}

///|
test "an effect that keeps triggering itself is NB0101 and the rest of the app works on" {
  let clicks = Ref(0)
  let app = mistake_page(runaway, clicks~)
  app.expect_fault(EffectNeverEnds, () => app.press(Role(Button, "Go")))
  app.press(Role(Button, "Count"))
  assert_eq(clicks.val, 1)
  app.close()
}

///|
test "a layout that its own reader moves is NB0102 and names the node" {
  let app = mistake_page((ui, sc, page) => {
    let on = sc.signal(false)
    let wide = sc.signal(40.0F)
    let box = ui.surface(
      sc,
      page,
      layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
    )
    ui.driver.set_test_name(box, "grows") |> ignore
    box.bind_layout(() => {
      @engine.LayoutStyle::default().with_h(Pt(20.0)).with_w(Pt(wide.get()))
    })
    let place = ui.driver.watch_layout(box)
    sc.effect(() => if on.get() { wide.set(61.0 - place().w) })
    () => on.set(true)
  })
  app.expect_fault(LayoutNeverEnds, () => app.press(Role(Button, "Go")))
  app.close()
}

///|
test "a layer whose content opens the next layer without end is NB0103" {
  let app = mistake_page((ui, sc, _) => {
    let on = sc.signal(false)
    let mut next = 100UL
    letrec open_next = () => {
      next += 1UL
      ui.driver.show_layer(sc, () => on.get(), @signal.LayerSpec::new(next), (
        _,
        _,
      ) => open_next())
      |> ignore
    }
    open_next()
    () => on.set(true)
  })
  app.expect_fault(TurnNeverEnds, () => app.press(Role(Button, "Go")))
  app.close()
}

///|
test "a frame asked for inside a frame is NB0104 and draws nothing" {
  let inner : Array[@signal.FrameOutcome] = []
  let app = mistake_page((ui, sc, page) => {
    let wide = sc.signal(20.0F)
    let box = ui.surface(sc, page)
    box.bind_layout(() => {
      @engine.LayoutStyle::default().with_h(Pt(20.0)).with_w(Pt(wide.get()))
    })
    // A layout is new inside the frame, so what reads it runs there.
    let place = ui.driver.watch_layout(box)
    sc.effect(() => {
      if place().w > 20.0 {
        inner.push(
          ui.driver.frame_ext(@engine.DeterministicMetricsShaper::new()),
        )
      }
    })
    () => wide.set(40.0)
  })
  app.expect_fault(FrameInsideFrame, () => app.press(Role(Button, "Go")))
  assert_eq(inner, [Unchanged])
  app.close()
}

///|
test "expect_fault fails when the mistake does not come" {
  let app = mistake_page((_, _, _) => () => ())
  let mut message = ""
  app.expect_fault(EffectNeverEnds, () => app.press(Role(Button, "Go"))) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("NB0101 did not come"), msg=message)
  app.close()
}

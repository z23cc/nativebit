///|
priv struct ScaledText {
  base : @engine.DeterministicMetricsShaper
  factor : Float
}

///|
impl @engine.TextLayoutPort for ScaledText with fn font_epoch(self) {
  self.base.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for ScaledText with fn shape_paragraph(
  self,
  text,
  size,
  width,
) {
  self.base.shape_paragraph(text, size * self.factor, width)
}

///|
impl @engine.TextLayoutPort for ScaledText with fn release_shape(self, id) {
  self.base.release_shape(id)
}

///|
impl @engine.TextLayoutPort for ScaledText with fn caret_x_for_utf16(
  self,
  id,
  line,
  offset,
) {
  self.base.caret_x_for_utf16(id, line, offset)
}

///|
impl @engine.TextLayoutPort for ScaledText with fn utf16_for_x(
  self,
  id,
  line,
  x,
) {
  self.base.utf16_for_x(id, line, x)
}

///|
test "daily layout wraps whole panels, preserves line heights and clamps scroll after resize" {
  for factor in [1.0F, 1.5F, 2.0F] {
    let (app, host) = load().unwrap()
    let driver = host.driver()
    let text : ScaledText = {
      base: @engine.DeterministicMetricsShaper::new(),
      factor,
    }
    assert_eq(host.mount(), 0)
    let ui = app.ui.unwrap()
    let scene = driver.scene()
    let viewport = ui.viewport.id()
    let rect = (key : UInt64) => {
      scene.layout_rect(scene.find_by_key(key)).unwrap()
    }
    // Sizes are the area left after the system insets and the page margin.
    let mut previous_y = 0.0
    for
      (w, h) in [
        (632.0F, 224.0F),
        (258.0F, 570.0F),
        (190.0F, 260.0F),
        (360.0F, 160.0F),
        (511.0F, 480.0F),
        (512.0F, 480.0F),
        (513.0F, 480.0F),
        (900.0F, 700.0F),
      ] {
      assert_true(
        host.flush(text, viewport_w=w, viewport_h=h) is Frame(Staged(Accepted)),
      )
      let hero = rect(101UL)
      let list = rect(107UL)
      if w >= 512 {
        assert_true(hero.x + hero.w <= list.x)
      } else {
        assert_true(hero.y + hero.h <= list.y)
      }
      for
        (first, second) in [
          (102UL, 103UL),
          (103UL, 104UL),
          (104UL, 105UL),
          (110UL, 113UL),
          (113UL, 116UL),
          (116UL, 119UL),
        ] {
        let a = rect(first)
        assert_true(a.y + a.h <= rect(second).y)
      }
      for
        key in [
          102UL, 103UL, 106UL, 111UL, 112UL, 114UL, 115UL, 117UL, 118UL, 120UL, 121UL,
        ] {
        let shape = scene.shaped_paragraph(scene.find_by_key(key)).unwrap()
        assert_true(shape.height_pt <= rect(key).h + 0.01)
      }
      let (max_x, max_y) = scene.scroll_limits(viewport)
      let r = scene.layout_rect(driver.root().unwrap().id()).unwrap()
      let v = scene.layout_rect(viewport).unwrap()
      assert_eq((r.w, r.h), (w, h))
      assert_eq((v.w, v.h), (w, h))
      assert_eq(max_y, (v.content_h - v.h).to_double())
      previous_y = previous_y.clamp(min=0.0, max=max_y)
      assert_eq(scene.scroll_offset_d(viewport), Some((0.0, previous_y)))
      assert_eq(max_x, 0.0)
      assert_true((list.y + list.h).to_double() <= h.to_double() + max_y + 0.01)
      if w == 190 {
        assert_true(max_y > 0.0)
        assert_true(app.scroll(v.content_h + 100.0))
        previous_y = max_y
        assert_eq(scene.scroll_offset_d(viewport), Some((0.0, max_y)))
      }
      if w == 900 {
        assert_eq(max_y, 0.0)
        assert_eq(scene.scroll_offset_d(viewport), Some((0.0, 0.0)))
      }
    }
    assert_eq(host.close(), 0)
  }
}

///|
test "insets before and after mount use the same point space as scrolling" {
  let (app, host) = load().unwrap()
  let text : ScaledText = {
    base: @engine.DeterministicMetricsShaper::new(),
    factor: 2.0,
  }
  app.insets(width_px=400, 2.0, 0, 48, 0, 48)
  assert_eq(host.mount(), 0)
  let viewport = app.ui.unwrap().viewport.id()
  let scene = host.driver().scene()
  assert_true(
    host.flush(text, viewport_w=200, viewport_h=268, scale=2)
    is Frame(Staged(Accepted)),
  )
  let v = scene.layout_rect(viewport).unwrap()
  assert_eq((v.x, v.y, v.w, v.h), (4.0, 28.0, 192.0, 212.0))
  assert_true(app.scroll(50.0))
  assert_eq(scene.scroll_offset_d(viewport), Some((0.0, 50.0)))
  app.insets(width_px=1800, 2.0, 32, 40, 0, 40)
  assert_true(
    host.flush(text, viewport_w=900, viewport_h=700, scale=2)
    is Frame(Staged(Accepted)),
  )
  let large = scene.layout_rect(viewport).unwrap()
  assert_eq((large.x, large.y, large.w, large.h), (28.0, 32.0, 860.0, 636.0))
  assert_eq(scene.scroll_limits(viewport), (0.0, 0.0))
  assert_eq(scene.scroll_offset_d(viewport), Some((0.0, 0.0)))
  assert_eq(host.close(), 0)
  assert_false(app.scroll(1.0))
}

///|
test "keyboard insets reveal a stationary caret through the list exactly once" {
  let (app, host) = load().unwrap()
  let text = @engine.DeterministicMetricsShaper::new()
  let driver = host.driver()
  let scene = driver.scene()
  app.insets(width_px=320, 1, 0, 24, 0, 24)
  assert_eq(host.mount(), 0)
  let viewport = app.ui.unwrap().viewport.id()
  let flush = () => host.flush(text, viewport_w=320, viewport_h=640)
  assert_true(flush() is Frame(Staged(Accepted)))
  assert_true(driver.focus_id(scene.find_by_key(121UL)))
  assert_true(flush() is Frame(Staged(Accepted)))
  let session = driver.ime_session()
  let initial = scene.layout_rect(viewport).unwrap()
  app.insets(width_px=320, 1, 0, 24, 0, 330)
  driver.request_caret_reveal()
  assert_true(flush() is Frame(Staged(Accepted)))
  assert_eq(driver.ime_session(), session)
  let (_, caret) = driver.ime_caret_rect().unwrap()
  assert_true(driver.ime_caret_visible())
  let view = scene.window_rect(viewport).unwrap()
  assert_eq((view.x, view.y, view.w), (initial.x, initial.y, initial.w))
  assert_true((view.h - (initial.h - 306.0)).abs() < 0.01)
  assert_true(caret.y >= view.y && caret.y + caret.h <= view.y + view.h)
  assert_true(scene.scroll_offset_d(viewport).unwrap().1 > 0.0)
  assert_true(app.scroll(-1000))
  assert_true(flush() is Frame(Staged(Accepted)))
  assert_eq(scene.scroll_offset_d(viewport).unwrap().1, 0.0)
  assert_false(driver.ime_caret_visible())
  assert_eq(host.close(), 0)
}

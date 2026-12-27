///|
fn check_daily_edit_layout(
  field : UInt64,
  row : UInt64,
  factor : Float,
) -> Unit raise {
  let (app, host) = load().unwrap()
  let driver = host.driver()
  let scene = driver.scene()
  let text : ScaledText = {
    base: @engine.DeterministicMetricsShaper::new(),
    factor,
  }
  assert_eq(host.mount(), 0)
  let viewport = app.ui.unwrap().viewport.id()
  let rect = (key : UInt64) => {
    scene.layout_rect(scene.find_by_key(key)).unwrap()
  }
  fn flush(width : Float) -> Unit raise {
    assert_true(
      host.flush(text, viewport_w=width, viewport_h=480, scale=factor)
      is Frame(Staged(Accepted)),
    )
  }
  // Rows below the active editor may move vertically as its lines wrap.
  let geometry = () => {
    let hero = rect(101UL)
    let tasks = rect(107UL)
    (
      (hero.x, hero.y, hero.w),
      (tasks.x, tasks.y, tasks.w),
      rect(112UL).w,
      rect(121UL).w,
    )
  }
  let long = "清晨沿着河边散步，记下今天想完成的事情。".repeat(
    4,
  )
  flush(354)
  let narrow = geometry()
  let editor = scene.find_by_key(field)
  assert_true(driver.focus_id(editor))
  for width in [354.0F, 632.0F, 354.0F] {
    flush(width)
    let baseline = geometry()
    if width == 354 {
      assert_eq(baseline, narrow)
    }
    let mut short_height = 0.0F
    for
      (value, composing) in [
        ("短", false),
        (long, false),
        ("", false),
        ("pin", true),
        (long, true),
        (long + "好", false),
      ] {
      let before = driver.ime_model().unwrap()
      let after = {
        ..before,
        text: value,
        sel_start: value.length(),
        sel_len: 0,
        marked_start: if composing {
          0
        } else {
          -1
        },
        marked_len: if composing {
          value.length()
        } else {
          0
        },
      }
      assert_true(
        driver.apply_ime_snapshot(
          before,
          after,
          replace_start=0,
          replace_end=before.text.length(),
        ),
      )
      flush(width)
      assert_eq(driver.ime_model(), Some(after))
      assert_eq(geometry(), baseline)
      let hero = rect(101UL)
      let tasks = rect(107UL)
      if width == 354 {
        assert_true(hero.y + hero.h <= tasks.y)
      } else {
        assert_true(hero.x + hero.w <= tasks.x)
      }
      assert_eq(scene.scroll_limits(viewport).0, 0.0)
      let box = rect(field)
      assert_true(box.x >= 0 && box.x + box.w <= rect(row).w + 0.01)
      if value == "短" {
        short_height = box.h
      } else if value == long {
        let shape = scene.shaped_paragraph(editor).unwrap()
        assert_true(shape.lines.length() > 1)
        assert_true(box.h > short_height && box.h + 0.01 >= shape.height_pt)
        for line in shape.lines {
          assert_true(line.width_pt <= box.w + 0.01)
        }
      }
    }
  }
  assert_eq(host.close(), 0)
}

///|
test "daily task edits wrap vertically without changing columns across resizes" {
  for factor in [1.0F, 2.0F] {
    check_daily_edit_layout(112UL, 110UL, factor)
  }
}

///|
test "daily note edits wrap vertically without changing columns across resizes" {
  for factor in [1.0F, 2.0F] {
    check_daily_edit_layout(121UL, 119UL, factor)
  }
}

///|
test "already-open keyboard switching focus to partly clipped daily field" {
  let (app, host) = load().unwrap()
  let text = @engine.DeterministicMetricsShaper::new()
  let driver = host.driver()
  let scene = driver.scene()
  app.insets(width_px=320, 1, 0, 24, 0, 24)
  assert_eq(host.mount(), 0)
  let viewport = app.ui.unwrap().viewport.id()
  let flush = () => host.flush(text, viewport_w=320, viewport_h=500)
  assert_true(flush() is Frame(Staged(Accepted)))
  assert_true(driver.focus_id(scene.find_by_key(121UL)))
  assert_true(flush() is Frame(Staged(Accepted)))
  app.insets(width_px=320, 1, 0, 24, 0, 330)
  driver.request_caret_reveal()
  assert_true(flush() is Frame(Staged(Accepted)))
  assert_true(driver.ime_caret_visible())
  let view = scene.window_rect(viewport).unwrap()
  let target = scene.find_by_key(112UL)
  let r = scene.window_rect(target).unwrap()
  assert_true(app.scroll(r.y - view.y + 28.0))
  assert_true(flush() is Frame(Staged(Accepted)))
  let clipped = scene.window_rect(target).unwrap()
  let x = clipped.x + 22.0
  let y = view.y + 6.0
  assert_eq(scene.hit_test_accepted_ext(x, y), target)
  driver.push_pointer(x, y, Down)
  driver.push_pointer(x, y, Up)
  assert_true(flush() is Frame(Staged(Accepted)))
  assert_eq(driver.ime_owner_id(), Some(target))
  let (_, caret) = driver.ime_caret_rect().unwrap()
  assert_true(driver.ime_caret_visible())
  assert_true(caret.y + caret.h > view.y)
  assert_eq(host.close(), 0)
}

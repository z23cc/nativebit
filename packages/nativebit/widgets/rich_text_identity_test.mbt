///|
/// What an inline link is while the paragraph around it changes.

///|
/// The words of a paragraph, links or not, that push their text when pressed. They all look the
/// same, so nothing but the links can tell the frame that they moved.
fn words_fx(
  words : Array[(String, Bool)],
) -> (
  Fx,
  @signal.NodeHandle,
  @signal.Signal[Array[(String, Bool)]],
  Array[String],
) {
  let f = layered_fx(w=120.0)
  let pressed = []
  let state = f.scope.signal(words)
  let ink = @nb.Color::rgb(1, 2, 3)
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      state
      .get()
      .map(word => {
        let (text, is_link) = word
        if is_link {
          @widgets.RichRun::new(text, color=ink, underline=false, on_press=() => {
            pressed.push(text)
          })
        } else {
          @widgets.RichRun::new(text, color=ink, underline=false)
        }
      })
    },
    size=10.0,
    color=p => p.text_primary,
  )
  (f, node, state, pressed)
}

///|
test "a press on a link that goes away before it ends does nothing" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (f, node, state, pressed) = words_fx([("AAA", true), ("BBB", true)])
  f.frame_with(shaper)
  let (x, y) = center(f.driver.text_range_rects(node, 0, 3)[0])
  f.driver.push_pointer(x, y, Down)
  let link = f.focused()
  state.set([("BBB", true)])
  f.frame_with(shaper)
  assert_false(f.scene().is_valid(link))
  f.driver.push_pointer(x, y, Up)
  ignore(f.press(@engine.vk_return))
  assert_eq(pressed, [])
  f.click_at(x, y)
  assert_eq(pressed, ["BBB"])
}

///|
test "Return after the focused link went away does not press its neighbour" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (f, _, state, pressed) = words_fx([("AAA", true), ("BBB", true)])
  f.frame_with(shaper)
  ignore(f.press(@engine.vk_tab))
  state.set([("BBB", true)])
  f.frame_with(shaper)
  ignore(f.press(@engine.vk_return))
  assert_eq(pressed, [])
}

///|
test "a link that moves to a run of equal looks is pressed at its new place" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (f, node, state, pressed) = words_fx([("AAA", true), ("BBB", false)])
  f.frame_with(shaper)
  let (x1, y1) = center(f.driver.text_range_rects(node, 0, 3)[0])
  let (x2, y2) = center(f.driver.text_range_rects(node, 3, 6)[0])
  state.set([("AAA", false), ("BBB", true)])
  f.frame_with(shaper)
  f.click_at(x1, y1)
  assert_eq(pressed, [])
  f.click_at(x2, y2)
  assert_eq(pressed, ["BBB"])
}

///|
test "links stay on their text when the paragraph is laid out while scrolled" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let f = layered_fx(w=120.0)
  let more = f.scope.signal(false)
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      [
        @widgets.RichRun::new("a\nb\n"),
        @widgets.RichRun::new("abc", on_press=() => ()),
        @widgets.RichRun::new(if more.get() { " more" } else { "" }),
      ]
    },
    size=10.0,
    color=p => p.text_primary,
    layout={
      ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
      overflow: Clip,
    },
  )
  let tall = @signal.NodeHandle::box(f.scope, f.scene(), 0UL, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(100.0)),
    flex_shrink: 0.0,
  })
  assert_true(node.append(tall))
  f.frame_with(shaper)
  f.scene().set_scroll_offset(node.id(), 0.0, 10.0)
  more.set(true)
  f.frame_with(shaper)
  assert_eq(f.scene().scroll_offset(node.id()), Some((0.0, 10.0)))
  let link = f.scene().children_ids(node.id())
  let place = f.driver.text_range_rects(node, 4, 7)[0]
  assert_true(link.iter().any(id => f.scene().abs_rect(id) == Some(place)))
}

///|
test "the links of a disabled paragraph or box take no input until it is enabled" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let pressed = []
  let (f, node) = rich_fx(60.0, pressed)
  f.frame_with(shaper)
  let scene = f.scene()
  let spots = f.driver.text_range_rects(node, 4, 13).map(center)
  for box in [node.id(), f.root.id()] {
    let before = scene.control_flags_of(box)
    assert_true(scene.set_control_flags(box, @engine.ctrl_disabled))
    // The flag counts for a press before the next frame too.
    for spot in spots {
      f.click_at(spot.0, spot.1)
    }
    f.frame_with(shaper)
    for spot in spots {
      f.driver.push_pointer(spot.0, spot.1, Move)
      assert_false(f.driver.cursor() is Some(PointingHand))
      f.click_at(spot.0, spot.1)
    }
    ignore(f.press(@engine.vk_tab))
    ignore(f.press(@engine.vk_return))
    assert_eq(pressed, [])
    assert_true(scene.set_control_flags(box, before))
    f.frame_with(shaper)
    for spot in spots {
      f.click_at(spot.0, spot.1)
    }
    assert_eq(pressed, ["docs", "docs"])
    pressed.clear()
  }
}

///|
test "a keyed link keeps a held press when the preceding text changes length" {
  let f = layered_fx()
  let prefix = f.scope.signal("old ")
  let mut calls = 0
  let node = f.ui.rich_text(
    f.scope,
    f.root,
    () => {
      [
        @widgets.RichRun::new(prefix.get()),
        @widgets.RichRun::new("Read this now", key=17UL, on_press=() => {
          calls += 1
        }),
      ]
    },
    size=10.0,
    color=p => p.text_primary,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  f.frame_with(shaper)
  let (x, y) = center(f.driver.text_range_rects(node, 10, 11)[0])
  f.driver.push_pointer(x, y, Down)
  prefix.set("newer ")
  f.frame_with(shaper)
  f.driver.push_pointer(x, y, Up)
  assert_eq(calls, 1)
}

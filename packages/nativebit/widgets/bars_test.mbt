///|
test "bar balancing reserves room for the larger side at either end" {
  assert_true(@widgets.bar_side_width(240.0, 90.0, 60.0, 20.0) is Some(90.0))
  assert_true(@widgets.bar_side_width(239.0, 20.0, 60.0, 90.0) is None)
  assert_true(@widgets.bar_side_width(40.0, 0.0, 60.0, 0.0) is None)
  assert_true(@widgets.bar_side_width(60.0, 0.0, 60.0, 0.0) is Some(0.0))
}

///|
test "title and status bars centre the middle until the sides need the room" {
  for title in [true, false] {
    let f = layered_fx(w=900.0)
    let (host, width) = f.resize_host(false)
    let part = (slot : @signal.NodeHandle, key : UInt64, w : Float) => {
      let _ = f.ui.surface(f.scope, slot, key~, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(10.0)),
        flex_shrink: 0.0,
      })
    }
    let build = (slots : @widgets.BarSlots) => {
      part(slots.start, 11UL, 140.0)
      part(slots.center, 12UL, 60.0)
      part(slots.end, 13UL, 30.0)
    }
    let _ = if title {
      f.ui.title_bar(f.scope, host, 10UL, build)
    } else {
      f.ui.status_bar(f.scope, host, 10UL, build)
    }
    for w in ([800.0, 280.0, 500.0] : Array[Float]) {
      width.set(w)
      f.settle_layout()
      let bar = f.key_rect(10UL)
      let start = f.key_rect(11UL)
      let mid = f.key_rect(12UL)
      let end = f.key_rect(13UL)
      assert_eq(bar.w, w)
      assert_true(start.x + start.w <= mid.x && mid.x + mid.w <= end.x)
      let expected = if w == 280.0 {
        (start.x + start.w + end.x) / 2.0
      } else {
        bar.x + w / 2.0
      }
      assert_eq(mid.x + mid.w / 2.0, expected)
    }
  }
}

///|
test "system insets apply only in the caption band and leave full screen usable" {
  let f = layered_fx()
  f.driver.set_viewport(480, 640)
  let lead = f.scope.signal(0.0F)
  let gap = f.ui.surface(f.scope, f.root)
  gap.bind_layout(() => @engine.LayoutStyle::default().with_h(Pt(lead.get())))
  let _ = f.ui.title_bar(f.scope, f.root, 30UL, slots => {
    f.ui.button(f.scope, slots.start, 31UL, () => "Back", () => ()) |> ignore
    f.ui.button(f.scope, slots.end, 32UL, () => "Next", () => ()) |> ignore
  })
  f.driver.set_titlebar_insets({ height: 48, safe_left: 78, safe_right: 0, })
  f.settle_layout()
  assert_eq(f.key_rect(30UL).h, 48.0)
  assert_true(f.key_rect(31UL).x >= 78)
  f.driver.set_titlebar_insets({ height: 32, safe_left: 0, safe_right: 138, })
  f.settle_layout()
  let right = () => {
    let r = f.key_rect(32UL)
    r.x + r.w
  }
  assert_true(right() <= 342)
  lead.set(40)
  f.settle_layout()
  assert_true(right() > 450)
  lead.set(0)
  f.driver.set_titlebar_insets({ height: 0, safe_left: 78, safe_right: 138, })
  f.settle_layout()
  assert_true(
    f.key_rect(30UL).h >= 36 && f.key_rect(31UL).x < 20 && right() > 450,
  )
  assert_true(f.driver.window_hit_regions().unwrap().1.is_empty())
}

///|
test "caption buttons and toolbar actions stay outside the drag area" {
  let f = layered_fx(w=800)
  f.driver.set_viewport(800, 640)
  let actions = []
  f.driver.set_window_action(
    Some(kind => {
      actions.push(kind)
      true
    }),
  )
  f.driver.set_draws_window_controls(true)
  let _ = f.ui.title_bar(f.scope, f.root, 40UL, slots => {
    let _ = f.ui.toolbar(f.scope, slots.start, 41UL, "Document", [
      [@widgets.ToolbarItem::new(42UL, "Open", () => ())],
    ])
    f.ui.button(f.scope, slots.end, 43UL, () => "Share", () => ()) |> ignore
  })
  f.settle_layout()
  let (drag, buttons) = f.driver.window_hit_regions().unwrap()
  assert_eq(buttons.map(b => b.0), [Minimize, Maximize, Close])
  assert_true(drag.any(r => r.x <= 400 && r.x + r.w >= 400))
  let min = part_key_of(40UL, 0x4D494EUL)
  let zoom = part_key_of(40UL, 0x4D4158UL)
  let close = part_key_of(40UL, 0x434C4FUL)
  for key in [42UL, 43UL, min, zoom, close] {
    let r = f.key_rect(key)
    assert_true(r.w > 0 && r.h > 0)
    assert_false(drag.any(region => region.intersect(r) is Some(_)))
  }
  assert_eq(f.key_rect(close), @nb.Rect::new(754, 0, 46, 32))
  for key in [min, zoom, close] {
    let ax = f.ax_by_key(key)
    assert_true(has(ax.flags, ax_press))
    assert_false(has(ax.flags, ax_focusable))
    assert_true(f.driver.push_ax_action_packed(1, ax.packed))
  }
  assert_eq(actions, [Minimize, Maximize, Close])
  let glyph = () => {
    f
    .scene()
    .text_of(f.scene().find_by_key(part_key_of(zoom, 0x4C41424CUL)))
    .unwrap().0
  }
  let before = glyph()
  assert_eq(f.ax_by_key(zoom).label, "Maximize")
  f.driver.set_window_maximized(true)
  f.settle_layout()
  assert_eq(f.ax_by_key(zoom).label, "Restore")
  assert_true(glyph() != before)
  f.hover_key(close)
  f.settle_layout()
  assert_eq(
    f.scene().resolved_paint(f.scene().find_by_key(close)).unwrap().bg,
    @nb.Color::rgb(196, 43, 28),
  )
}

///|
test "a title bar as wide as its content does not widen itself past the window edges" {
  for insets in [(0.0F, 0.0F), (0.0F, 138.0F), (78.0F, 0.0F)] {
    let f = layered_fx()
    f.driver.set_viewport(300, 640)
    f.driver.set_titlebar_insets({
      height: 32,
      safe_left: insets.0,
      safe_right: insets.1,
    })
    // Centred in a box around the window, so that growing also moves its left edge out.
    let wide = f.ui.surface(f.scope, f.root)
    wide.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(Pt(4000)).with_h(Pt(80)),
      direction: Row,
      justify_content: Center,
      flex_shrink: 0.0,
      margin_l: -1850.0,
    })
    let _ = f.ui.title_bar(f.scope, wide, 60UL, slots => {
      f.ui
      .surface(f.scope, slots.center, key=61UL)
      .bind_layout(() => {
        ..@engine.LayoutStyle::default().with_w(Pt(500)).with_h(Pt(20)),
        flex_shrink: 0.0,
      })
    })
    f.settle_layout()
    let w = f.key_rect(60UL).w
    assert_true(w < 750.0)
    f.settle_layout()
    assert_eq(f.key_rect(60UL).w, w)
  }
}

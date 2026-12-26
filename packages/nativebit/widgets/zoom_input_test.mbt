///|
fn Fx::picture_bounds(self : Fx, label : String) -> @nb.Rect raise {
  let packet = self.driver.encode_ax_packet_v7(1U).unwrap()
  for i, r in ax_view(packet) {
    if r.label == label {
      // NBAX v7 stores four floats after the id, parent and role.
      let read = (n : Int32) => {
        Float::reinterpret_from_uint(ax_u32(packet, 32 + 72 * i + 16 + 4 * n))
      }
      return @nb.Rect::new(read(0), read(1), read(2), read(3))
    }
  }
  fail("missing AX label \{label}")
}

///|
test "a wheel scrolls the inner list first, zooms with Meta, and reaches the page at the edge" {
  let (f, _) = picture_fx()
  f.driver.set_primary_mod(@engine.mod_meta)
  let page = f.ui.surface(f.scope, f.root, layout={
    ..zoom_box_layout(220.0, 150.0),
    direction: Column,
  })
  let view = @widgets.ZoomPan::new(f.scope, fitted=false)
  f.ui.zoom_pan(
    f.scope,
    page,
    10UL,
    () => "Map",
    view,
    (sc, body) => {
      let list = f.ui.surface(sc, body, key=11UL, layout={
        ..zoom_box_layout(80.0, 80.0),
        direction: Column,
      })
      f.ui.surface(sc, list, layout=zoom_box_layout(80.0, 400.0)) |> ignore
    },
    size=() => (400.0, 400.0),
    layout=zoom_box_layout(200.0, 100.0),
  )
  |> ignore
  f.ui.surface(f.scope, page, layout=zoom_box_layout(200.0, 400.0)) |> ignore
  f.picture_frames()
  view.pan_by(500.0, 500.0) |> ignore
  f.picture_frames()
  let list = f.scene().find_unique_by_key(11UL)
  assert_true(f.driver.push_scroll(40.0, 30.0, 0.0, 10.0))
  f.picture_frames()
  assert_true(f.scene().scroll_offset(list).unwrap().1 > 0.0)
  assert_eq(view.offset(), (0.0, 0.0))
  assert_true(
    f.driver.push_scroll(40.0, 30.0, 0.0, -20.0, mods=@engine.mod_meta),
  )
  assert_true(view.scale() > 1.0)
  let (x, y) = view.offset()
  assert_true(
    zoom_near(
      ((40.0 - x) / view.scale(), (30.0 - y) / view.scale()),
      (40.0, 30.0),
    ),
  )
  view.pan_by(0.0, -5000.0) |> ignore
  f.picture_frames()
  let bottom = view.offset()
  assert_true(f.driver.push_scroll(150.0, 40.0, 0.0, 20.0))
  f.picture_frames()
  assert_eq(view.offset(), bottom)
  assert_true(f.scene().scroll_offset(page.id()).unwrap().1 > 0.0)
}

///|
test "scaled buttons take double clicks but a drag beyond four points cancels the click" {
  for scale in [0.5, 3.0] {
    let (f, _) = picture_fx()
    let hits = Ref(0)
    let (view, root) = zoom_view(f, 600.0, 400.0, build=(sc, page) => {
      f.ui.button(sc, page, 11UL, () => "Go", () => hits.val += 1, layout=l => {
        ..l.with_w(Pt(60.0)),
        margin_l: 40.0,
        margin_t: 20.0,
      })
      |> ignore
    })
    root.write_layout(zoom_box_layout(240.0, 160.0)) |> ignore
    f.picture_frames()
    view.zoom_to(scale)
    view.pan_by(5000.0, 5000.0) |> ignore
    view.pan_by(-30.0 * scale, -10.0 * scale) |> ignore
    f.picture_frames()
    let box = f.picture_bounds("Go")
    let k = Float::from_double(scale)
    assert_eq((box.x, box.y, box.w), (10.0 * k, 10.0 * k, 60.0 * k))
    let start = (box.x + box.w * 0.5, box.y + 6.0)
    let before = view.offset()
    f.drag(start, start, now_ns=100_000_000UL)
    f.drag(start, (start.0 + 4.0, start.1), now_ns=200_000_000UL)
    assert_eq(hits.val, 2)
    assert_eq(view.scale(), scale)
    assert_eq(view.offset(), before)
    f.driver.push_pointer(start.0, start.1, Down)
    f.driver.push_pointer(start.0 + 5.0, start.1, Move)
    assert_true(zoom_near(view.offset(), (before.0 + 5.0, before.1)))
    f.press(@engine.vk_escape) |> ignore
    assert_false(f.driver.dragging())
    f.driver.push_pointer(start.0, start.1, Up)
    assert_eq(hits.val, 2)
    f.picture_frames()
    f.drag(start, start)
    assert_eq(hits.val, 3)
  }
}

///|
test "a scaled field selects, edits and reports its caret without panning or toggling fit" {
  let (f, _) = picture_fx()
  // Shape ids in the accepted frame belong to this shaper.
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = fn() raise {
    for _ in 0..<4 {
      let out = f.driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0)
      assert_true(out is (Staged(Accepted) | Unchanged))
    }
  }
  let buffer = @signal.TextBuffer::new(f.scope, initial="hello world")
  let (view, _) = zoom_view(f, 400.0, 300.0, build=(sc, page) => {
    f.driver.mount_text_field(sc, page, 11UL, buffer, layout={
      ..zoom_box_layout(80.0, 32.0),
      margin_l: 50.0,
      margin_t: 25.0,
    })
    |> ignore
  })
  frame()
  view.zoom_to(2.0)
  view.pan_by(220.0, 210.0) |> ignore
  frame()
  let before = view.offset()
  assert_true(zoom_near(before, (-80.0, -40.0)))
  f.drag((80.0, 16.0), (80.0, 16.0))
  frame()
  let geometry = f.driver.ime_caret_rect()
  f.drag((21.0, 16.0), (90.0, 16.0))
  assert_true(buffer.selected_text().length() > 0)
  for time in [100_000_000UL, 200_000_000UL] {
    f.drag((80.0, 16.0), (80.0, 16.0), now_ns=time)
  }
  frame()
  buffer.select_all() |> ignore
  for c in ['+', '-', '=', '0', '1'] {
    f.driver.push_key(@signal.KeyInput::text(c.to_string())) |> ignore
  }
  assert_eq(buffer.text(), "+-=01")
  assert_eq((view.scale(), view.offset()), (2.0, before))
  guard geometry is Some((_, caret)) else {
    fail("no caret in the accepted frame")
  }
  assert_true((caret.x - 80.0).abs() < 10.0 && caret.h > 28.0)
}

///|
test "navigation can stay outside while held zoom and Shift arrows repeat, then disabling stops input" {
  let (f, _) = picture_fx()
  let view = @widgets.ZoomPan::new(f.scope, fitted=false)
  let enabled = f.scope.signal(true)
  let root = f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Map",
    view,
    (_, _) => (),
    navigation_keys=false,
    enabled=() => enabled.get(),
    size=() => (600.0, 400.0),
    layout=zoom_box_layout(200.0, 100.0),
  )
  f.picture_frames()
  assert_true(f.driver.focus_id(root.id()))
  let plus = @signal.KeyInput::chord(0U, '+')
  f.driver.push_key(plus) |> ignore
  f.driver.push_key({ ..plus, repeat: true, }) |> ignore
  assert_eq(view.scale(), 1.5625)
  let (x, y) = view.offset()
  let right = @signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift)
  f.driver.push_key(right) |> ignore
  f.driver.push_key({ ..right, repeat: true, }) |> ignore
  assert_true(zoom_near(view.offset(), (x - 96.0, y)))
  let before = (view.scale(), view.offset())
  for vk in [@engine.vk_right, @engine.vk_home] {
    f.press(vk) |> ignore
    assert_eq((view.scale(), view.offset()), before)
  }
  enabled.set(false)
  f.picture_frames()
  f.driver.push_key(plus) |> ignore
  f.driver.push_key(right) |> ignore
  assert_false(
    f.driver.push_scroll(60.0, 40.0, 0.0, -10.0, mods=@engine.mod_ctrl),
  )
  assert_false(f.driver.push_scroll(60.0, 40.0, 0.0, 10.0))
  f.drag((60.0, 40.0), (100.0, 70.0))
  f.drag((60.0, 40.0), (60.0, 40.0))
  f.drag((60.0, 40.0), (60.0, 40.0))
  assert_eq((view.scale(), view.offset()), before)
}

///|
test "Tab and Shift Tab fully reveal opposite corners at double scale" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 600.0, 300.0, build=(sc, page) => {
    f.ui.button(sc, page, 11UL, () => "First", () => ()) |> ignore
    f.ui.button(sc, page, 12UL, () => "Last", () => (), layout=l => {
      ..l,
      margin_l: 450.0,
      margin_t: 170.0,
    })
    |> ignore
  })
  f.picture_frames()
  view.zoom_to(2.0)
  f.picture_frames()
  assert_true(f.driver.focus_id(root.id()))
  for (key, mods) in [(11UL, 0U), (12UL, 0U), (11UL, @engine.mod_shift)] {
    f.press(@engine.vk_tab, mods~) |> ignore
    f.picture_frames()
    assert_true(f.on(key))
    let r = f.scene().window_rect(f.focused()).unwrap()
    assert_true(
      r.x >= 0.0 && r.y >= 0.0 && r.x + r.w <= 200.0 && r.y + r.h <= 100.0,
    )
  }
}

///|
test "a slider dragged to its shown midpoint at 2x commits half without moving the page" {
  let (f, _) = picture_fx()
  let commits = []
  let value = f.scope.signal(0.0)
  let (view, _) = zoom_view(f, 400.0, 300.0, build=(sc, page) => {
    f.ui.slider(
      sc,
      page,
      11UL,
      "Volume",
      () => value.get(),
      v => value.set(v),
      on_commit=v => commits.push(v),
      width_pt=120.0,
    )
    |> ignore
  })
  f.picture_frames()
  view.zoom_to(2.0)
  view.pan_by(260.0, 250.0) |> ignore
  f.picture_frames()
  let track = f.scene().find_unique_by_key(11UL)
  let r = f.scene().window_rect(track).unwrap()
  assert_eq((r.x, r.w), (-40.0, 240.0))
  f.driver.push_pointer(15.0, 20.0, Down)
  let after_down = view.offset()
  f.driver.push_pointer(80.0, 20.0, Move)
  f.driver.push_pointer(80.0, 20.0, Up)
  assert_true(zoom_near(after_down, (-40.0, 0.0)))
  assert_eq(commits, [0.5])
  assert_eq(value.peek(), 0.5)
  assert_true(zoom_near(view.offset(), (-40.0, 0.0)))
}

///|
test "nested zoom composes hit and AX bounds while a popover follows at normal size" {
  let f = layered_fx()
  f.driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
  )
  let inner = @widgets.ZoomPan::new(f.scope)
  let open = f.scope.signal(false)
  let (outer, _) = zoom_view(f, 400.0, 200.0, build=(sc, page) => {
    f.ui.zoom_pan(
      sc,
      page,
      11UL,
      () => "Inset",
      inner,
      (s, body) => {
        let button = f.ui.button(
          s,
          body,
          12UL,
          () => "More",
          () => open.set(true),
          layout=l => { ..l.with_w(Pt(60.0)), margin_l: 50.0, margin_t: 40.0, },
        )
        f.ui.popover(
          s,
          13UL,
          button,
          () => open.get(),
          (_, _) => (),
          _ => open.set(false),
          width=() => 120.0,
          autofocus=false,
        )
        |> ignore
      },
      size=() => (400.0, 300.0),
      layout=zoom_box_layout(160.0, 120.0),
    )
    |> ignore
  })
  f.picture_frames()
  outer.zoom_to(1.5)
  inner.zoom_to(1.5)
  outer.pan_by(190.0, 90.0) |> ignore
  inner.pan_by(170.0, 120.0) |> ignore
  f.picture_frames()
  // (50, 40) -> (25, 15) -> (27.5, 12.5)
  let button = f.picture_bounds("More")
  assert_eq((button.x, button.y, button.w), (27.5, 12.5, 135.0))
  f.drag((150.0, 20.0), (150.0, 20.0))
  f.picture_frames()
  assert_true(open.peek())
  let panel = () => {
    f.scene().abs_rect(f.scene().find_unique_by_key(13UL)).unwrap()
  }
  let anchor = f.picture_bounds("More")
  assert_eq(
    (panel().x, panel().y, panel().w),
    (anchor.x.max(8.0), anchor.y + anchor.h + 4.0, 120.0),
  )
  inner.pan_by(6.0, 0.0) |> ignore
  f.picture_frames()
  assert_eq(panel().x, anchor.x + 9.0)
}

///|
test "a fully visible slider at 2x commits the midpoint of its transformed track" {
  let (f, _) = picture_fx()
  let commits = []
  let (view, _) = zoom_view(f, 400.0, 200.0, build=(sc, page) => {
    let holder = f.ui.surface(sc, page, layout={
      ..@engine.LayoutStyle::default(),
      pad_l: 40.0,
      pad_t: 20.0,
    })
    f.ui.slider(
      sc,
      holder,
      11UL,
      "Volume",
      () => 0.0,
      _ => (),
      on_commit=v => commits.push(v),
      width_pt=80.0,
    )
    |> ignore
  })
  f.picture_frames()
  view.zoom_to(2.0)
  view.pan_by(240.0, 130.0) |> ignore
  f.picture_frames()
  let r = f.scene().window_rect(f.scene().find_unique_by_key(11UL)).unwrap()
  assert_eq((r.x, r.y, r.w), (20.0, 20.0, 160.0))
  f.drag((40.0, 40.0), (100.0, 40.0))
  assert_eq(commits, [0.5])
  assert_eq(view.offset(), (-60.0, -20.0))
}

///|
test "a picture the viewport clips away is not loaded until it is panned into view" {
  let (f, _) = picture_fx()
  let asked = Ref(0)
  let (view, _) = zoom_view(f, 800.0, 400.0, fitted=false, build=(sc, page) => {
    f.ui.image(
      sc,
      page,
      () => Load("offscreen", _ => asked.val += 1),
      alt="offscreen",
      layout={ ..zoom_box_layout(80.0, 40.0), margin_l: 600.0, },
    )
    |> ignore
  })
  f.picture_frames()
  // It begins at 300 in a viewport 200 wide and a window 480 wide.
  assert_eq(view.offset().0, -300.0)
  assert_eq((asked.val, f.driver.pictures_pending()), (0, false))
  view.pan_by(-1000.0, 1000.0) |> ignore
  f.picture_frames()
  assert_eq((asked.val, f.driver.pictures_pending()), (1, true))
}

///|
test "focus is brought into view through nested viewports, the inner one first" {
  let (f, _) = picture_fx()
  let inner = @widgets.ZoomPan::new(f.scope, fitted=false)
  let (outer, root) = zoom_view(f, 400.0, 200.0, build=(sc, page) => {
    f.ui.zoom_pan(
      sc,
      page,
      11UL,
      () => "inner",
      inner,
      (s, body) => {
        f.ui.button(s, body, 12UL, () => "Far", () => (), layout=l => {
          ..l,
          margin_l: 510.0,
        })
        |> ignore
      },
      size=() => (600.0, 120.0),
      layout=zoom_box_layout(160.0, 100.0),
    )
    |> ignore
  })
  let shown = (key : UInt64) => {
    f.scene().window_rect(f.scene().find_unique_by_key(key)).unwrap()
  }
  let inside = (r : @nb.Rect, box : @nb.Rect) => {
    r.x >= box.x && r.x + r.w <= box.x + box.w
  }
  for scale in [0.5, 2.0] {
    f.picture_frames()
    outer.zoom_to(scale)
    outer.pan_by(-5000.0, 0.0) |> ignore
    inner.center()
    f.picture_frames()
    f.driver.focus_id(root.id()) |> ignore
    for _ in 0..<2 {
      f.press(@engine.vk_tab) |> ignore
      f.picture_frames()
    }
    assert_true(f.on(12UL))
    assert_true(inside(shown(12UL), shown(11UL)))
    assert_true(inside(shown(12UL), @nb.Rect::new(0.0, 0.0, 200.0, 100.0)))
  }
}

///|
test "bounds hold for the first scale and a fit, and numbers that are none change nothing" {
  let (f, _) = picture_fx()
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  let make = (key : UInt64, v : @widgets.ZoomPan, w : Float, h : Float) => {
    f.ui.zoom_pan(
      f.scope,
      f.root,
      key,
      () => "Map",
      v,
      (_, _) => (),
      size=() => (w, h),
      layout=zoom_box_layout(200.0, 100.0),
    )
    |> ignore
  }
  let low = @widgets.ZoomPan::new(f.scope, max=0.75)
  let high = @widgets.ZoomPan::new(f.scope, min=2.0, fitted=false)
  let odd = @widgets.ZoomPan::new(f.scope, min=nan, max=nan)
  make(10UL, low, 120.0, 80.0)
  make(11UL, high, 120.0, 80.0)
  make(12UL, odd, 120.0, 80.0)
  f.picture_frames()
  assert_eq((low.scale(), high.scale(), odd.scale()), (0.75, 2.0, 1.0))
  low.zoom_by(1.25)
  assert_eq(low.scale(), 0.75)
  odd.zoom_to(1.5)
  let before = (odd.scale(), odd.offset())
  odd.zoom_to(3.0, center=(nan, 0.0))
  odd.zoom_to(3.0, center=(0.0, inf))
  odd.zoom_by(nan)
  odd.pan_by(nan, 1.0) |> ignore
  assert_eq((odd.scale(), odd.offset()), before)
}

///|
test "a fit of huge content stops at the smallest scale the engine draws" {
  let (f, _) = picture_fx()
  let (v, _) = zoom_view(f, 200.0, 200000.0)
  f.picture_frames()
  let id = f.scene().find_unique_by_key(part_key_of(10UL, 0x5A50434EUL))
  let h = f.scene().window_rect(id).unwrap().h.to_double()
  assert_true((h - 200000.0 * v.scale()).abs() < 0.01)
}

///|
test "a ZoomPan drives one viewport, and the next one takes over when it goes" {
  let (f, _) = picture_fx()
  let v = @widgets.ZoomPan::new(f.scope)
  let first = f.scope.child()
  let make = (sc, key : UInt64, w : Double) => {
    f.ui.zoom_pan(
      sc,
      f.root,
      key,
      () => "Shared",
      v,
      (_, _) => (),
      size=() => (1000.0, 80.0),
      layout=zoom_box_layout(w, 100.0),
    )
  }
  let a = make(first, 10UL, 200.0)
  let b = make(f.scope, 11UL, 300.0)
  f.picture_frames()
  assert_eq(v.scale(), 0.2)
  assert_eq((f.zoom_ax(a).value, f.zoom_ax(b).value), ("20%", "30%"))
  v.zoom_to(2.0)
  f.picture_frames()
  assert_eq((f.zoom_ax(a).value, f.zoom_ax(b).value), ("200%", "30%"))
  first.dispose()
  f.picture_frames()
  assert_eq(f.zoom_ax(b).value, "200%")
  v.fit()
  f.picture_frames()
  assert_eq((v.scale(), f.zoom_ax(b).value), (0.3, "30%"))
}

///|
test "two clicks with one elsewhere between them, or without times, are no double click" {
  let (f, _) = picture_fx()
  let (v, _) = zoom_view(f, 800.0, 400.0)
  f.picture_frames()
  let ms = 1_000_000UL
  f.drag((40.0, 40.0), (40.0, 40.0), now_ns=100UL * ms)
  f.drag((40.0, 120.0), (40.0, 120.0), now_ns=200UL * ms)
  f.drag((40.0, 40.0), (40.0, 40.0), now_ns=300UL * ms)
  assert_true(v.is_fitted())
  f.drag((40.0, 40.0), (40.0, 40.0), now_ns=400UL * ms)
  assert_false(v.is_fitted())
  v.fit()
  f.drag((40.0, 40.0), (40.0, 40.0))
  f.drag((40.0, 40.0), (40.0, 40.0))
  assert_true(v.is_fitted())
}

///|
test "a pointer that comes up 33 pt from its press presses nothing, also when no move was reported" {
  let (f, _) = picture_fx()
  let n = Ref(0)
  let (_, _) = zoom_view(f, 400.0, 200.0, build=(sc, page) => {
    f.ui.button(sc, page, 11UL, () => "Go", () => n.val += 1, layout=l => {
      l.with_w(Pt(100.0))
    })
    |> ignore
  })
  f.picture_frames()
  f.driver.push_pointer(5.0, 8.0, Down)
  f.driver.push_pointer(38.0, 8.0, Up)
  assert_eq(n.val, 0)
  f.drag((5.0, 8.0), (6.0, 8.0))
  assert_eq(n.val, 1)
}

///|
test "a resize in the middle of a pan goes on from where the content is" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 800.0, 400.0, fitted=false)
  f.picture_frames()
  f.driver.push_pointer(20.0, 40.0, Down)
  f.driver.push_pointer(30.0, 40.0, Move)
  f.picture_frames()
  root.write_layout(zoom_box_layout(300.0, 100.0)) |> ignore
  f.picture_frames()
  let x = view.offset().0
  f.driver.push_pointer(31.0, 40.0, Move)
  assert_true((view.offset().0 - x - 1.0).abs() < 0.01)
  f.driver.push_pointer(36.0, 40.0, Up)
  assert_true((view.offset().0 - x - 6.0).abs() < 0.01)
}

///|
test "dragging content that is all in view leaves it fitted" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 800.0, 400.0)
  f.picture_frames()
  f.drag((50.0, 20.0), (66.0, 20.0))
  assert_true(view.is_fitted())
  root.write_layout(zoom_box_layout(400.0, 200.0)) |> ignore
  f.picture_frames()
  assert_eq(view.scale(), 0.5)
}

///|
test "a wheel gesture that began as a zoom stays one when the modifier is let go" {
  let (f, _) = picture_fx()
  let (view, _) = zoom_view(f, 800.0, 400.0, fitted=false)
  f.picture_frames()
  let at = () => {
    let (x, y) = view.offset()
    ((100.0 - x) / view.scale(), (50.0 - y) / view.scale())
  }
  let point = at()
  let scroll = (mods, phase, momentum) => {
    f.driver.push_scroll(
      100.0,
      50.0,
      0.0,
      -10.0,
      precise=true,
      mods~,
      phase~,
      momentum~,
    )
    |> ignore
  }
  scroll(@engine.mod_ctrl, Began, None)
  let once = view.scale()
  scroll(0U, Ended, None)
  scroll(0U, None, Changed)
  assert_true((view.scale() - once * once * once).abs() < 1.0e-9)
  assert_true(zoom_near(at(), point))
  // And a pan stays one.
  let k = view.scale()
  scroll(0U, Began, None)
  scroll(@engine.mod_ctrl, Changed, None)
  assert_eq(view.scale(), k)
}

///|
/// One shaper for a whole test: a caret is measured in the shape the last frame made.
fn Fx::text_frames(
  self : Fx,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit raise {
  for _ in 0..<4 {
    let out = self.driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0)
    assert_true(out is (Staged(Accepted) | Unchanged))
  }
}

///|
test "typing keeps the caret in view, and selecting with the pointer moves nothing" {
  let (f, _) = picture_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let buffer = @signal.TextBuffer::new(f.scope)
  let (v, root) = zoom_view(f, 400.0, 200.0, fitted=false, build=(sc, page) => {
    f.driver.mount_text_field(
      sc,
      page,
      11UL,
      buffer,
      layout=zoom_box_layout(180.0, 32.0),
    )
    |> ignore
  })
  f.text_frames(shaper)
  v.zoom_to(2.0)
  v.pan_by(1000.0, 1000.0) |> ignore
  f.text_frames(shaper)
  f.drag((10.0, 15.0), (10.0, 15.0))
  f.text_frames(shaper)
  let caret = () => f.driver.ime_caret_rect().unwrap().1
  f.driver.push_key(@signal.KeyInput::text("abcdefghijklmnopqrs")) |> ignore
  f.text_frames(shaper)
  assert_true(caret().x >= 0.0 && caret().x + caret().w <= 200.0)
  let typed = f.driver.ime_caret_rect().unwrap().0
  f.driver.push_key(
    @signal.KeyInput::selector(@engine.sel_move_to_beginning_of_line),
  )
  |> ignore
  f.text_frames(shaper)
  assert_eq((typed, f.driver.ime_caret_rect().unwrap().0), (19, 0))
  assert_true(caret().x >= 0.0 && caret().x + caret().w <= 200.0)
  f.driver.focus_id(root.id()) |> ignore
  v.pan_by(1000.0, 0.0) |> ignore
  v.pan_by(-100.0, 0.0) |> ignore
  f.text_frames(shaper)
  let x = v.offset().0
  f.driver.push_pointer(120.0, 10.0, Down)
  f.text_frames(shaper)
  f.driver.push_pointer(135.0, 10.0, Move)
  f.text_frames(shaper)
  f.driver.push_pointer(135.0, 10.0, Up)
  f.text_frames(shaper)
  assert_eq(v.offset().0, x)
  assert_true(buffer.selected_text() != "")
}

///|
test "a list inside a zoom follows the finger, and its rows are pressed where they are shown" {
  let (f, _) = picture_fx()
  let active = f.scope.signal(0)
  let selected = f.scope.signal(0)
  let lists : Array[@signal.VirtualListHandle] = []
  let (v, _) = zoom_view(f, 400.0, 200.0, build=(sc, page) => {
    let holder = f.ui.surface(sc, page, layout=zoom_box_layout(100.0, 100.0))
    lists.push(
      f.ui.list(
        sc,
        holder,
        15UL,
        () => 80,
        viewport_h=100.0,
        active~,
        selected~,
        (_, _, _, _) => (),
      ),
    )
  })
  f.picture_frames()
  v.zoom_to(2.0)
  v.pan_by(5000.0, 5000.0) |> ignore
  f.picture_frames()
  let top = () => f.scene().window_rect(lists[0].row_id(0).unwrap()).unwrap().y
  let y = top()
  f.driver.push_scroll(30.0, 30.0, 0.0, 10.0, phase=Began) |> ignore
  f.picture_frames()
  assert_eq(top() - y, -10.0)
  f.drag((30.0, 60.0), (30.0, 60.0))
  assert_eq(selected.peek(), 1)
}

///|
test "a drag selects code in a zoom and pans nothing" {
  let (f, _) = picture_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let buffer = @signal.TextBuffer::new(
    f.scope,
    initial="alpha beta gamma",
    multiline=true,
  )
  let (view, _) = zoom_view(f, 400.0, 200.0, fitted=false, build=(sc, page) => {
    f.driver.mount_code_field(
      sc,
      page,
      11UL,
      buffer,
      layout=zoom_box_layout(120.0, 40.0),
    )
    |> ignore
  })
  f.text_frames(shaper)
  view.zoom_to(2.0)
  view.pan_by(1000.0, 1000.0) |> ignore
  f.text_frames(shaper)
  f.drag((2.0, 12.0), (86.0, 12.0), now_ns=100000000UL)
  assert_eq((buffer.selected_text(), view.offset().0), ("alpha", 0.0))
}

///|
test "a disabled zoom neither zooms nor pans, and what is in it works by pointer and key" {
  let (f, _) = picture_fx()
  let v = @widgets.ZoomPan::new(f.scope, fitted=false)
  let n = Ref(0)
  let root = f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Map",
    v,
    (sc, page) => {
      f.ui.button(sc, page, 11UL, () => "Go", () => n.val += 1) |> ignore
    },
    size=() => (400.0, 200.0),
    layout=zoom_box_layout(200.0, 100.0),
    enabled=() => false,
  )
  f.picture_frames()
  v.pan_by(1000.0, 1000.0) |> ignore
  f.picture_frames()
  let before = (v.scale(), v.offset())
  f.drag((15.0, 15.0), (15.0, 15.0))
  assert_eq(n.val, 1)
  f.drag((150.0, 80.0), (100.0, 40.0))
  f.driver.push_scroll(100.0, 50.0, 0.0, 9.0) |> ignore
  f.driver.push_scroll(100.0, 50.0, 0.0, 9.0, mods=@engine.mod_ctrl) |> ignore
  f.driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
  f.press(@engine.vk_tab) |> ignore
  assert_true(f.on(11UL))
  f.driver.push_key(@signal.KeyInput::chord(0U, '+')) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(n.val, 2)
  assert_eq((v.scale(), v.offset()), before)
  assert_false(f.driver.focus_id(root.id()))
}

///|
test "a card dropped in a zoom lands on the row under the pointer" {
  let (f, _) = picture_fx()
  let g = @widgets.DragGroup::new()
  let dropped = []
  let (view, _) = zoom_view(f, 200.0, 100.0, build=(sc, page) => {
    let src = f.ui.surface(sc, page, layout=zoom_box_layout(80.0, 14.0))
    f.ui.draggable(src, g, () => 1) |> ignore
    for i in 1..<4 {
      let target = f.ui.surface(sc, page, layout=zoom_box_layout(80.0, 14.0))
      f.ui.drop_target(target, g, _ => true, _ => dropped.push(i)) |> ignore
    }
  })
  f.picture_frames()
  view.zoom_to(2.0, center=(0.0, 0.0))
  f.picture_frames()
  f.drag((30.0, 10.0), (30.0, 90.0))
  assert_eq(dropped, [3])
}

///|
test "Tab to a text field out of view shows its caret, also with input between the frames" {
  let (f, _) = picture_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let text = Array::make(12, "abcd ").join("")
  let buffer = @signal.TextBuffer::new(f.scope, initial=text)
  let (v, root) = zoom_view(f, 800.0, 400.0, fitted=false, build=(sc, page) => {
    f.driver.mount_text_field(sc, page, 11UL, buffer, layout={
      ..zoom_box_layout(80.0, 24.0),
      margin_l: 600.0,
      margin_t: 300.0,
    })
    |> ignore
  })
  f.text_frames(shaper)
  v.zoom_to(2.0)
  v.pan_by(5000.0, 5000.0) |> ignore
  f.text_frames(shaper)
  f.driver.focus_id(root.id()) |> ignore
  f.text_frames(shaper)
  f.press(@engine.vk_tab) |> ignore
  for i in 0..<6 {
    f.driver.push_pointer(300.0 + Float::from_int(i), 300.0, Move)
    f.driver.frame_ext(shaper, viewport_w=480.0, viewport_h=640.0) |> ignore
    f.driver.push_pointer(310.0 + Float::from_int(i), 300.0, Move)
  }
  assert_true(f.on(11UL))
  let caret = f.driver.ime_caret_rect().unwrap().1
  let field = f.scene().window_rect(f.scene().find_unique_by_key(11UL)).unwrap()
  for r in [caret, field] {
    assert_true(r.x >= 0.0 && r.x + r.w <= 200.0)
    assert_true(r.y >= 0.0 && r.y + r.h <= 100.0)
  }
}

///|
test "a click queued during submit does not count as typing" {
  let (f, _) = picture_fx()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let buffer = @signal.TextBuffer::new(f.scope, initial="abcdefghijkl")
  let (v, _) = zoom_view(f, 400.0, 200.0, fitted=false, build=(sc, page) => {
    f.driver.mount_text_field(
      sc,
      page,
      11UL,
      buffer,
      layout=zoom_box_layout(180.0, 32.0),
    )
    |> ignore
  })
  f.text_frames(shaper)
  v.zoom_to(2.0)
  v.pan_by(1000.0, 1000.0) |> ignore
  v.pan_by(0.0, -20.0) |> ignore
  f.text_frames(shaper)
  let before = v.offset()
  f.scene().mark_dirty(@engine.dirty_paint)
  let mut queued = false
  let out = f.driver.frame_ext(shaper, submit=_ => {
    f.driver.push_pointer(60.0, 10.0, Down)
    f.driver.push_pointer(60.0, 10.0, Up)
    queued = f.driver.pending_input() > 0
    Accepted
  })
  assert_true(out is Staged(Accepted))
  assert_true(queued)
  assert_eq(f.driver.pending_input(), 0)
  f.text_frames(shaper)
  assert_true(f.on(11UL))
  assert_eq(v.offset(), before)
}

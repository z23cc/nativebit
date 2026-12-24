///|
/// A 200 x 100 viewport keyed 10 at the window's corner over content of `w` by `h`.
fn zoom_view(
  f : Fx,
  w : Float,
  h : Float,
  fitted~ : Bool = true,
  build~ : (@signal.Scope, @signal.NodeHandle) -> Unit = (_, _) => (),
) -> (@widgets.ZoomPan, @signal.NodeHandle) {
  let view = @widgets.ZoomPan::new(f.scope, fitted~)
  let root = f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Plan",
    view,
    build,
    size=() => (w, h),
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
      flex_shrink: 0.0,
    },
  )
  (view, root)
}

///|
fn zoom_near(a : (Double, Double), b : (Double, Double)) -> Bool {
  (a.0 - b.0).abs() < 0.01 && (a.1 - b.1).abs() < 0.01
}

///|
fn Fx::drag(
  self : Fx,
  from : (Float, Float),
  to : (Float, Float),
  now_ns~ : UInt64 = 0UL,
) -> Unit {
  self.driver.push_pointer(from.0, from.1, Down, now_ns~)
  self.driver.push_pointer(to.0, to.1, Move, now_ns~)
  self.driver.push_pointer(to.0, to.1, Up, now_ns~)
}

///|
fn Fx::zoom_ax(self : Fx, node : @signal.NodeHandle) -> AxView raise {
  let id = node.id()
  let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  for r in ax_view(self.driver.encode_ax_packet_v7(1U).unwrap()) {
    if r.packed == packed {
      return r
    }
  }
  fail("no AX record")
}

///|
test "content starts fitted and centred, and a fit follows the viewport until something zooms" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 800.0, 200.0)
  f.picture_frames()
  assert_eq(view.scale(), 0.25)
  assert_true(zoom_near(view.offset(), (0.0, 25.0)))
  assert_eq(view.visible_rect(), @nb.Rect::new(0.0, 0.0, 800.0, 200.0))
  let ax = f.zoom_ax(root)
  assert_eq((ax.label, ax.value), ("Plan", "25%"))
  root.write_layout({
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(100.0)),
    overflow: Clip,
  })
  |> ignore
  f.picture_frames()
  assert_eq(view.scale(), 0.5)
  view.zoom_to(1.0)
  let middle = () => {
    let r = view.visible_rect()
    ((r.x + r.w * 0.5).to_double(), (r.y + r.h * 0.5).to_double())
  }
  assert_true(zoom_near(middle(), (400.0, 100.0)))
  view.pan_by(-50.0, 20.0) |> ignore
  let before = middle()
  root.write_layout({
    ..@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(60.0)),
    overflow: Clip,
  })
  |> ignore
  f.picture_frames()
  assert_eq(view.scale(), 1.0)
  assert_true(zoom_near(middle(), before))
}

///|
test "the wheel pans, with a modifier it zooms at the pointer, and an edge ends both" {
  let (f, _) = picture_fx()
  let (view, _) = zoom_view(f, 400.0, 400.0, fitted=false)
  f.picture_frames()
  view.zoom_to(1.0)
  assert_true(view.pan_by(1000.0, 1000.0))
  assert_true(zoom_near(view.offset(), (0.0, 0.0)))
  assert_false(f.driver.push_scroll(50.0, 50.0, 0.0, -10.0))
  assert_true(f.driver.push_scroll(50.0, 50.0, 10.0, 20.0))
  assert_true(zoom_near(view.offset(), (-10.0, -20.0)))
  let at = () => {
    let (x, y) = view.offset()
    ((150.0 - x) / view.scale(), (40.0 - y) / view.scale())
  }
  let before = at()
  f.driver.push_scroll(150.0, 40.0, 0.0, -30.0, mods=@engine.mod_ctrl) |> ignore
  assert_true(view.scale() > 1.3)
  assert_true(zoom_near(at(), before))
  f.driver.push_scroll(150.0, 40.0, 0.0, -9000.0, mods=@engine.mod_ctrl)
  |> ignore
  assert_eq(view.scale(), 8.0)
  f.driver.push_scroll(150.0, 40.0, 0.0, 9000.0, mods=@engine.mod_ctrl)
  |> ignore
  assert_eq(view.scale(), 0.1)
  assert_true(zoom_near(view.offset(), (80.0, 30.0)))
}

///|
test "a press reaches a button, a drag from it pans and presses nothing" {
  let (f, _) = picture_fx()
  let presses = Ref(0)
  let (view, _) = zoom_view(f, 400.0, 200.0, fitted=false, build=(sc, page) => {
    f.ui.button(sc, page, 11UL, () => "Go", () => presses.val += 1) |> ignore
  })
  f.picture_frames()
  view.zoom_to(2.0)
  view.pan_by(1000.0, 1000.0) |> ignore
  f.picture_frames()
  let shown = f.scene().window_rect(f.scene().find_unique_by_key(11UL)).unwrap()
  let at = (shown.x + shown.w - 4.0, shown.y + shown.h - 4.0)
  f.drag(at, at)
  assert_eq(presses.val, 1)
  f.drag(at, (at.0 - 30.0, at.1 - 10.0))
  assert_eq(presses.val, 1)
  assert_true(zoom_near(view.offset(), (-30.0, -10.0)))
}

///|
test "a double click goes to 100 % at the pointer and back to fit" {
  let (f, _) = picture_fx()
  let (view, _) = zoom_view(f, 800.0, 400.0)
  f.picture_frames()
  let ms = 1_000_000UL
  f.drag((50.0, 50.0), (50.0, 50.0), now_ns=1000UL * ms)
  assert_true(view.is_fitted())
  f.drag((51.0, 50.0), (51.0, 50.0), now_ns=1200UL * ms)
  assert_eq(view.scale(), 1.0)
  // The point under the pointer, 204 of 800 along, stayed there.
  assert_true(zoom_near(view.offset(), (51.0 - 204.0, 50.0 - 200.0)))
  // A third click is the first of the next pair.
  f.drag((51.0, 50.0), (51.0, 50.0), now_ns=1300UL * ms)
  assert_eq(view.scale(), 1.0)
  f.drag((51.0, 50.0), (51.0, 50.0), now_ns=1400UL * ms)
  assert_true(view.is_fitted())
  f.drag((51.0, 50.0), (51.0, 50.0), now_ns=2000UL * ms)
  f.drag((51.0, 50.0), (51.0, 50.0), now_ns=2600UL * ms)
  assert_true(view.is_fitted())
}

///|
test "keys zoom and pan from anywhere inside, and a field keeps what is typed in it" {
  let (f, _) = picture_fx()
  let text = Ref("")
  let (view, root) = zoom_view(f, 400.0, 400.0, build=(sc, page) => {
    let buffer = @signal.TextBuffer::new(sc, initial="ab")
    f.driver.mount_text_field(sc, page, 11UL, buffer) |> ignore
    sc.effect(() => text.val = buffer.text())
  })
  f.picture_frames()
  assert_true(f.driver.focus_id(root.id()))
  let char = (c : Char) => {
    f.driver.push_key(@signal.KeyInput::chord(0U, c)) |> ignore
  }
  char('1')
  assert_eq(view.scale(), 1.0)
  char('+')
  assert_eq(view.scale(), 1.25)
  char('-')
  assert_eq(view.scale(), 1.0)
  view.center()
  let (x, y) = view.offset()
  f.press(@engine.vk_right) |> ignore
  assert_true(zoom_near(view.offset(), (x - 48.0, y)))
  f.press(@engine.vk_home) |> ignore
  assert_true(zoom_near(view.offset(), (x, y)))
  char('0')
  assert_true(view.is_fitted())
  // Inside a field all of them edit.
  char('1')
  f.picture_frames()
  let field = f.scene().find_unique_by_key(11UL)
  assert_true(f.driver.focus_id(field))
  f.picture_frames()
  let before = (view.scale(), view.offset())
  for c in ['+', '-', '0', '1'] {
    char(c)
  }
  f.press(@engine.vk_home) |> ignore
  f.press(@engine.vk_right) |> ignore
  assert_eq((view.scale(), view.offset()), before)
}

///|
test "Tab reaches a control that is out of view and pans to it" {
  let (f, _) = picture_fx()
  let (view, root) = zoom_view(f, 1000.0, 600.0, fitted=false, build=(sc, page) => {
    let far = f.ui.surface(sc, page, layout={
      ..@engine.LayoutStyle::default(),
      pad_l: 800.0,
      pad_t: 500.0,
      flex_shrink: 0.0,
    })
    f.ui.button(sc, far, 11UL, () => "Far", () => ()) |> ignore
  })
  f.picture_frames()
  view.pan_by(5000.0, 5000.0) |> ignore
  f.picture_frames()
  assert_true(f.driver.focus_id(root.id()))
  f.press(@engine.vk_tab) |> ignore
  f.picture_frames()
  let far = f.scene().find_unique_by_key(11UL)
  assert_eq(f.focused(), far)
  let r = f.scene().window_rect(far).unwrap()
  assert_true(r.x >= 0.0 && r.x + r.w <= 200.0)
  assert_true(r.y >= 0.0 && r.y + r.h <= 100.0)
  assert_eq(f.scene().scroll_limits(root.id()), (0.0, 0.0))
}

///|
test "zoom buttons stop at the bounds and hand focus on" {
  let (f, _) = picture_fx()
  let (view, _) = zoom_view(f, 400.0, 400.0)
  f.ui.zoom_controls(f.scope, f.root, 20UL, view) |> ignore
  f.picture_frames()
  // Fit, at 25 %, is above the 10 % floor.
  let part = (salt : UInt64) => part_key_of(20UL, salt)
  f.click_key(part(0x5A434F55UL))
  f.picture_frames()
  assert_eq(view.scale(), 0.2)
  let more = f.scene().find_unique_by_key(part(0x5A43494EUL))
  assert_true(f.driver.focus_id(more))
  f.picture_frames()
  view.zoom_to(8.0)
  f.picture_frames()
  assert_eq(f.focused(), f.scene().find_unique_by_key(part(0x5A434F55UL)))
  f.click_key(part(0x5A434654UL))
  assert_true(view.is_fitted())
}

///|
test "smart magnification toggles fit and actual size around the tapped point" {
  let (f, _) = picture_fx()
  let (view, _) = zoom_view(f, 400, 200)
  f.picture_frames()
  assert_eq(view.scale(), 0.5)
  assert_true(f.driver.push_pinch(60, 30, 1, Smart))
  assert_eq(view.scale(), 1.0)
  assert_true(zoom_near(view.offset(), (-60.0, -30.0)))
  f.picture_frames()
  assert_true(f.driver.push_pinch(60, 30, 1, Smart))
  assert_eq(view.scale(), 0.5)
}

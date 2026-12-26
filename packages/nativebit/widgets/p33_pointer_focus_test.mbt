///|
fn p33_page(f : Fx) -> @signal.NodeHandle {
  f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(200.0)).with_w(Pt(300.0)),
    direction: Column,
    overflow: Clip,
    flex_shrink: 0.0,
  })
}

///|
fn p33_gap(f : Fx, parent : @signal.NodeHandle, h : Float) -> Unit {
  f.ui.surface(f.scope, parent, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(h)),
    flex_shrink: 0.0,
  })
  |> ignore
}

///|
test "P33 pressing a clipped or edge-aligned button leaves it under the pointer until release" {
  for layered in [false, true] {
    for top in ([166.0, 180.0] : Array[Float]) {
      let f = if layered { layered_fx() } else { fx() }
      let page = p33_page(f)
      p33_gap(f, page, top)
      let n = Ref(0)
      f.ui.button(f.scope, page, 50UL, () => "Go", () => n.val += 1) |> ignore
      p33_gap(f, page, 400.0)
      f.frame()
      let button = f.key_rect(50UL)
      assert_eq(button.y, top)
      f.p33_click(button.x + 5.0, 198.0)
      assert_eq(n.val, 1)
      assert_eq(f.scene().scroll_offset_d(page.id()).unwrap().1, 0.0)
    }
  }
}

///|
test "P33 pressing a partly visible list activates the original row without scrolling its parent" {
  for layered in [false, true] {
    let f = if layered { layered_fx() } else { fx() }
    let page = p33_page(f)
    p33_gap(f, page, 100.0)
    let picked = []
    let list = f.ui.list(
      f.scope,
      page,
      60UL,
      () => 50,
      viewport_h=180.0,
      active=f.scope.signal(-1),
      selected=f.scope.signal(-1),
      (_, _, _, _) => (),
      on_activate=i => picked.push(i),
    )
    p33_gap(f, page, 400.0)
    f.frame()
    let r = f.scene().abs_rect(list.row_id(1).unwrap()).unwrap()
    f.p33_click(r.x + 5.0, r.y + r.h / 2.0)
    assert_eq(picked, [1])
    assert_eq(f.scene().scroll_offset_d(page.id()).unwrap().1, 0.0)
  }
}

///|
test "P33 a modal without autofocus takes and traps the prior keyboard focus" {
  let f = layered_fx()
  let open = f.scope.signal(false)
  let behind = f.ui.button(f.scope, f.root, 50UL, () => "Behind", () => ())
  f.driver.show_layer(
    f.scope,
    () => open.get(),
    @signal.LayerSpec::new(900UL, modal=true),
    (s, mount) => {
      f.ui.button(s, mount, 51UL, () => "Inside", () => ()) |> ignore
    },
  )
  |> ignore
  f.frame()
  assert_true(f.driver.focus_id(behind.id()))
  f.frame()
  open.set(true)
  f.frame()
  f.frame()
  let inside = f.scene().find_unique_by_key(51UL)
  assert_true(inside.is_present())
  assert_eq(f.focused(), inside)
  f.step_key(@engine.vk_tab)
  assert_eq(f.focused(), inside)
}

///|
test "P33 shrinking the viewport below a composing field preserves its focus and IME session" {
  for layered in [false, true] {
    let f = if layered { layered_fx() } else { fx() }
    p33_gap(f, f.root, 300.0)
    let buf = @signal.TextBuffer::new(f.scope, initial="")
    let field = f.driver
      .mount_text_field(f.scope, f.root, 70UL, buf, layout={
        ..@engine.LayoutStyle::default().with_h(Pt(24.0)).with_w(Pt(100.0)),
        flex_shrink: 0.0,
      })
      .unwrap()
    f.frame()
    assert_true(f.driver.focus_id(field.id()))
    f.frame()
    let session = f.driver.ime_session()
    assert_true(f.driver.push_ime_marked("ni", session~))
    assert_true(
      f.driver.frame(
        @engine.DeterministicMetricsShaper::new(),
        viewport_w=480.0,
        viewport_h=280.0,
      )
      is Staged(Accepted),
    )
    assert_true(f.key_rect(70UL).y >= 280.0)
    assert_true(f.is_focused(field))
    assert_true(buf.is_composing())
    assert_eq(f.driver.ime_session(), session)
  }
}

///|
test "P33 Tab traverses visible row buttons then exits a 300-row virtual list" {
  let f = fx()
  let list = f.ui.list(
    f.scope,
    f.root,
    60UL,
    () => 300,
    viewport_h=140.0,
    active=f.scope.signal(-1),
    selected=f.scope.signal(-1),
    (s, row, i, _) => {
      f.ui.button(s, row, 1000UL + i.to_uint64(), () => "Row \{i}", () => ())
      |> ignore
    },
  )
  let after = f.ui.button(f.scope, f.root, 50UL, () => "After", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_eq(f.focused(), list.id())
  let viewport = f.scene().abs_rect(list.id()).unwrap()
  let visible = []
  for i in 0..<list.mounted_rows() {
    let key = 1000UL + i.to_uint64()
    if f.key_rect(key).intersect(viewport) is Some(_) {
      visible.push(key)
    }
  }
  assert_true(!visible.is_empty() && visible.length() < list.mounted_rows())
  for key in visible {
    f.step_key(@engine.vk_tab)
    assert_true(f.on(key))
  }
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(after))
  assert_eq(f.scene().scroll_offset_d(list.id()).unwrap().1, 0.0)
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_true(f.on(visible[visible.length() - 1]))
}

///|
test "P33 smooth scrolling after idle advances over multiple frames" {
  let f = fx()
  let area = f.ui.scroll_area(f.scope, f.root, 20UL, height=100.0)
  p33_gap(f, area.viewport, 1000.0)
  f.driver.set_frame_time_ns(1_000_000_000UL)
  f.frame()
  f.frame()
  area.scroll.set_offset(0.0, 600.0, smooth=true)
  let mut previous = 0.0
  let mut intermediate = false
  for i in 0..<32 {
    f.driver.set_frame_time_ns(11_000_000_000UL + i.to_uint64() * 17_000_000UL)
    f.frame()
    let offset = area.scroll.offset().1
    assert_true(offset >= previous && offset <= 600.0)
    if offset > 0.0 && offset < 600.0 {
      intermediate = true
    }
    previous = offset
  }
  assert_true(intermediate)
  assert_eq(previous, 600.0)
}

///|
test "P33 a wheel event interrupts smooth scrolling" {
  let f = fx()
  let area = f.ui.scroll_area(f.scope, f.root, 20UL, height=100.0)
  p33_gap(f, area.viewport, 1000.0)
  f.driver.set_frame_time_ns(1_000_000_000UL)
  f.frame()
  f.frame()
  area.scroll.set_offset(0.0, 600.0, smooth=true)
  for i in 1..<5 {
    f.driver.set_frame_time_ns(1_000_000_000UL + i.to_uint64() * 17_000_000UL)
    f.frame()
  }
  let y = area.scroll.offset().1
  assert_true(y > 0.0 && y < 600.0)
  assert_true(f.driver.push_scroll(20.0, 20.0, 0.0, -30.0))
  f.frame()
  let stopped = area.scroll.offset().1
  assert_true(stopped < y)
  f.driver.set_frame_time_ns(2_000_000_000UL)
  f.frame()
  assert_eq(area.scroll.offset().1, stopped)
}

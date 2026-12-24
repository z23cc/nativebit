///|
test "RTL scrollbar uses the same start for keys, dragging and AX" {
  let f = fx(w=240)
  f.driver.bind_direction(f.scope, () => Rtl)
  let area = f.ui.scroll_area(
    f.scope,
    f.root,
    20UL,
    height=100,
    horizontal=true,
    vertical=false,
    auto_hide=false,
  )
  f.ui.surface(
    f.scope,
    area.viewport,
    layout=@engine.LayoutStyle::default().with_w(Pt(720)).with_h(Pt(50)),
  )
  |> ignore
  f.frame()
  let s = area.scroll
  assert_true(s.at_edge().2)
  f.step_key(@engine.vk_tab)
  assert_eq(f.focused(), area.viewport.id())
  f.step_key(@engine.vk_left)
  assert_eq(s.offset().0, 36.0)
  f.step_key(@engine.vk_right)
  assert_eq(s.offset().0, 0.0)
  f.step_key(@engine.vk_tab)
  let track = f.focused()
  let thumb = f.scene().children_ids(track)[0]
  let start = f.scene().abs_rect(thumb).unwrap()
  let bar = f.scene().abs_rect(track).unwrap()
  assert_eq(start.x + start.w, bar.x + bar.w)
  let x = start.x + start.w / 2
  let y = bar.y + bar.h / 2
  let travel = (bar.w - start.w) / 2
  f.p33_pointer(x, y, Down)
  f.p33_pointer(x - travel, y, Move)
  f.p33_pointer(x - travel, y, Up)
  assert_eq(s.offset().0, 240.0)
  assert_eq(f.scene().abs_rect(thumb).unwrap().x, start.x - travel)
  assert_true(
    f.ax().any(r => r.label == "Horizontal scroll" && r.value == "50%"),
  )
  f.step_key(@engine.vk_end)
  assert_true(s.at_edge().0)
}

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

///|
test "split code and its overview keep physical x inside an RTL page" {
  let f = fx(w=480, h=400)
  let rtl = f.scope.signal(true)
  f.driver.bind_direction(f.scope, () => if rtl.get() { Rtl } else { Ltr })
  let line = "one two three ".repeat(40)
  let view = f.ui.diff_view(
    f.scope,
    f.root,
    4UL,
    () => Texts(line + "1", line + "2"),
    viewport_h=100,
    overview=true,
  )
  let left = view.left.horizontal
  let right = view.right.unwrap().horizontal
  let editor = @widgets.CodeEditor::new(
    f.driver,
    f.scope,
    line,
    language=MoonBit,
  )
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    editor,
    width=380,
    height=160,
  )
  f.frame()
  assert_eq(f.driver.direction(field.scope()), Ltr)
  assert_eq(left.direction(), Ltr)
  assert_eq(right.direction(), Ltr)
  assert_true(
    f.scene().abs_rect(left.node.id()).unwrap().x <
    f.scene().abs_rect(right.node.id()).unwrap().x,
  )
  left.set_offset(76, 0)
  f.frame()
  assert_eq(right.offset().0, 76.0)
  rtl.set(false)
  f.frame()
  assert_eq(f.scene().scroll_offset_d(right.node.id()).unwrap().0, 76.0)
}

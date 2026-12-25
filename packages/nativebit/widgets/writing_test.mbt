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
    auto_hide=() => false,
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

///|
test "a key cap stays LTR and a displayed link isolates tokens without changing the accessible name" {
  let f = fx(w=800)
  let rtl = f.scope.signal(true)
  f.driver.bind_direction(f.scope, () => if rtl.get() { Rtl } else { Ltr })
  let cap = f.ui.kbd(f.scope, f.root, () => "⌘K")
  let label = "افتح ⌘K https://host/a /tmp/b v1.2.3 `a + b`"
  let link = f.ui.link(f.scope, f.root, 2UL, () => label, () => ())
  f.frame()
  let key = f.scene().children_ids(cap.id())[0]
  assert_true(f.driver.direction_at(key) is Ltr)
  assert_true(f.scene().text_of(key) is Some(("⌘K", _)))
  let id = f.scene().children_ids(link.id())[0]
  let text = () => f.scene().text_of(id).unwrap().0
  assert_eq(
    text(),
    "افتح \u{2066}⌘K\u{2069} \u{2066}https://host/a\u{2069} \u{2066}/tmp/b\u{2069} \u{2066}v1.2.3\u{2069} \u{2066}`a + b`\u{2069}",
  )
  assert_true(f.ax().any(n => n.label == label))
  rtl.set(false)
  f.frame()
  assert_eq(text(), label)
}

///|
test "horizontal virtual rows start on the right and reveal the same source index when mirrored" {
  let f = fx(w=240)
  let rtl = f.scope.signal(true)
  f.driver.bind_direction(f.scope, () => if rtl.get() { Rtl } else { Ltr })
  let active = f.scope.signal(0)
  let h = f.ui.lazy_list(
    f.scope,
    f.root,
    60UL,
    () => 100,
    item_pt=80,
    viewport_h=48,
    vertical=false,
    active~,
    selected=f.scope.signal(0),
    (_, _, _, _) => (),
  )
  f.frame()
  let x = i => f.scene().abs_rect(h.row(i).unwrap().id()).unwrap().x
  assert_true(x(0) > x(1))
  h.into_view(7)
  f.frame()
  assert_eq(h.window().0, 5)
  assert_eq(h.scroll.offset().0, 400.0)
  assert_true(x(6) > x(7))
  rtl.set(false)
  f.frame()
  assert_eq(h.window().0, 5)
  assert_true(x(6) < x(7))
}

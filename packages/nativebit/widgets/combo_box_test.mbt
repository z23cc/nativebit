///|
test "combo box works inside a modal dialog and in the page" {
  for in_dialog in [false, true] {
    let f = layered_fx()
    let model = f.scope.signal(@widgets.SelectModel::closed())
    let chosen = f.scope.signal(2UL)
    let shown = f.scope.signal(true)
    let picked : Array[UInt64] = []
    let options = () => {
      [
        @widgets.SelectOption::new(1UL, "Apple"),
        @widgets.SelectOption::new(2UL, "Banana"),
        @widgets.SelectOption::new(3UL, "Cherry", disabled=true),
        @widgets.SelectOption::new(4UL, "Grape"),
      ]
    }
    let build = (s : @signal.Scope, parent : @signal.NodeHandle) => {
      f.ui.button(s, parent, 10UL, () => "First", () => ()) |> ignore
      f.ui.combo_box(
        s,
        parent,
        50UL,
        "Fruit",
        options,
        () => chosen.get(),
        k => {
          picked.push(if f.on(50UL) { k } else { 0UL })
          chosen.set(k)
        },
        model,
      )
      |> ignore
      f.ui.button(s, parent, 11UL, () => "Last", () => ()) |> ignore
    }
    if in_dialog {
      f.ui.dialog(f.scope, 90UL, () => shown.get(), "Dialog", build, _ => {
        shown.set(false)
      })
      |> ignore
    } else {
      build(f.scope, f.root)
    }
    f.frame()
    f.frame()
    let field = part_key_of(50UL, 0x434D425F494E5055UL)
    let labels = () => f.ax().filter(n => n.role == 20U).map(n => n.label)
    f.click_key(50UL)
    f.frame()
    assert_true(f.on(field))
    assert_eq(model.peek().active, 1)
    f.driver.push_key(@signal.KeyInput::text("a")) |> ignore
    f.frame()
    assert_true(model.peek().open && f.on(field))
    assert_eq(labels(), ["Apple", "Grape", "Banana"])
    f.step_key(@engine.vk_escape)
    assert_false(model.peek().open)
    assert_true(shown.peek() && f.on(50UL))
    f.step_key(@engine.vk_return)
    assert_true(model.peek().open && f.on(field))
    assert_eq(labels(), ["Apple", "Banana", "Cherry", "Grape"])
    f.step_key(@engine.vk_tab)
    assert_false(model.peek().open)
    assert_true(f.on(50UL))
    f.step_key(@engine.vk_down)
    f.step_key(@engine.vk_down)
    f.step_key(@engine.vk_return)
    assert_eq(picked, [4UL])
    assert_true(f.on(50UL))
    f.click_key(50UL)
    f.frame()
    f.click_key(part_key_of(50UL, 0x434D425F524F5701UL))
    assert_eq(picked, [4UL, 2UL])
    f.frame()
    assert_true(f.on(50UL))
    f.click_key(50UL)
    f.frame()
    f.click_key(50UL)
    f.frame()
    assert_false(model.peek().open)
    assert_true(f.on(50UL))
    f.step_key(@engine.vk_tab)
    assert_true(f.on(11UL))
    f.step_key(@engine.vk_escape)
    assert_eq(shown.peek(), !in_dialog)
  }
}

///|
let combo_field : UInt64 = part_key_of(50UL, 0x434D425F494E5055UL)

///|
fn combo_slot(slot : Int32) -> UInt64 {
  part_key_of(50UL, 0x434D425F524F5700UL + slot.to_uint64())
}

///|
priv struct ComboTest {
  f : Fx
  model : @signal.Signal[@widgets.SelectModel]
  source : @signal.Signal[Array[@widgets.SelectOption]]
  enabled : @signal.Signal[Bool]
  picks : Array[(UInt64, Bool)]
}

///|
fn make_combo(
  f : Fx,
  options~ : Array[@widgets.SelectOption] = [
    @widgets.SelectOption::new(1UL, "Lime"),
    @widgets.SelectOption::new(2UL, "Apple"),
    @widgets.SelectOption::new(3UL, "Apricot"),
    @widgets.SelectOption::new(4UL, "Avocado"),
    @widgets.SelectOption::new(5UL, "Almond"),
  ],
  rows~ : Int32 = 5,
  height~ : Float = 640.0,
) -> ComboTest raise {
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let source = f.scope.signal(options)
  let selected = f.scope.signal(options[0].key)
  let enabled = f.scope.signal(true)
  let picks = []
  f.ui.combo_box(
    f.scope,
    f.root,
    50UL,
    "Fruit",
    () => source.get(),
    () => selected.get(),
    key => {
      picks.push((key, f.on(50UL)))
      selected.set(key)
    },
    model,
    enabled=() => enabled.get(),
    visible_rows=rows,
  )
  |> ignore
  assert_true(
    f.driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480.0,
      viewport_h=height,
    )
    is Staged(Accepted),
  )
  { f, model, source, enabled, picks, }
}

///|
fn ComboTest::open(self : ComboTest) -> Unit raise {
  self.f.click_key(50UL)
  self.f.frame()
  assert_true(self.model.peek().open && self.f.on(combo_field))
}

///|
fn ComboTest::type_text(self : ComboTest, text : String) -> Unit raise {
  self.f.driver.push_key(@signal.KeyInput::text(text)) |> ignore
  self.f.frame()
}

///|
fn ComboTest::labels(
  self : ComboTest,
  flags~ : UInt32 = 0U,
) -> Array[String] raise {
  self.f
  .ax()
  .filter(n => n.role == 20U && has(n.flags, flags))
  .map(n => n.label)
}

///|
fn ComboTest::check_active(
  self : ComboTest,
  active : Int32,
  top : Int32,
  label : String,
) -> Unit raise {
  assert_eq(self.model.peek(), { open: true, active, top, })
  assert_eq(self.labels(flags=ax_active), [label])
}

///|
test "combo Return and row click pick once after focus returns, then reopen unfiltered" {
  for click in [false, true] {
    let f = layered_fx()
    let t = make_combo(f)
    t.open()
    t.type_text("ap")
    assert_eq(t.labels(), ["Apple", "Apricot"])
    if click {
      f.click_key(combo_slot(1))
      f.frame()
    } else {
      f.step_key(@engine.vk_return)
    }
    assert_false(t.model.peek().open)
    assert_true(f.on(50UL))
    t.open()
    assert_eq(t.picks, [(if click { 3UL } else { 2UL }, true)])
    assert_eq(f.ax_by_key(combo_field).value, "")
    assert_eq(t.labels(), t.source.peek().map(o => o.label))
  }
}

///|
test "combo Escape, Tab in either direction and outside press discard the query without picking" {
  let f = layered_fx()
  let t = make_combo(f)
  t.open()
  for
    key in [
      Some((@engine.vk_escape, 0U)),
      Some((@engine.vk_tab, 0U)),
      Some((@engine.vk_tab, @engine.mod_shift)),
      None,
    ] {
    t.type_text("ap")
    assert_eq(t.labels(), ["Apple", "Apricot"])
    match key {
      Some((code, mods)) => f.press(code, mods~) |> ignore
      None => {
        f.driver.push_pointer(400.0, 600.0, Down)
        f.driver.push_pointer(400.0, 600.0, Up)
      }
    }
    f.frame()
    assert_false(t.model.peek().open)
    assert_true(f.on(50UL))
    t.open()
    assert_eq(t.picks, [])
    assert_eq(f.ax_by_key(combo_field).value, "")
    assert_eq(t.labels(), t.source.peek().map(o => o.label))
  }
}

///|
test "combo skips disabled options at both page edges and in ranked matches" {
  let f = layered_fx()
  let t = make_combo(f, rows=2, options=[
    @widgets.SelectOption::new(1UL, "Pear"),
    @widgets.SelectOption::new(2UL, "Apple", disabled=true),
    @widgets.SelectOption::new(3UL, "Plum", disabled=true),
    @widgets.SelectOption::new(4UL, "Pineapple"),
  ])
  t.open()
  for
    (next, prev) in [
      (@engine.vk_down, @engine.vk_up),
      (@engine.vk_page_down, @engine.vk_page_up),
    ] {
    f.step_key(next)
    t.check_active(3, 2, "Pineapple")
    f.step_key(prev)
    t.check_active(0, 0, "Pear")
  }
  t.type_text("apple")
  assert_eq(t.labels(), ["Apple", "Pineapple"])
  t.check_active(1, 0, "Pineapple")
  f.click_key(combo_slot(0))
  f.frame()
  assert_eq(t.picks, [])
  t.check_active(1, 0, "Pineapple")
}

///|
test "combo Return leaves disabled-only and empty matches open" {
  let f = layered_fx()
  let t = make_combo(f, options=[
    @widgets.SelectOption::new(1UL, "Pear"),
    @widgets.SelectOption::new(2UL, "Plum", disabled=true),
  ])
  t.open()
  for (text, labels) in [("pl", ["Plum"]), ("x", [])] {
    t.type_text(text)
    assert_eq(t.labels(), labels)
    assert_eq(t.labels(flags=ax_active), [])
    f.step_key(@engine.vk_return)
    assert_eq(t.model.peek(), { open: true, active: -1, top: 0, })
    assert_true(f.on(combo_field))
    assert_eq(t.picks, [])
  }
  let empty = f
    .scene()
    .find_unique_by_key(part_key_of(50UL, 0x434D425F4E4F4E45UL))
  assert_eq(f.scene().text_of(empty).unwrap().0, "No matches")
}

///|
test "combo query edits reset a scrolled window even on Backspace to a previous query" {
  let f = layered_fx()
  let t = make_combo(f, rows=2)
  t.open()
  f.step_key(@engine.vk_page_down)
  t.check_active(2, 2, "Apricot")
  t.type_text("a")
  t.check_active(0, 0, "Apple")
  f.step_key(@engine.vk_page_down)
  t.check_active(2, 2, "Apricot")
  t.type_text("l")
  t.check_active(0, 0, "Almond")
  f.driver.push_key({
    ..@signal.KeyInput::key(@engine.vk_backspace),
    selector: @engine.sel_delete_backward,
  })
  |> ignore
  f.frame()
  assert_eq(f.ax_by_key(combo_field).value, "a")
  t.check_active(0, 0, "Apple")
}

///|
test "combo keeps the committed query and scrolled row during IME insertion and replacement" {
  for replace in [false, true] {
    let f = layered_fx()
    let t = make_combo(f, rows=2)
    t.open()
    t.type_text("a")
    f.step_key(@engine.vk_page_down)
    t.check_active(2, 2, "Apricot")
    let before = t.labels()
    if replace {
      assert_eq(
        f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'a')),
        L2,
      )
      f.frame()
    }
    let session = f.driver.ime_session()
    let text = if replace { "lime" } else { "p" }
    assert_true(f.driver.push_ime_marked(text, session~))
    f.frame()
    assert_eq(t.labels(), before)
    t.check_active(2, 2, "Apricot")
    f.step_key(@engine.vk_return)
    assert_eq(t.picks, [])
    assert_eq(t.labels(), before)
    t.check_active(2, 2, "Apricot")
    assert_true(f.driver.push_ime_commit(text, session~))
    f.frame()
    let expected = if replace { ["Lime"] } else { ["Apple", "Apricot"] }
    assert_eq(t.labels(), expected)
    t.check_active(0, 0, expected[0])
  }
}

///|
test "combo follows active and selected keys through reordering, renaming and loss of the active option" {
  for remove in [false, true] {
    let f = layered_fx()
    let t = make_combo(f)
    t.open()
    f.step_key(@engine.vk_down)
    t.check_active(1, 0, "Apple")
    let old = t.source.peek()
    let renamed = { ..old[0], label: "Key lime", }
    t.source.set([old[2], renamed, old[1]])
    f.frame()
    t.check_active(2, 0, "Apple")
    let value = f
      .scene()
      .find_unique_by_key(part_key_of(50UL, 0x434D425F56414C55UL))
    assert_eq(f.scene().text_of(value).unwrap().0, "Key lime")
    assert_eq(f.ax_by_key(50UL).value, "Key lime")
    let remaining = [old[2], renamed]
    if !remove {
      remaining.push({ ..old[1], disabled: true, })
    }
    t.source.set(remaining)
    f.frame()
    t.check_active(1, 0, "Key lime")
    f.step_key(@engine.vk_return)
    assert_eq(t.picks, [(1UL, true)])
  }
}

///|
test "combo Return follows the active key and a click follows the displayed row before the next frame" {
  for click in [false, true] {
    let f = layered_fx()
    let t = make_combo(f)
    t.open()
    f.step_key(@engine.vk_down)
    t.check_active(1, 0, "Apple")
    assert_eq(f.ax_by_key(combo_slot(2)).label, "Apricot")
    let old = t.source.peek()
    t.source.set([old[2], old[0], old[1]])
    if click {
      f.click_key(combo_slot(2))
    } else {
      f.press(@engine.vk_return) |> ignore
    }
    f.frame()
    assert_eq(t.picks, [(if click { 3UL } else { 2UL }, true)])
    assert_false(t.model.peek().open)
  }
}

///|
test "combo caps mounted rows and keeps the active row on screen above or below its trigger" {
  let options = Array::makei(100, i => {
    @widgets.SelectOption::new(i.to_uint64() + 1UL, "Fruit \{i}")
  })
  let cases : Array[(Float, Bool)] = [
    (640.0, false),
    (240.0, false),
    (240.0, true),
  ]
  for (height, above) in cases {
    let f = layered_fx(h=height)
    if above {
      f.ui.spacer(f.scope, f.root) |> ignore
    }
    let t = make_combo(f, options~, rows=8, height~)
    t.open()
    let panel = part_key_of(50UL, 0x434D425F50414E4CUL)
    let rect = f.key_rect(panel)
    let trigger = f.key_rect(50UL)
    if above {
      assert_true(rect.y + rect.h <= trigger.y)
    } else {
      assert_true(rect.y >= trigger.y + trigger.h)
    }
    let rows = t.labels().length()
    if height == 240.0 {
      assert_true(rows > 0 && rows < 8)
    } else {
      assert_eq(rows, 8)
    }
    for step in 0..<=(rows + 1) {
      if step == 1 {
        f.step_key(@engine.vk_page_down)
      } else if step > 1 {
        f.step_key(@engine.vk_down)
      }
      let m = t.model.peek()
      let expected = if step == 0 { 0 } else { rows + step - 1 }
      assert_eq(m.active, expected)
      assert_eq(t.labels().length(), rows)
      assert_false(
        f.scene().is_valid(f.scene().find_unique_by_key(combo_slot(rows))),
      )
      let key = combo_slot(m.active - m.top)
      let active = f.ax_by_key(key)
      assert_eq(active.label, options[expected].label)
      assert_true(has(active.flags, ax_active))
      let row = f.key_rect(key)
      assert_true(row.h > 0.0 && row.y >= 0.0 && row.y + row.h <= height)
    }
    t.type_text("99")
    assert_eq(t.labels(), ["Fruit 99"])
    assert_eq(f.key_rect(panel), rect)
  }
}

///|
test "combo AX Expand and Collapse are idempotent and expose the list owner, search and option states" {
  let f = layered_fx()
  let t = make_combo(f)
  let trigger = f.ax_by_key(50UL)
  assert_eq(trigger.role, 18U)
  assert_eq(trigger.label, "Fruit")
  assert_eq(trigger.value, "Lime")
  assert_false(has(trigger.flags, ax_expanded))
  for repeat in [false, true] {
    assert_true(f.driver.push_ax_action_packed(4, trigger.packed))
    f.frame()
    assert_true(t.model.peek().open)
    assert_true(has(f.ax_by_key(50UL).flags, ax_expanded))
    if !repeat {
      f.step_key(@engine.vk_down)
    }
    let records = f.ax()
    let lists = records.filter(r => r.role == 19U)
    assert_eq(lists.length(), 1)
    assert_eq(records[lists[0].row_index].packed, trigger.packed)
    let field = f.ax_by_key(combo_field)
    assert_eq(field.role, 3U)
    assert_eq(field.label, "Search")
    assert_true(has(field.flags, ax_settable))
    assert_eq(t.labels(flags=ax_active), ["Apple"])
    assert_eq(t.labels(flags=ax_selected), ["Lime"])
  }
  for _ in 0..<2 {
    assert_true(f.driver.push_ax_action_packed(5, trigger.packed))
    f.frame()
    assert_false(t.model.peek().open)
    assert_false(has(f.ax_by_key(50UL).flags, ax_expanded))
    assert_false(f.ax().any(n => n.role == 19U))
  }
  assert_eq(t.picks, [])
}

///|
test "combo closes on disable, stays closed on re-enable and requires a layered root" {
  for layered in [true, false] {
    let f = if layered { layered_fx() } else { fx() }
    let t = make_combo(f)
    if layered {
      t.open()
      t.enabled.set(false)
      f.frame()
    }
    assert_false(t.model.peek().open)
    assert_false(has(f.ax_by_key(50UL).flags, ax_enabled))
    f.click_key(50UL)
    f.frame()
    assert_false(t.model.peek().open)
    if layered {
      t.enabled.set(true)
      f.frame()
      assert_true(has(f.ax_by_key(50UL).flags, ax_enabled))
      assert_false(t.model.peek().open)
    }
    assert_false(f.ax().any(n => n.role == 19U))
    assert_eq(t.picks, [])
  }
}

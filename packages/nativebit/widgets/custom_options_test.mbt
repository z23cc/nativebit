///|
test "custom picker rows retain state, page by fitted height and hit the displayed record" {
  for h in [28.0F, 52.0F] {
    for kind in 0..<3 {
      let f = layered_fx(h=336)
      let model = f.scope.signal(@widgets.SelectModel::closed())
      let choices = Array::makei(20, i => {
        @widgets.SelectOption::new(
          i.to_uint64(),
          "Person \{i}",
          disabled=i == 2,
        )
      })
      let value = f.scope.signal(0UL)
      let many = f.scope.signal([0UL])
      let made = Ref(0)
      let tags = []
      let states = Map([])
      let parts = @widgets.SelectParts::new(
        row_height=h,
        group=k => "Team \{k}",
        header=(s, p, name) => {
          f.ui.text(s, p, name, size=12, color=c => c.accent) |> ignore
        },
        row=(s, p, k, active, selected) => {
          made.val += 1
          states[k] = (active, selected)
          f.ui.text(s, p, () => "Drawing \{k}", size=12, color=c => {
            if active() {
              c.accent
            } else {
              c.text_primary
            }
          })
          |> ignore
        },
        tag=(_, _, k) => tags.push(k),
      )
      let trigger = match kind {
        0 =>
          f.ui.select(
            f.scope,
            f.root,
            50UL,
            "People",
            choices,
            () => value.get(),
            k => value.set(k),
            model,
            parts~,
            visible_rows=3,
          )
        1 =>
          f.ui.combo_box(
            f.scope,
            f.root,
            50UL,
            "People",
            () => choices,
            () => value.get(),
            k => value.set(k),
            model,
            parts~,
          )
        _ =>
          f.ui.multi_select(
            f.scope,
            f.root,
            50UL,
            "People",
            () => choices,
            () => many.get(),
            ks => many.set(ks),
            model,
            parts~,
          )
      }
      f.driver.frame(
        @engine.DeterministicMetricsShaper::new(),
        viewport_w=480,
        viewport_h=336,
      )
      |> ignore
      f.click(trigger)
      f.frame()
      if kind == 2 {
        assert_eq(tags, [0UL])
      }
      let count = f.palette_rows().length()
      assert_true(count >= 2 && count < 8)
      if kind != 0 {
        assert_eq(
          f.key_rect(part_key_of(50UL, 0x434D425F4C495354UL)).h,
          (h + 22) * Float::from_double(count.to_double()),
        )
      }
      assert_eq(made.val, count)
      assert_eq(f.palette_rows()[0], "Team 0 · Person 0")
      let first = states[0UL]
      assert_true((first.0)() && (first.1)())
      f.step_key(@engine.vk_down)
      assert_false((first.0)())
      assert_true((first.1)())
      assert_eq(made.val, count)
      f.step_key(@engine.vk_down)
      assert_eq(model.peek().active, 3)
      f.step_key(@engine.vk_up)
      f.step_key(@engine.vk_up)
      f.step_key(@engine.vk_down)
      f.step_key(@engine.vk_page_down)
      let m = model.peek()
      assert_eq(m.active, count.max(3))
      let k = m.active.to_uint64()
      let key = if kind == 0 {
        part_key_of(50UL, k + 0x4F5054UL)
      } else {
        combo_slot(m.active - m.top)
      }
      let r = f.key_rect(key)
      assert_eq(r.h, h)
      assert_true(r.y >= 0 && r.y + r.h <= 336)
      assert_true((states[k].0)())
      f.step_key(@engine.vk_page_up)
      assert_eq(model.peek().top, 0)
      if kind != 0 {
        f.driver.push_key(@signal.KeyInput::text("Person 15")) |> ignore
        f.frame()
        assert_eq(f.palette_rows(), ["Team 15 · Person 15"])
        f.click_key(combo_slot(0))
      } else {
        f.click_key(part_key_of(50UL, 1UL + 0x4F5054UL))
      }
      f.frame()
      if kind == 2 {
        assert_true(tags.contains(15UL))
        f.step_key(@engine.vk_escape)
        assert_eq(f.ax_by_key(multi_remove(15UL)).label, "Remove Person 15")
        f.click_key(multi_remove(15UL))
        f.frame()
        assert_eq(many.peek(), [0UL])
        f.driver.focus_id(trigger.id()) |> ignore
        f.step_key(@engine.vk_backspace)
        assert_true(many.peek().is_empty())
      } else {
        assert_eq(value.peek(), if kind == 0 { 1UL } else { 15UL })
      }
    }
  }
}

///|
test "custom command drawings follow checks, search and the fitted page" {
  for h in [28.0F, 52.0F] {
    let f = layered_fx(h=360)
    let items = Array::makei(20, i => {
      @widgets.CommandItem::new(i.reinterpret_as_uint(), "Command \{i}")
    })
    let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
    let ran = []
    let made = Ref(0)
    let checked = f.scope.signal(true)
    let states = Map([])
    f.ui.command_palette(
      f.scope,
      50UL,
      model,
      () => items,
      k => ran.push(k),
      options=@widgets.CommandOptions::new(
        row_height=h,
        details=k => {
          @widgets.CommandDetails::new(
            group="Group \{k}",
            checked=Radio(checked.get()),
          )
        },
        header=(s, p, name) => {
          f.ui.text(s, p, name, size=12, color=c => c.accent) |> ignore
        },
        row=(_, _, k, a, b) => {
          made.val += 1
          states[k] = (a, b)
        },
      ),
    )
    |> ignore
    f.driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480,
      viewport_h=360,
    )
    |> ignore
    model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
    f.frame()
    let count = f.palette_rows().length()
    assert_true(count >= 2 && count < 8)
    let first = states[0U]
    assert_true((first.0)() && (first.1)())
    checked.set(false)
    f.step_key(@engine.vk_down)
    assert_false((first.0)() || (first.1)())
    assert_eq(made.val, count)
    f.step_key(@engine.vk_page_down)
    let m = model.peek()
    assert_eq(m.active, count + 1)
    let key = part_key_of(
      50UL,
      0x50414C5F524F5700UL + (m.active - m.top).to_uint64(),
    )
    let r = f.key_rect(key)
    assert_eq(r.h, h)
    assert_true(r.y >= 0 && r.y + r.h <= 360)
    f.step_key(@engine.vk_page_up)
    assert_eq(model.peek().active, 1)
    f.driver.push_key(@signal.KeyInput::text("Command 15")) |> ignore
    f.frame()
    assert_eq(f.palette_rows(), ["Group 15 · Command 15, unchecked"])
    f.click_key(part_key_of(50UL, 0x50414C5F524F5700UL))
    f.frame()
    assert_eq(ran, [15U])
  }
}

///|
fn multi_options() -> Array[@widgets.SelectOption] {
  [
    @widgets.SelectOption::new(1UL, "Lime"),
    @widgets.SelectOption::new(2UL, "Apple"),
    @widgets.SelectOption::new(3UL, "Apricot"),
    @widgets.SelectOption::new(4UL, "Grape", disabled=true),
  ]
}

///|
priv struct MultiFixture {
  f : Fx
  selected : @signal.Signal[Array[UInt64]]
  model : @signal.Signal[@widgets.SelectModel]
}

///|
fn multi_fixture(
  keys : Array[UInt64],
  enabled~ : Bool = true,
  options~ : Array[@widgets.SelectOption] = multi_options(),
) -> MultiFixture raise {
  let f = layered_fx()
  let selected = f.scope.signal(keys)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  f.ui.multi_select(
    f.scope,
    f.root,
    50UL,
    "Fruit",
    () => options,
    () => selected.get(),
    ks => selected.set(ks),
    model,
    max_tags=2,
    enabled=() => enabled,
  )
  |> ignore
  f.frame()
  { f, selected, model, }
}

///|
fn MultiFixture::search_ap(self : MultiFixture) -> Unit raise {
  let f = self.f
  f.click_key(50UL)
  f.frame()
  assert_true(self.model.get().open && f.on(combo_field))
  f.driver.push_key(@signal.KeyInput::text("ap")) |> ignore
  f.frame()
}

///|
test "multi select toggles matches in pick order without losing the popup or query" {
  let t = multi_fixture([99UL])
  let f = t.f
  t.search_ap()
  f.step_key(@engine.vk_return)
  assert_eq(t.selected.get(), [99UL, 2UL])
  for expected in [[99UL, 2UL, 3UL], [99UL, 2UL]] {
    f.click_key(combo_slot(1))
    f.frame()
    assert_eq(t.selected.get(), expected)
    assert_true(t.model.get().open && f.on(combo_field))
    assert_eq(f.ax_by_key(combo_field).value, "ap")
  }
  f.step_key(@engine.vk_escape)
  assert_false(t.model.get().open)
  assert_true(f.on(50UL))
  let rec = f.ax_by_key(50UL)
  assert_eq(rec.role, 18U)
  assert_eq(rec.label, "Fruit")
  assert_eq(rec.value, "Apple")
}

///|
test "multi select adds enabled query matches and Clear keeps locked choices" {
  let t = multi_fixture([1UL, 3UL])
  let f = t.f
  t.search_ap()
  f.click_key(part_key_of(50UL, 0x4D53414CUL))
  f.frame()
  assert_eq(t.selected.get(), [1UL, 3UL, 2UL])
  assert_eq(f.ax_by_key(combo_field).value, "ap")
  t.selected.set([1UL, 4UL, 2UL])
  f.frame()
  f.click_key(part_key_of(50UL, 0x4D53434CUL))
  f.frame()
  assert_eq(t.selected.get(), [4UL])
  assert_true(t.model.get().open)
}

///|
test "multi select without a choice opens at the first option, whatever the keys" {
  let options = multi_options()
  options.push(@widgets.SelectOption::new(0UL, "Zero"))
  for case in ([([], 0), ([0UL], 4)] : Array[(Array[UInt64], Int32)]) {
    let t = multi_fixture(case.0, options~)
    t.f.click_key(50UL)
    t.f.frame()
    assert_eq(t.model.get().active, case.1)
  }
}

///|
fn multi_remove(k : UInt64) -> UInt64 {
  part_key_of(tag_key(50UL, k), 0x58425554UL)
}

///|
fn tag_key(owner : UInt64, k : UInt64) -> UInt64 {
  part_key_of(part_key_of(owner, 0x54414700UL), k)
}

///|
test "multi select shows overflow, removes a tag without opening and honors trigger shortcuts" {
  let t = multi_fixture([4UL, 2UL, 1UL, 3UL])
  let f = t.f
  assert_eq(f.ax_by_key(50UL).value, "Grape, Apple, Lime, Apricot")
  assert_true(input_scene_text(f.scene(), f.scene().root_id()).contains("+2"))
  assert_false(f.scene().find_unique_by_key(multi_remove(4UL)).is_present())
  f.click_key(multi_remove(2UL))
  f.frame()
  assert_eq(t.selected.get(), [4UL, 1UL, 3UL])
  assert_false(t.model.get().open)
  f.driver.focus_id(f.scene().find_unique_by_key(50UL)) |> ignore
  f.step_key(@engine.vk_backspace)
  assert_eq(t.selected.get(), [4UL, 1UL])
  let mods = f.driver.primary_mod()
  f.driver.push_key(@signal.KeyInput::chord(mods, 'a')) |> ignore
  f.frame()
  assert_eq(t.selected.get(), [4UL, 1UL, 2UL, 3UL])
  f.press(@engine.vk_backspace, mods~) |> ignore
  f.frame()
  assert_eq(t.selected.get(), [4UL])
  assert_false(t.model.get().open)
}

///|
test "disabled multi select cannot open or drop tags" {
  let t = multi_fixture([1UL], enabled=false)
  let f = t.f
  assert_false(has(f.ax_by_key(50UL).flags, ax_enabled))
  f.click_key(multi_remove(1UL))
  f.click_key(50UL)
  f.step_key(@engine.vk_backspace)
  assert_false(t.model.get().open)
  assert_eq(t.selected.get(), [1UL])
}

///|
test "standalone tag exposes its label and remove button and accepts Delete" {
  let f = fx()
  let removed = Ref(0)
  let tag = f.ui.tag(f.scope, f.root, 80UL, () => "Urgent", on_remove=() => {
    removed.val += 1
  })
  f.frame()
  assert_eq(f.ax_of(tag).label, "Urgent")
  let close = part_key_of(80UL, 0x58425554UL)
  assert_eq(f.ax_by_key(close).label, "Remove Urgent")
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(tag))
  f.step_key(@engine.vk_forward_delete)
  assert_eq(removed.val, 1)
  f.click_key(close)
  assert_eq(removed.val, 2)
}

///|
test "tag group occupies one Tab stop and deletion prefers the following then preceding tag" {
  let f = fx()
  let tags = f.scope.signal([
    @widgets.Choice::new(1UL, "A"),
    @widgets.Choice::new(2UL, "B", disabled=true),
    @widgets.Choice::new(3UL, "C"),
    @widgets.Choice::new(4UL, "D"),
  ])
  let removed = []
  f.ui.tag_group(f.scope, f.root, 80UL, "Tags", () => tags.get(), k => {
    removed.push(k)
    tags.set(tags.get().filter(t => t.key != k))
  })
  |> ignore
  f.ui.button(f.scope, f.root, 81UL, () => "Next", () => ()) |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(tag_key(80UL, 1UL)))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(81UL))
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  f.step_key(@engine.vk_right)
  assert_true(f.on(tag_key(80UL, 2UL)))
  f.step_key(@engine.vk_backspace)
  assert_true(removed.is_empty())
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_backspace)
  assert_true(f.on(tag_key(80UL, 4UL)))
  f.step_key(@engine.vk_forward_delete)
  assert_true(f.on(tag_key(80UL, 2UL)))
  assert_eq(removed, [3UL, 4UL])
  f.step_key(@engine.vk_left)
  assert_true(f.on(tag_key(80UL, 1UL)))
}

///|
fn mount_input_set(f : Fx, base : UInt64) -> Unit {
  let s = f.scope
  let p = f.root
  f.ui.calendar(s, p, base, "Date", () => Some(cal_day(1)), _ => ()) |> ignore
  f.ui.range_calendar(
    s,
    p,
    base + 1UL,
    "Stay",
    () => None,
    _ => (),
    min=cal_day(1),
  )
  |> ignore
  f.ui.range_slider(s, p, base + 2UL, "Price", () => (0.2, 0.8), _ => ())
  |> ignore
  f.ui.number_input(s, p, base + 3UL, "Count", () => 3.0, _ => ()) |> ignore
  f.ui.otp_input(s, p, base + 4UL, "Code", () => "123", _ => (), groups=[3, 3])
  |> ignore
  f.ui.time_field(
    s,
    p,
    base + 5UL,
    "Time",
    () => clock_time(12, 0),
    _ => (),
    seconds=true,
    hour12=true,
  )
  |> ignore
  f.ui.shortcut_input(
    s,
    p,
    base + 6UL,
    "Open",
    () => @engine.chord_key(0U, @engine.vk_f1),
    _ => (),
  )
  |> ignore
  f.ui.multi_select(
    s,
    p,
    base + 7UL,
    "Fruit",
    multi_options,
    () => [1UL],
    _ => (),
    s.signal(@widgets.SelectModel::closed()),
  )
  |> ignore
  f.ui.tag(s, p, base + 8UL, () => "A", on_remove=() => ()) |> ignore
  f.ui.tag_group(
    s,
    p,
    base + 9UL,
    "Group",
    () => [@widgets.Choice::new(1UL, "A")],
    _ => (),
  )
  |> ignore
}

///|
test "the keyboard reaches and shows every tag of a row that does not fit" {
  let f = fx(w=200.0)
  let tags = f.scope.signal(
    Array::makei(15, i => {
      @widgets.Choice::new((i + 1).to_uint64(), "Label \{i + 1}")
    }),
  )
  let row = f.ui.tag_group(f.scope, f.root, 80UL, "Tags", () => tags.get(), k => {
    tags.update(all => all.filter(t => t.key != k))
  })
  f.frame()
  let shows = (k : UInt64) => {
    let id = f.scene().find_unique_by_key(tag_key(80UL, k))
    let box = f.scene().abs_rect(row.id()).unwrap()
    let tag = f.scene().abs_rect(id).unwrap()
    tag.x >= box.x && tag.x + tag.w <= box.x + box.w
  }
  f.step_key(@engine.vk_tab)
  for k in 2UL..<16UL {
    // No frame between press and check: a held key may come faster than frames do.
    f.press(@engine.vk_right) |> ignore
    assert_true(f.on(tag_key(80UL, k)), msg="tag \{k}")
    assert_true(shows(k), msg="tag \{k} is clipped")
  }
  f.frame()
  f.step_key(@engine.vk_right)
  assert_true(f.on(tag_key(80UL, 1UL)) && shows(1UL))
  for k in 2UL..<16UL {
    f.step_key(@engine.vk_forward_delete)
    assert_true(f.on(tag_key(80UL, k)), msg="after deleting \{k - 1UL}")
    assert_true(shows(k))
  }
  assert_eq(tags.get().length(), 1)
}

///|
test "a held arrow keeps stepping, and a held Return does not" {
  let f = fx()
  let count = f.scope.signal(0.0)
  let time = f.scope.signal(clock_time(9, 0))
  let range = f.scope.signal((0.0, 10.0))
  let chord = f.scope.signal(0U)
  let field = f.ui.number_input(
    f.scope,
    f.root,
    50UL,
    "Count",
    () => count.get(),
    v => count.set(v),
  )
  f.ui.time_field(f.scope, f.root, 30UL, "Alarm", () => time.get(), v => {
    time.set(v)
  })
  |> ignore
  f.ui.range_slider(
    f.scope,
    f.root,
    20UL,
    "Price",
    () => range.get(),
    v => range.set(v),
    max=10.0,
    step=1.0,
  )
  |> ignore
  let recorder = f.ui.shortcut_input(
    f.scope,
    f.root,
    40UL,
    "Open",
    () => chord.get(),
    v => chord.set(v),
  )
  f.frame()
  let hold = (vk : UInt32) => {
    let key = @signal.KeyInput::key(vk)
    f.driver.push_key(key) |> ignore
    for _ in 0..<3 {
      f.driver.push_key({ ..key, repeat: true, }) |> ignore
    }
  }
  f.driver.focus_id(field.id()) |> ignore
  hold(@engine.vk_up)
  assert_eq(count.get(), 4.0)
  f.driver.focus_id(f.scene().find_unique_by_key(time_segment(0UL))) |> ignore
  hold(@engine.vk_down)
  assert_eq(time.get().hour, 5)
  f.driver.focus_id(f.scene().find_unique_by_key(range_low)) |> ignore
  hold(@engine.vk_right)
  assert_eq(range.get(), (4.0, 10.0))
  // The Return that starts recording is still down and must not be recorded.
  f.driver.focus_id(recorder.id()) |> ignore
  hold(@engine.vk_return)
  assert_eq(chord.get(), 0U)
}

///|
test "two copies of each input mount together with unique keys for their parts" {
  let f = layered_fx(h=3200.0)
  mount_input_set(f, 100UL)
  mount_input_set(f, 200UL)
  f.frame()
  f.frame()
  assert_eq(f.scene().duplicate_key_count(), 0)
  for i in 0..<10 {
    for base in [100UL, 200UL] {
      assert_true(
        f.scene().find_unique_by_key(base + i.to_uint64()).is_present(),
      )
    }
  }
}

///|
test "controls with keys next to each other do not share the keys of their parts" {
  let kinds : Array[(Fx, UInt64) -> Unit] = [
    (f, key) => {
      f.ui.otp_input(f.scope, f.root, key, "Code", () => "12", _ => (), groups=[
        3, 3,
      ])
      |> ignore
    },
    (f, key) => {
      f.ui.time_field(
        f.scope,
        f.root,
        key,
        "Time",
        () => clock_time(9, 0),
        _ => (),
        seconds=true,
        hour12=true,
      )
      |> ignore
    },
    (f, key) => {
      f.ui.calendar(
        f.scope,
        f.root,
        key,
        "Date",
        () => @widgets.CalendarDate::new(2026, 12, 9),
        _ => (),
      )
      |> ignore
    },
    // The keys of the tags are those of the groups.
    (f, key) => {
      let tags = Array::makei(4, i => {
        @widgets.Choice::new(100UL + i.to_uint64(), "Tag")
      })
      f.ui.tag_group(f.scope, f.root, key, "Tags", () => tags, _ => ())
      |> ignore
    },
    (f, key) => {
      f.ui.multi_select(
        f.scope,
        f.root,
        key,
        "Fruit",
        multi_options,
        () => [1UL, 2UL, 3UL],
        _ => (),
        f.scope.signal(@widgets.SelectModel::closed()),
      )
      |> ignore
    },
  ]
  for i, mount in kinds {
    let f = layered_fx(h=3200.0)
    for key in 100UL..<104UL {
      mount(f, key)
    }
    f.frame()
    f.frame()
    assert_eq(f.scene().duplicate_key_count(), 0, msg="kind \{i}")
  }
}

///|
test "idle inputs request neither a frame nor a wakeup" {
  let f = layered_fx(h=1600.0)
  mount_input_set(f, 100UL)
  for now in [100UL, 120UL, 140UL, 5000UL] {
    f.driver.set_frame_time(now)
    f.frame()
  }
  assert_false(f.driver.needs_frame())
  assert_eq(f.driver.work_wait_ms(5000UL, -1), -1)
}

///|
test "multi select keeps missing keys out of AX and overflow and never removes them" {
  let f = layered_fx()
  let options = f.scope.signal([@widgets.SelectOption::new(1UL, "Lime")])
  let selected : @signal.Signal[Array[UInt64]] = f.scope.signal([1UL, 99UL])
  let changes = []
  let model = f.scope.signal(@widgets.SelectModel::closed())
  f.ui.multi_select(
    f.scope,
    f.root,
    50UL,
    "Fruit",
    () => options.get(),
    () => selected.get(),
    keys => {
      changes.push(keys)
      selected.set(keys)
    },
    model,
    max_tags=1,
  )
  |> ignore
  f.frame()
  assert_eq(f.ax_by_key(50UL).value, "Lime")
  assert_false(input_scene_text(f.scene(), f.scene().root_id()).contains("+1"))
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_backspace)
  assert_eq(selected.get(), [99UL])
  assert_eq(f.ax_by_key(50UL).value, "")
  f.step_key(@engine.vk_backspace)
  assert_eq(changes, [[99UL]])
  selected.set([1UL, 99UL])
  f.frame()
  f.step_key(@engine.vk_return)
  f.click_key(part_key_of(50UL, 0x4D53434CUL))
  f.frame()
  assert_eq(changes, [[99UL], [99UL]])
  f.step_key(@engine.vk_escape)
  options.set(multi_options())
  selected.set([1UL, 2UL, 4UL])
  f.frame()
  assert_eq(f.ax_by_key(50UL).value, "Lime, Apple, Grape")
  options.set([@widgets.SelectOption::new(1UL, "Lime")])
  f.frame()
  assert_eq(f.ax_by_key(50UL).value, "Lime")
  assert_false(input_scene_text(f.scene(), f.scene().root_id()).contains("+2"))
  f.press(@engine.vk_backspace, mods=f.driver.primary_mod()) |> ignore
  f.frame()
  assert_eq(selected.get(), [2UL, 4UL])
}

///|
test "wrapped chip count respects lines, room and hostile sizes" {
  assert_eq(@widgets.wrapped_chip_count([], 100.0, 4.0, 2, 40.0), 0)
  assert_eq(
    @widgets.wrapped_chip_count([50.0, 50.0, 50.0], 0.0, 4.0, 1, 40.0),
    3,
  )
  assert_eq(
    @widgets.wrapped_chip_count([50.0, 50.0, 50.0], 110.0, 4.0, 0, 40.0),
    3,
  )
  assert_eq(
    @widgets.wrapped_chip_count([50.0, 50.0, 50.0], 110.0, 4.0, 1, 40.0),
    1,
  )
  assert_eq(
    @widgets.wrapped_chip_count([50.0, 50.0, 50.0], 110.0, 4.0, 2, 40.0),
    3,
  )
  assert_eq(@widgets.wrapped_chip_count([200.0, 10.0], 100.0, 4.0, 1, 40.0), 1)
  assert_eq(
    @widgets.wrapped_chip_count([-1.0e30, 10.0], 100.0, 4.0, 1, 40.0),
    2,
  )
}

///|
test "tag group wraps onto a second line and the field grows" {
  let f = fx(w=200.0)
  let tags = f.scope.signal(
    Array::makei(6, i => {
      @widgets.Choice::new((i + 1).to_uint64(), "Label \{i + 1}")
    }),
  )
  let row = f.ui.tag_group(f.scope, f.root, 80UL, "Tags", () => tags.get(), _ => {
    ()
  })
  f.frame()
  f.frame()
  let box = f.scene().abs_rect(row.id()).unwrap()
  assert_true(box.h > 40.0, msg="wrapped height \{box.h}")
  let last = f
    .scene()
    .abs_rect(f.scene().find_unique_by_key(tag_key(80UL, 6UL)))
    .unwrap()
  assert_true(last.y > box.y + 20.0, msg="last tag on second line")
  assert_true(last.x >= box.x && last.x + last.w <= box.x + box.w + 1.0)
}

///|
test "tag group folds chips past max lines into a count" {
  let f = fx(w=200.0)
  let tags = f.scope.signal(
    Array::makei(15, i => {
      @widgets.Choice::new((i + 1).to_uint64(), "Label \{i + 1}")
    }),
  )
  f.ui.tag_group(
    f.scope,
    f.root,
    80UL,
    "Tags",
    () => tags.get(),
    _ => (),
    max_lines=1,
  )
  |> ignore
  f.frame()
  f.frame()
  f.frame()
  let text = input_scene_text(f.scene(), f.scene().root_id())
  assert_true(text.iter().any(s => s.has_prefix("+")), msg="overflow badge")
  // Chips past the first line are not Tab stops.
  f.step_key(@engine.vk_tab)
  assert_true(f.on(tag_key(80UL, 1UL)))
}

///|
test "multi select wraps chips and grows while the popup stays anchored" {
  let f = layered_fx()
  let selected = f.scope.signal([1UL, 2UL, 3UL])
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = f.ui.multi_select(
    f.scope,
    f.root,
    50UL,
    "Fruit",
    () => multi_options(),
    () => selected.get(),
    ks => selected.set(ks),
    model,
    max_tags=3,
    width=140.0,
  )
  f.frame()
  f.frame()
  let box = f.scene().abs_rect(trigger.id()).unwrap()
  assert_true(box.h > 40.0, msg="grown trigger \{box.h}")
  f.click_key(50UL)
  f.frame()
  assert_true(model.get().open)
}

///|
test "backspace on the last visible chip focuses the visible one before it" {
  let f = fx(w=170.0)
  let tags = f.scope.signal(
    Array::makei(15, i => @widgets.Choice::new((i + 1).to_uint64(), "T\{i + 1}")),
  )
  f.ui.tag_group(
    f.scope,
    f.root,
    80UL,
    "Tags",
    () => tags.get(),
    k => tags.update(all => all.filter(t => t.key != k)),
    max_lines=1,
  )
  |> ignore
  f.frame()
  f.frame()
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(tag_key(80UL, 1UL)))
  f.step_key(@engine.vk_right)
  assert_true(f.on(tag_key(80UL, 2UL)))
  f.step_key(@engine.vk_backspace)
  assert_true(f.on(tag_key(80UL, 1UL)))
  assert_eq(tags.get().length(), 14)
}

///|
test "wrapped multi select keeps inner space around its chips" {
  let f = layered_fx()
  let selected = f.scope.signal([1UL, 2UL, 3UL])
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = f.ui.multi_select(
    f.scope,
    f.root,
    50UL,
    "Fruit",
    () => multi_options(),
    () => selected.get(),
    ks => selected.set(ks),
    model,
    max_tags=3,
    width=140.0,
  )
  f.frame()
  f.frame()
  let box = f.scene().abs_rect(trigger.id()).unwrap()
  // The tag chip of the first option sits inside the field, not on its border.
  let first = f
    .scene()
    .find_unique_by_key(
      @widgets.part_key(@widgets.part_key(50UL, 0x54414700UL), 1UL),
    )
  assert_true(first.is_present())
  let r = f.scene().abs_rect(first).unwrap()
  assert_true(
    r.y > box.y + 2.0 && r.y + r.h < box.y + box.h - 2.0,
    msg="chip inset",
  )
}

///|
test "Backspace edits the search query before removing a selected option" {
  let t = multi_fixture([1UL, 2UL])
  let f = t.f
  t.search_ap()
  let event = {
    ..@signal.KeyInput::selector(@engine.sel_delete_backward),
    key_code: @engine.vk_backspace,
  }
  for query in ["a", ""] {
    assert_eq(f.driver.push_key(event), L1)
    f.frame()
    assert_eq(f.ax_by_key(combo_field).value, query)
    assert_eq(t.selected.get(), [1UL, 2UL])
  }
  assert_eq(f.driver.push_key(event), L3)
  f.frame()
  assert_eq(t.selected.get(), [1UL])
  assert_true(t.model.get().open && f.on(combo_field))
}

///|
test "arrows of the empty search field walk the tags and take the marked one out" {
  for rtl in [false, true] {
    let t = multi_fixture([1UL, 2UL])
    let f = t.f
    let (back, on) = if rtl {
      f.driver.bind_direction(f.scope, () => Rtl)
      (@engine.vk_right, @engine.vk_left)
    } else {
      (@engine.vk_left, @engine.vk_right)
    }
    f.click_key(50UL)
    f.frame()
    let name = () => f.ax_by_key(combo_field).label
    let search = name()
    let first = "Remove Lime"
    let last = "Remove Apple"
    f.step_key(back)
    assert_eq(name(), last)
    f.step_key(back)
    f.step_key(back)
    assert_eq(name(), first)
    f.step_key(@engine.vk_end)
    assert_eq(name(), last)
    f.step_key(on)
    assert_eq(name(), search)
    // Typing and moving over the options leave the tags.
    f.step_key(back)
    f.driver.push_key(@signal.KeyInput::text("a")) |> ignore
    f.frame()
    assert_eq(name(), search)
    f.driver.push_key({
      ..@signal.KeyInput::selector(@engine.sel_delete_backward),
      key_code: @engine.vk_backspace,
    })
    |> ignore
    f.frame()
    f.step_key(back)
    assert_eq(name(), last)
    f.step_key(@engine.vk_down)
    assert_eq(name(), search)
    // The marked tag goes, not the last one, and its neighbour is marked.
    f.step_key(back)
    f.step_key(@engine.vk_home)
    f.step_key(@engine.vk_backspace)
    assert_eq(t.selected.get(), [2UL])
    assert_eq(name(), last)
    f.step_key(@engine.vk_forward_delete)
    assert_eq(t.selected.get(), [])
    assert_eq(name(), search)
    assert_true(t.model.get().open && f.on(combo_field))
  }
}

///|
test "a tag that cannot go stays marked, and its neighbours still go" {
  let options = multi_options()
  options[1] = { ..options[1], disabled: true, }
  let t = multi_fixture([1UL, 2UL], options~)
  let f = t.f
  f.click_key(50UL)
  f.frame()
  f.step_key(@engine.vk_left)
  assert_eq(f.ax_by_key(combo_field).label, "Apple")
  f.step_key(@engine.vk_backspace)
  assert_eq(t.selected.get(), [1UL, 2UL])
  f.step_key(@engine.vk_left)
  f.step_key(@engine.vk_backspace)
  assert_eq(t.selected.get(), [2UL])
}

///|
test "a folded tag fits again after a shorter rename" {
  let f = fx(w=200.0)
  let tags = f.scope.signal([
    @widgets.Choice::new(1UL, "A"),
    @widgets.Choice::new(2UL, "A label far too wide to fit beside A"),
  ])
  f.ui.tag_group(
    f.scope,
    f.root,
    80UL,
    "Tags",
    () => tags.get(),
    _ => (),
    max_lines=1,
  )
  |> ignore
  let shown = () => {
    f.frame()
    f.frame()
    f.frame()
    input_scene_text(f.scene(), f.scene().root_id())
  }
  assert_true(shown().contains("+1"))
  tags.set([tags.peek()[0], @widgets.Choice::new(2UL, "B")])
  assert_true(shown().contains("B"))
}

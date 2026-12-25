///|
test "CalendarDate validates Gregorian leap centuries, month lengths and ISO year bounds" {
  for
    (year, month, day, iso) in [
      (1, 1, 1, "0001-01-01"),
      (2000, 2, 29, "2000-02-29"),
      (2024, 2, 29, "2024-02-29"),
      (9999, 12, 31, "9999-12-31"),
    ] {
    let date = @widgets.CalendarDate::new(year, month, day).unwrap()
    assert_eq(date.iso(), iso)
  }
  for
    (year, month, day) in [
      (0, 12, 31),
      (10000, 1, 1),
      (2024, 0, 1),
      (2024, 13, 1),
      (2024, 1, 0),
      (2024, 1, 32),
      (2024, 4, 31),
      (2024, 2, 30),
      (2023, 2, 29),
      (1900, 2, 29),
      (2100, 2, 29),
    ] {
    assert_true(@widgets.CalendarDate::new(year, month, day) is None)
  }
}

///|
test "date picker Escape discards navigation and reopening starts from the selected date" {
  let f = layered_fx()
  let initial = @widgets.CalendarDate::new(2023, 12, 31).unwrap()
  let date = f.scope.signal(initial)
  let picks : Array[String] = []
  let trigger = f.ui.date_picker(
    f.scope,
    f.root,
    50UL,
    "Date",
    () => date.get(),
    d => {
      picks.push(d.iso())
      date.set(d)
    },
    width=230.0,
  )
  f.frame()
  let ax = f.ax_of(trigger)
  assert_eq(ax.role, 18U)
  assert_eq(ax.label, "Date")
  assert_eq(ax.value, "2023-12-31")
  assert_false(has(ax.flags, ax_expanded))
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(trigger))
  f.step_key(@engine.vk_return)
  assert_true(has(f.ax_of(trigger).flags, ax_expanded))
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_escape)
  assert_true(date.get() == initial)
  assert_true(picks.is_empty())
  assert_false(has(f.ax_of(trigger).flags, ax_expanded))
  assert_true(f.is_focused(trigger))
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_right)
  assert_true(picks.is_empty())
  f.step_key(@engine.vk_return)
  assert_eq(picks, ["2024-01-01"])
  assert_eq(date.get().iso(), "2024-01-01")
  assert_eq(f.ax_of(trigger).value, "2024-01-01")
  assert_false(has(f.ax_of(trigger).flags, ax_expanded))
  assert_true(f.is_focused(trigger))
}

///|
test "date picker steps by day and week across February and clamps month moves" {
  let f = layered_fx()
  let date = f.scope.signal(@widgets.CalendarDate::new(2024, 1, 31).unwrap())
  let trigger = f.ui.date_picker(
    f.scope,
    f.root,
    50UL,
    "Date",
    () => date.get(),
    d => date.set(d),
    width=230.0,
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  for
    (key, expected) in [
      (@engine.vk_page_down, "2024-02-29"),
      (@engine.vk_right, "2024-03-01"),
      (@engine.vk_left, "2024-02-29"),
      (@engine.vk_down, "2024-03-07"),
      (@engine.vk_up, "2024-02-29"),
    ] {
    f.step_key(@engine.vk_return)
    f.step_key(key)
    f.step_key(@engine.vk_return)
    assert_eq(date.get().iso(), expected)
    assert_true(f.is_focused(trigger))
  }
  date.set(@widgets.CalendarDate::new(2023, 3, 31).unwrap())
  f.frame()
  assert_eq(f.ax_of(trigger).value, "2023-03-31")
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_page_up)
  f.step_key(@engine.vk_return)
  assert_eq(date.get().iso(), "2023-02-28")
}

///|
test "date picker accepts both endpoints and cannot move past either bound" {
  let f = layered_fx()
  let min = @widgets.CalendarDate::new(2024, 2, 28).unwrap()
  let max = @widgets.CalendarDate::new(2024, 3, 1).unwrap()
  let date = f.scope.signal(@widgets.CalendarDate::new(2024, 2, 29).unwrap())
  let trigger = f.ui.date_picker(
    f.scope,
    f.root,
    50UL,
    "Date",
    () => date.get(),
    d => date.set(d),
    min~,
    max~,
    width=230.0,
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_left)
  f.step_key(@engine.vk_left)
  f.step_key(@engine.vk_return)
  assert_true(date.get() == min)
  assert_true(f.is_focused(trigger))
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_return)
  assert_true(date.get() == max)
  assert_true(f.is_focused(trigger))
}

///|
test "disabled date picker ignores clicks and Tab skips the trigger" {
  let f = layered_fx()
  let date = @widgets.CalendarDate::new(2024, 6, 1).unwrap()
  let trigger = f.ui.date_picker(
    f.scope,
    f.root,
    50UL,
    "Date",
    () => date,
    _ => (),
    enabled=() => false,
    width=230.0,
  )
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  assert_false(has(f.ax_of(trigger).flags, ax_enabled))
  f.click(trigger)
  f.frame()
  assert_false(has(f.ax_of(trigger).flags, ax_expanded))
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(after))
}

///|
fn click_calendar_item(
  f : Fx,
  label : String,
  enabled~ : Bool = true,
) -> Unit raise {
  for item in f.ax() {
    if item.label == label {
      assert_eq(has(item.flags, ax_enabled), enabled)
      let r = f
        .scene()
        .abs_rect({
          idx: item.packed.to_int(),
          gen: (item.packed >> 32).to_uint(),
        })
        .unwrap()
      assert_true(r.w > 20.0 && r.h > 20.0)
      let x = r.x + r.w / 2.0
      let y = r.y + r.h / 2.0
      f.driver.push_pointer(x, y, Down)
      f.driver.push_pointer(x, y, Up)
      f.frame()
      return
    }
  }
  fail("missing calendar item " + label)
}

///|
test "date picker month buttons, disabled dates and pointer picking" {
  let f = layered_fx()
  let date = f.scope.signal(@widgets.CalendarDate::new(2024, 1, 31).unwrap())
  let trigger = f.ui.date_picker(
    f.scope,
    f.root,
    50UL,
    "Date",
    () => date.get(),
    d => date.set(d),
    max=@widgets.CalendarDate::new(2024, 2, 28).unwrap(),
  )
  f.frame()
  f.click(trigger)
  f.frame()
  click_calendar_item(f, "Next month")
  click_calendar_item(f, "2024-02-29", enabled=false)
  assert_eq(date.get().iso(), "2024-01-31")
  assert_true(has(f.ax_of(trigger).flags, ax_expanded))
  click_calendar_item(f, "2024-02-24")
  assert_eq(date.get().iso(), "2024-02-24")
  assert_true(f.is_focused(trigger))
  assert_false(f.ax().any(item => item.role == 20U))
}

///|
test "date picker keeps keyboard navigation after paging by pointer and disposes an open layer" {
  let f = layered_fx()
  let owner = f.scope.child()
  let date = f.scope.signal(@widgets.CalendarDate::new(2024, 3, 31).unwrap())
  let trigger = f.ui.date_picker(
    owner,
    f.root,
    50UL,
    "Date",
    () => date.get(),
    d => date.set(d),
  )
  f.frame()
  f.click(trigger)
  f.frame()
  click_calendar_item(f, "Previous month")
  f.step_key(@engine.vk_left)
  let active = f
    .ax()
    .filter(item => item.role == 20U && has(item.flags, ax_active))
  assert_eq(active.map(item => item.label), ["2024-02-28"])
  f.step_key(@engine.vk_space)
  assert_eq(date.get().iso(), "2024-02-28")
  f.step_key(@engine.vk_return)
  assert_true(has(f.ax_of(trigger).flags, ax_expanded))
  owner.dispose()
  f.frame()
  assert_false(f.ax().any(item => item.role == 20U || item.label == "Date"))
}

///|
test "date picker passes custom day content and AX notes to its popup calendar" {
  let f = layered_fx()
  let date = f.scope.signal(@widgets.CalendarDate::new(2024, 3, 10).unwrap())
  let day = @widgets.CalendarDay::new(
    (s, parent, d, foreground) => {
      if d.day == 12 {
        f.ui.text(s, parent, () => "•", size=10.0, color=_ => foreground())
        |> ignore
      }
    },
    height=42.0,
    label=d => if d.day == 12 { "2 events" } else { "" },
  )
  let trigger = f.ui.date_picker(
    f.scope,
    f.root,
    51UL,
    "Event date",
    () => date.get(),
    d => date.set(d),
    day~,
  )
  f.frame()
  f.click(trigger)
  f.frame()
  let twelfth = f
    .ax()
    .iter()
    .find_first(n => n.role == 20U && n.label == "2024-03-12, 2 events")
  assert_true(twelfth is Some(_))
  let item = twelfth.unwrap()
  let rect = f
    .scene()
    .abs_rect({ idx: item.packed.to_int(), gen: (item.packed >> 32).to_uint(), })
    .unwrap()
  assert_eq(rect.h, 42.0)
  click_calendar_item(f, "2024-03-12, 2 events")
  assert_eq(date.get().iso(), "2024-03-12")
}

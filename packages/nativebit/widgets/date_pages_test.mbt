///|
fn page_date(y : Int32, m : Int32, d : Int32) -> @widgets.CalendarDate {
  @widgets.CalendarDate::new(y, m, d).unwrap()
}

///|
test "month and year pages keep one focus stop and clamp leap days" {
  let f = fx()
  let start = page_date(2024, 1, 31)
  let picks = []
  let grid = f.ui.calendar(f.scope, f.root, 2UL, "When", () => Some(start), d => {
    picks.push(d.iso())
  })
  f.frame()
  click_calendar_item(f, "2024-01")
  assert_eq(f.scene().duplicate_key_count(), 0)
  assert_true(f.is_focused(grid))
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_return)
  assert_eq(picks, ["2024-02-29"])
  click_calendar_item(f, "2024-02")
  click_calendar_item(f, "2024")
  assert_eq(f.scene().duplicate_key_count(), 0)
  f.step_key(@engine.vk_page_down)
  f.step_key(@engine.vk_home)
  f.step_key(@engine.vk_end)
  f.step_key(@engine.vk_escape)
  assert_true(f.is_focused(grid))
  click_calendar_item(f, "2024-02")
  click_calendar_item(f, "2024")
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_return)
  assert_eq(picks, ["2024-02-29", "2025-02-28"])
}

///|
test "month and year bounds at both ends and no selectable dates" {
  for year in [1, 9999] {
    let f = fx()
    let day = page_date(year, 4, 15)
    let mut n = 0
    f.ui.calendar(
      f.scope,
      f.root,
      2UL,
      "Day",
      () => Some(day),
      _ => n += 1,
      min=day,
      max=page_date(year, 4, 30),
      selectable=_ => false,
      months=12,
    )
    |> ignore
    f.frame()
    click_calendar_item(f, if year == 1 { "0001-04" } else { "9999-04" })
    click_calendar_item(f, "03", enabled=false)
    click_calendar_item(f, if year == 1 { "0001" } else { "9999" })
    click_calendar_item(
      f,
      if year == 1 {
        "0002"
      } else {
        "9998"
      },
      enabled=false,
    )
    f.step_key(@engine.vk_end)
    f.step_key(@engine.vk_return)
    f.step_key(@engine.vk_return)
    assert_eq(n, 0)
    assert_eq(f.ax().filter(r => r.role == 20U).length(), 30)
  }
}

///|
test "a range crosses the year in both directions and the small popup fits one month" {
  for width in [(390 : Float), 800] {
    let f = layered_fx(w=width)
    f.driver.set_viewport(width, 640)
    let old = @widgets.DateRange::new(
      page_date(2024, 12, 31),
      page_date(2025, 1, 2),
    )
    let picks = []
    let b = f.ui.date_range_picker(
      f.scope,
      f.root,
      2UL,
      "Span",
      () => Some(old),
      r => picks.push(r),
    )
    f.frame()
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_return)
    f.frame()
    assert_eq(
      f.ax().filter(r => r.role == 20U).length(),
      if width < 400 {
        31
      } else {
        62
      },
    )
    assert_eq(f.ax_of(b).value, "2024-12-31 – 2025-01-02")
    f.step_key(@engine.vk_right)
    f.step_key(@engine.vk_return)
    f.step_key(@engine.vk_left)
    f.step_key(@engine.vk_return)
    assert_eq(picks.length(), 1)
    assert_true(
      picks[0] ==
      Some(@widgets.DateRange::new(old.start, page_date(2025, 1, 1))),
    )
    assert_true(f.is_focused(b))
    f.step_key(@engine.vk_return)
    f.step_key(@engine.vk_return)
    f.step_key(@engine.vk_escape)
    assert_true(f.is_focused(b))
    assert_eq(picks.length(), 1)
    assert_eq(f.ax_of(b).value, "2024-12-31 – 2025-01-02")
  }
}

///|
test "date clear and presets update one trigger and reject a disabled preset" {
  let f = layered_fx()
  let day = page_date(2024, 2, 29)
  let current = f.scope.signal(Some(day))
  let b = f.ui.date_picker(
    f.scope,
    f.root,
    2UL,
    "Day",
    () => current.get().unwrap(),
    d => current.set(Some(d)),
    empty=() => current.get() is None,
    on_clear=() => current.set(None),
    today=() => Some(day),
    presets=[("Leap day", day), ("No", page_date(2024, 2, 1))],
    min=day,
  )
  f.frame()
  f.click(b)
  f.frame()
  click_calendar_item(f, "No", enabled=false)
  assert_eq(f.scene().duplicate_key_count(), 0)
  click_calendar_item(f, "Clear")
  assert_true(current.get() is None)
  assert_true(f.is_focused(b))
  f.step_key(@engine.vk_return)
  click_calendar_item(f, "Leap day")
  assert_true(current.get() == Some(day))
  assert_eq(f.ax_of(b).value, "2024-02-29")
}

///|
test "wall time clamps only at endpoints, Apply commits once and Clear returns None" {
  let f = layered_fx()
  let low : @widgets.CalendarDateTime = {
    date: page_date(2024, 4, 1),
    time: @widgets.TimeOfDay::new(18, 0).unwrap(),
  }
  let high : @widgets.CalendarDateTime = {
    date: page_date(2024, 4, 3),
    time: @widgets.TimeOfDay::new(9, 0).unwrap(),
  }
  let values = []
  let b = f.ui.date_time_picker(
    f.scope,
    f.root,
    2UL,
    "Visit",
    () => Some(low),
    v => values.push(v),
    min=low,
    max=high,
  )
  f.frame()
  assert_eq(low.iso(), "2024-04-01T18:00:00")
  assert_eq(f.ax_of(b).value, "2024-04-01 18:00")
  f.click(b)
  f.frame()
  click_calendar_item(f, "2024-04-03")
  assert_eq(f.scene().duplicate_key_count(), 0)
  assert_true(values.is_empty())
  click_calendar_item(f, "Apply")
  assert_eq(values.length(), 1)
  assert_true(values[0] == Some(high))
  assert_true(f.is_focused(b))
  f.step_key(@engine.vk_return)
  click_calendar_item(f, "Clear")
  assert_true(values[1] is None)
}

///|
test "hover previews a cross-year range and a second click commits it" {
  let f = fx(w=760)
  let start = page_date(2026, 12, 31)
  let picks = []
  f.ui.range_calendar(
    f.scope,
    f.root,
    2UL,
    "Period",
    () => None,
    r => picks.push(r),
    today=() => Some(start),
    months=2,
  )
  |> ignore
  f.frame()
  click_calendar_item(f, start.iso() + ", today")
  let day = "2027-01-03"
  let target = f.ax().filter(r => r.label == day)[0]
  let rect = f
    .scene()
    .abs_rect({
      idx: target.packed.to_int(),
      gen: (target.packed >> 32).to_uint(),
    })
    .unwrap()
  f.driver.push_pointer(rect.x + 10, rect.y + 10, Move)
  f.frame()
  assert_true(
    f.ax().any(r => r.label == "2027-01-02" && has(r.flags, ax_selected)),
  )
  assert_true(picks.is_empty())
  click_calendar_item(f, day)
  assert_eq(picks.length(), 1)
  assert_eq(picks[0].end.iso(), day)
}

///|
test "inverted range disables popup even with an invalid width" {
  let f = layered_fx()
  let b = f.ui.date_range_picker(
    f.scope,
    f.root,
    2UL,
    "Span",
    () => None,
    _ => (),
    min=page_date(2025, 1, 1),
    max=page_date(2024, 1, 1),
    width=(0 : Float) / 0,
  )
  assert_false(has(f.ax_of(b).flags, ax_enabled))
  assert_true(f.scene().abs_rect(b.id()).unwrap().w.is_finite())
}

///|
test "a two-month grid has one AX sequence and keeps the cursor when the page slides" {
  let f = fx(w=700)
  let start = page_date(2024, 1, 1)
  let grid = f.ui.calendar(
    f.scope,
    f.root,
    2UL,
    "Months",
    () => Some(start),
    _ => (),
    months=2,
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  for month in [1, 2] {
    let days = f.ax().filter(r => r.role == 20U)
    assert_eq(f.scene().duplicate_key_count(), 0)
    assert_eq(days.length(), 60)
    for i, r in days {
      assert_eq((r.row_index, r.row_count), (i + 1, 60))
    }
    assert_eq(days.filter(r => has(r.flags, ax_active)).length(), 1)
    assert_eq(days[0].label, page_date(2024, month, 1).iso())
    click_calendar_item(f, "Next month")
  }
  f.press(@engine.vk_up, mods=@engine.mod_alt) |> ignore
  f.frame()
  assert_true(f.is_focused(grid))
  assert_eq(f.ax().filter(r => r.role == 20U).length(), 12)
  f.step_key(@engine.vk_escape)
  assert_true(
    f.ax().any(r => r.label == "2024-03-01" && has(r.flags, ax_active)),
  )
}

///|
test "an empty range cannot clear twice, and Alt+Up opens both popup pages" {
  let f = layered_fx()
  let mut calls = 0
  let b = f.ui.date_range_picker(f.scope, f.root, 2UL, "Range", () => None, _ => {
    calls += 1
  })
  f.frame()
  f.click(b)
  f.frame()
  click_calendar_item(f, "Clear", enabled=false)
  assert_eq(calls, 0)
  assert_true(has(f.ax_of(b).flags, ax_expanded))
  for _ in 0..<2 {
    f.press(@engine.vk_up, mods=@engine.mod_alt) |> ignore
    f.frame()
    assert_eq(f.ax().filter(r => r.role == 20U).length(), 12)
  }
}

///|
test "date-time display uses the same clock options as the segments" {
  for
    (hour, text) in [
      (0, "12:09:07 AM"),
      (12, "12:09:07 PM"),
      (18, "06:09:07 PM"),
    ] {
    let f = layered_fx()
    let value : @widgets.CalendarDateTime = {
      date: page_date(2024, 5, 1),
      time: @widgets.TimeOfDay::new(hour, 9, second=7).unwrap(),
    }
    let b = f.ui.date_time_picker(
      f.scope,
      f.root,
      2UL,
      "When",
      () => Some(value),
      _ => (),
      seconds=true,
      hour12=true,
    )
    assert_eq(f.ax_of(b).value, "2024-05-01 " + text)
  }
}

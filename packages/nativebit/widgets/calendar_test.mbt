///|
fn cal_day(day : Int32) -> @widgets.CalendarDate {
  @widgets.CalendarDate::new(2024, 1, day).unwrap()
}

///|
test "calendar arrows move a day or a week and week edges follow the first column" {
  let starts : Array[(@widgets.WeekStart, Int32)] = [
    (Monday, 8),
    (Sunday, 7),
    (Saturday, 6),
  ]
  for (week_start, first) in starts {
    let f = fx()
    let picks = []
    f.ui.calendar(
      f.scope,
      f.root,
      10UL,
      "Day",
      () => None,
      d => picks.push(d.day),
      week_start~,
      today=() => Some(cal_day(10)),
    )
    |> ignore
    f.frame()
    f.step_key(@engine.vk_tab)
    assert_true(f.on(10UL))
    assert_true(
      f.ax().any(r => r.label == "2024-01-10, today" && has(r.flags, ax_active)),
    )
    for
      key in [
        @engine.vk_right, @engine.vk_down, @engine.vk_left, @engine.vk_up, @engine.vk_home,
        @engine.vk_end,
      ] {
      f.step_key(key)
      f.step_key(@engine.vk_return)
    }
    assert_eq(picks, [11, 18, 17, 10, first, first + 6])
  }
}

///|
test "calendar paging clamps the day across months and leap years" {
  for
    (down, shift, expected) in [
      (true, false, "2024-02-29"),
      (false, false, "2023-12-31"),
      (true, true, "2025-02-28"),
      (false, true, "2023-02-28"),
    ] {
    let f = fx()
    let date = if shift {
      @widgets.CalendarDate::new(2024, 2, 29).unwrap()
    } else {
      cal_day(31)
    }
    let picks = []
    f.ui.calendar(f.scope, f.root, 10UL, "Day", () => Some(date), d => {
      picks.push(d.iso())
    })
    |> ignore
    f.frame()
    f.step_key(@engine.vk_tab)
    let key = if down { @engine.vk_page_down } else { @engine.vk_page_up }
    f.press(key, mods=if shift { @engine.mod_shift } else { 0U }) |> ignore
    f.frame()
    assert_true(picks.is_empty())
    f.step_key(@engine.vk_space)
    assert_eq(picks, [expected])
  }
}

///|
test "calendar bounds stop the cursor and a refused day cannot be picked" {
  let f = fx()
  let picks = []
  let enabled = f.scope.signal(true)
  let node = f.ui.calendar(
    f.scope,
    f.root,
    10UL,
    "Day",
    () => None,
    d => picks.push(d.day),
    min=cal_day(9),
    max=cal_day(11),
    selectable=d => d.day != 10,
    enabled=() => enabled.get(),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  for key in [@engine.vk_left, @engine.vk_right, @engine.vk_down] {
    f.step_key(key)
    f.step_key(@engine.vk_return)
  }
  assert_eq(picks, [9, 11])
  click_calendar_item(f, "2024-01-10", enabled=false)
  enabled.set(false)
  f.frame()
  assert_false(has(f.ax_of(node).flags, ax_enabled))
  f.step_key(@engine.vk_space)
  click_calendar_item(f, "2024-01-11", enabled=false)
  assert_eq(picks, [9, 11])
}

///|
test "range calendar sorts either order, drops a half range on Escape and restarts across unavailable days" {
  let f = fx()
  let picks = []
  f.ui.range_calendar(
    f.scope,
    f.root,
    10UL,
    "Stay",
    () => None,
    r => picks.push((r.start.day, r.end.day)),
    min=cal_day(1),
    selectable=d => d.day != 10,
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_eq(f.press(@engine.vk_escape), Unhandled)
  f.step_key(@engine.vk_return)
  assert_eq(f.press(@engine.vk_escape), L3)
  f.frame()
  assert_eq(f.press(@engine.vk_escape), Unhandled)
  for day in [3, 5, 7, 4, 9, 11] {
    click_calendar_item(f, cal_day(day).iso())
  }
  assert_eq(picks, [(3, 5), (4, 7)])
  click_calendar_item(f, cal_day(14).iso())
  assert_eq(picks, [(3, 5), (4, 7), (11, 14)])
}

///|
test "a mounted calendar day follows reactive availability in AX and accepts clicks only when enabled" {
  for initial in [false, true] {
    let f = fx()
    let available = f.scope.signal(initial)
    let picks = []
    f.ui.calendar(
      f.scope,
      f.root,
      10UL,
      "Date",
      () => Some(cal_day(1)),
      d => picks.push(d.day),
      selectable=d => d.day != 6 || available.get(),
    )
    |> ignore
    f.frame()
    let expected = []
    for enabled in [initial, !initial, initial] {
      available.set(enabled)
      f.frame()
      click_calendar_item(f, cal_day(6).iso(), enabled~)
      if enabled {
        expected.push(6)
      }
      assert_eq(picks, expected)
    }
  }
}

///|
test "range calendar abandons an unavailable anchor or one superseded by the caller" {
  for external in [false, true] {
    let f = fx()
    let selected : @signal.Signal[@widgets.DateRange?] = f.scope.signal(None)
    let available = f.scope.signal(true)
    let picks = []
    f.ui.range_calendar(
      f.scope,
      f.root,
      10UL,
      "Stay",
      () => selected.get(),
      r => picks.push((r.start.day, r.end.day)),
      min=cal_day(1),
      selectable=d => d.day != 6 || available.get(),
    )
    |> ignore
    f.frame()
    click_calendar_item(f, cal_day(if external { 5 } else { 6 }).iso())
    if external {
      selected.set(Some(@widgets.DateRange::new(cal_day(10), cal_day(14))))
    } else {
      available.set(false)
    }
    f.frame()
    let next = if external { 15 } else { 2 }
    click_calendar_item(f, cal_day(next).iso())
    assert_true(picks.is_empty())
    click_calendar_item(f, cal_day(next + 1).iso())
    assert_eq(picks, [(next, next + 1)])
  }
}

///|
test "calendar positions belong to the displayed month of each list box" {
  let f = fx()
  for month in [1, 2] {
    let date = @widgets.CalendarDate::new(2024, month, 1).unwrap()
    f.ui.calendar(f.scope, f.root, month.to_uint64(), "Day", () => Some(date), _ => {
      ()
    })
    |> ignore
  }
  let nodes = f.ax()
  let boxes = []
  for idx, n in nodes {
    if n.role == 19U {
      boxes.push(idx)
    }
  }
  assert_eq(boxes.length(), 2)
  for i, box in boxes {
    let days = nodes.filter(n => n.role == 20U && n.parent_idx == box)
    let count = if i == 0 { 31 } else { 29 }
    assert_eq(days.length(), count)
    for j, d in days {
      assert_eq((d.row_index, d.row_count), (j + 1, count))
    }
  }
}

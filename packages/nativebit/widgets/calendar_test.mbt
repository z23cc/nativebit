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

///|
test "calendar custom day content sets row height, draws inside cell and appends AX note" {
  let f = fx()
  let picked = f.scope.signal(cal_day(10))
  let price = f.scope.signal(99)
  let drawn = []
  let ink : Map[Int32, () -> @nb.Color] = Map([])
  let day = @widgets.CalendarDay::new(
    (s, parent, date, foreground) => {
      ink[date.day] = foreground
      if date.day == 15 {
        drawn.push(date.day)
        f.ui.text(s, parent, () => "$\{price.get()}", size=10.0, color=_ => {
          foreground()
        })
        |> ignore
      }
    },
    height=46.0,
    label=date => if date.day == 15 { "$\{price.get()}" } else { "" },
  )
  f.ui.calendar(
    f.scope,
    f.root,
    90UL,
    "Booking",
    () => Some(picked.get()),
    d => picked.set(d),
    today=() => Some(cal_day(15)),
    day~,
  )
  |> ignore
  f.frame()
  assert_eq(drawn, [15])
  let days = f.ax().filter(n => n.role == 20U)
  let fifteenth = days.iter().find_first(n => n.label.has_prefix("2024-01-15"))
  assert_true(fifteenth is Some(_))
  let node = fifteenth.unwrap()
  assert_eq(node.label, "2024-01-15, today, $99")
  let rect = f
    .scene()
    .abs_rect({ idx: node.packed.to_int(), gen: (node.packed >> 32).to_uint(), })
    .unwrap()
  assert_eq(rect.h, 46.0)
  // Reactive AX note update.
  price.set(120)
  let updated = f
    .ax()
    .iter()
    .find_first(n => n.role == 20U && n.label.has_prefix("2024-01-15"))
    .unwrap()
  assert_eq(updated.label, "2024-01-15, today, $120")
  // Non-annotated day has plain ISO label.
  let tenth = days.iter().find_first(n => n.label == "2024-01-10")
  assert_true(tenth is Some(_))
  // Content moves no number, and its colour follows the fill of the picked day.
  let scene = f.scene()
  let tops = ["2024-01-15", "2024-01-16"].map(name => {
    let cell = f.ax().iter().find_first(n => n.label.has_prefix(name)).unwrap()
    let number = scene.children_ids({
        idx: cell.packed.to_int(),
        gen: (cell.packed >> 32).to_uint(),
      })[0]
    scene.abs_rect(number).unwrap().y
  })
  assert_eq(tops[0], tops[1])
  assert_true(ink[10]() != ink[16]())
  picked.set(cal_day(16))
  assert_true(ink[10]() != ink[16]())
}

///|
test "calendar custom day ignores hostile heights" {
  for bad in ([0.0, -20.0, 0.0 / 0.0, 1.0 / 0.0] : Array[Float]) {
    let f = fx()
    let day = @widgets.CalendarDay::new((_, _, _, _) => (), height=bad)
    f.ui.calendar(
      f.scope,
      f.root,
      91UL,
      "Hostile",
      () => Some(cal_day(1)),
      _ => (),
      day~,
    )
    |> ignore
    f.frame()
    let first = f.ax().iter().find_first(n => n.role == 20U).unwrap()
    let rect = f
      .scene()
      .abs_rect({
        idx: first.packed.to_int(),
        gen: (first.packed >> 32).to_uint(),
      })
      .unwrap()
    assert_eq(rect.h, 28.0)
  }
}

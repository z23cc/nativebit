///|
fn focus_wheel_col(f : Fx, label : String) -> Bool raise {
  for a in f.ax() {
    if a.role == 19U && a.label == label {
      return f.driver.focus_id({
        idx: a.packed.to_int(),
        gen: (a.packed >> 32).to_uint(),
      })
    }
  }
  false
}

///|
test "date_wheel corrects end-of-month day, enforces bounds and skips refused days" {
  let f = fx()
  let date = f.scope.signal(@widgets.CalendarDate::new(2024, 1, 31).unwrap())
  let _ = f.ui.date_wheel(
    f.scope,
    f.root,
    70UL,
    "Birthday",
    () => date.get(),
    d => date.set(d),
    min=@widgets.CalendarDate::new(2023, 1, 1).unwrap(),
    max=@widgets.CalendarDate::new(2025, 12, 31).unwrap(),
    selectable=d => !(d.year == 2024 && d.month == 2 && d.day == 29),
  )
  f.frame()
  // Default order (no locale): Year (0), Month (1), Day (2).
  let boxes = f.ax().filter(a => a.role == 19U)
  assert_eq(boxes.map(a => a.label), ["Year", "Month", "Day"])
  // Focus Month column and press Down: Jan 31 -> Feb 2024 (leap year has 29, refused -> 28).
  assert_true(focus_wheel_col(f, "Month"))
  f.step_key(@engine.vk_down)
  assert_eq(date.peek().iso(), "2024-02-28")
  // Switch back to Jan 31, then change year to 2023 and month to Feb -> 2023-02-28.
  date.set(@widgets.CalendarDate::new(2023, 1, 31).unwrap())
  f.frame()
  assert_true(focus_wheel_col(f, "Month"))
  f.step_key(@engine.vk_down)
  assert_eq(date.peek().iso(), "2023-02-28")
}

///|
test "date_wheel orders columns from the active locale" {
  for
    (tag, expected) in [
      ("en-US", ["Month", "Day", "Year"]),
      ("de-DE", ["Tag", "Monat", "Jahr"]),
      ("en-CA", ["Year", "Month", "Day"]),
    ] {
    let f = fx()
    let ui = f.ui.with_locale(() => @widgets.Locale::new(tag))
    let date = f.scope.signal(@widgets.CalendarDate::new(2024, 6, 15).unwrap())
    let _ = ui.date_wheel(f.scope, f.root, 71UL, "Date", () => date.get(), d => {
      date.set(d)
    })
    f.frame()
    let boxes = f.ax().filter(a => a.role == 19U)
    assert_eq(boxes.map(a => a.label), expected)
  }
}

///|
test "time_wheel carries the hour across minute wrap only when carry is enabled" {
  for carry in [false, true] {
    let f = fx()
    let time = f.scope.signal(@widgets.TimeOfDay::new(10, 59).unwrap())
    let _ = f.ui.time_wheel(
      f.scope,
      f.root,
      72UL,
      "Alarm",
      () => time.get(),
      t => time.set(t),
      carry~,
    )
    f.frame()
    assert_true(focus_wheel_col(f, "minute"))
    f.step_key(@engine.vk_down)
    assert_eq(time.peek().iso(), if carry { "11:00:00" } else { "10:00:00" })
    f.step_key(@engine.vk_up)
    assert_eq(time.peek().iso(), if carry { "10:59:00" } else { "10:59:00" })
  }
}

///|
test "time_wheel carries the hour over a page that passes 59 or 0" {
  for hour12 in [false, true] {
    let f = fx()
    let time = f.scope.signal(@widgets.TimeOfDay::new(11, 44).unwrap())
    let _ = f.ui.time_wheel(
      f.scope,
      f.root,
      72UL,
      "Alarm",
      () => time.get(),
      t => time.set(t),
      hour12~,
      carry=true,
      rows=17,
    )
    f.frame()
    assert_true(focus_wheel_col(f, "minute"))
    f.step_key(@engine.vk_page_up)
    assert_eq(time.peek().iso(), "11:27:00")
    f.step_key(@engine.vk_page_down)
    f.step_key(@engine.vk_page_down)
    assert_eq(time.peek().iso(), "12:01:00")
    f.step_key(@engine.vk_page_up)
    assert_eq(time.peek().iso(), "11:44:00")
  }
}

///|
test "time_wheel follows 12/24-hour clock and period column order from locale" {
  for
    (tag, expected) in [
      ("en-US", ["hour", "minute", "AM/PM"]),
      ("de-DE", ["Stunde", "Minute"]),
      ("ja-JP", ["午前・午後", "時", "分"]),
    ] {
    let f = fx()
    let ui = f.ui.with_locale(() => @widgets.Locale::new(tag))
    let time = f.scope.signal(@widgets.TimeOfDay::new(14, 30).unwrap())
    let _ = ui.time_wheel(
      f.scope,
      f.root,
      73UL,
      "Clock",
      () => time.get(),
      t => time.set(t),
      hour12?=if tag == "ja-JP" { Some(true) } else { None },
    )
    f.frame()
    let boxes = f.ax().filter(a => a.role == 19U)
    assert_eq(boxes.map(a => a.label), expected)
  }
}

///|
test "date_wheel and time_wheel disable on inverted bounds" {
  let f = fx()
  let _ = f.ui.date_wheel(
    f.scope,
    f.root,
    74UL,
    "Bad date",
    () => @widgets.CalendarDate::new(2024, 5, 1).unwrap(),
    _ => (),
    min=@widgets.CalendarDate::new(2024, 6, 1).unwrap(),
    max=@widgets.CalendarDate::new(2024, 5, 1).unwrap(),
  )
  let _ = f.ui.time_wheel(
    f.scope,
    f.root,
    75UL,
    "Bad time",
    () => @widgets.TimeOfDay::new(12, 0).unwrap(),
    _ => (),
    min=@widgets.TimeOfDay::new(18, 0).unwrap(),
    max=@widgets.TimeOfDay::new(9, 0).unwrap(),
  )
  f.frame()
  for b in f.ax().filter(a => a.role == 19U) {
    assert_false(has(b.flags, ax_enabled))
  }
}

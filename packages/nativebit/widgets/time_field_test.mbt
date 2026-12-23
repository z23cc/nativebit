///|
fn clock_time(h : Int32, m : Int32, s~ : Int32 = 0) -> @widgets.TimeOfDay {
  @widgets.TimeOfDay::new(h, m, second=s).unwrap()
}

///|
fn time_segment(i : UInt64) -> UInt64 {
  part_key_of(part_key_of(30UL, 0x53454700UL), i)
}

///|
fn Fx::time_char(self : Fx, c : Char) -> Unit raise {
  assert_eq(self.driver.push_key(@signal.KeyInput::chord(0U, c)), L3)
  self.frame()
}

///|
fn time_fixture(
  f : Fx,
  initial : @widgets.TimeOfDay,
  min? : @widgets.TimeOfDay,
  max? : @widgets.TimeOfDay,
  seconds~ : Bool = false,
  hour12~ : Bool = false,
  enabled~ : Bool = true,
) -> @signal.Signal[@widgets.TimeOfDay] raise {
  let v = f.scope.signal(initial)
  f.ui.time_field(
    f.scope,
    f.root,
    30UL,
    "Alarm",
    () => v.get(),
    t => v.set(t),
    min?,
    max?,
    seconds~,
    hour12~,
    enabled=() => enabled,
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  v
}

///|
test "disabling a time field drops a digit that waits for its second" {
  for frames in [0, 1] {
    let f = fx()
    let value = f.scope.signal(clock_time(9, 30))
    let enabled = f.scope.signal(true)
    let changes = Ref(0)
    f.ui.time_field(
      f.scope,
      f.root,
      30UL,
      "Alarm",
      () => value.get(),
      _ => changes.val += 1,
      enabled=() => enabled.get(),
    )
    |> ignore
    f.ui.button(f.scope, f.root, 31UL, () => "Next", () => ()) |> ignore
    f.frame()
    f.step_key(@engine.vk_tab)
    f.time_char('1')
    enabled.set(false)
    for _ in 0..<frames {
      f.frame()
    }
    f.click_key(31UL)
    f.frame()
    assert_eq(changes.val, 0)
    assert_eq(f.ax_by_key(time_segment(0UL)).label, "Alarm hour, 09")
  }
}

///|
test "TimeOfDay accepts just the hours, minutes and seconds of one day" {
  assert_eq(clock_time(0, 0).iso(), "00:00:00")
  assert_eq(clock_time(23, 59, s=59).iso(), "23:59:59")
  for
    (h, m, s) in [
      (-1, 0, 0),
      (24, 0, 0),
      (1, -1, 0),
      (1, 60, 0),
      (1, 1, -1),
      (1, 1, 60),
    ] {
    assert_true(@widgets.TimeOfDay::new(h, m, second=s) is None)
  }
}

///|
test "time field advances on complete digits and commits a pending digit on arrows or blur" {
  let f = fx()
  let v = time_fixture(f, clock_time(8, 30))
  f.time_char('9')
  assert_eq(v.get().iso(), "09:30:00")
  assert_true(f.on(time_segment(1UL)))
  f.time_char('3')
  f.step_key(@engine.vk_left)
  assert_eq(v.get().iso(), "09:03:00")
  f.time_char('1')
  assert_eq(v.get().hour, 9)
  assert_true(f.on(time_segment(0UL)))
  f.time_char('2')
  assert_eq(v.get().hour, 12)
  assert_true(f.on(time_segment(1UL)))
  f.step_key(@engine.vk_left)
  f.time_char('2')
  f.step_key(@engine.vk_right)
  assert_eq(v.get().hour, 2)
  f.time_char('5')
  f.click_key(time_segment(0UL))
  f.frame()
  assert_eq(v.get().iso(), "02:05:00")
}

///|
test "time field only consumes Escape with a pending digit and Backspace also drops it" {
  let f = fx()
  let v = time_fixture(f, clock_time(8, 30))
  for key in [@engine.vk_escape, @engine.vk_backspace] {
    f.time_char('1')
    assert_eq(f.ax_by_key(time_segment(0UL)).label, "Alarm hour, 01")
    assert_eq(f.press(key), L3)
    f.frame()
    assert_eq(f.press(@engine.vk_escape), Unhandled)
    assert_eq(f.ax_by_key(time_segment(0UL)).label, "Alarm hour, 08")
    f.step_key(@engine.vk_right)
    assert_eq(v.get().hour, 8)
    f.step_key(@engine.vk_left)
  }
}

///|
test "time field wraps each segment independently and ignores inverted limits" {
  let f = fx()
  let v = time_fixture(
    f,
    clock_time(23, 59, s=59),
    seconds=true,
    min=clock_time(21, 0),
    max=clock_time(5, 0),
  )
  for
    (i, name, expected) in [
      (0UL, "hour", "00:59:59"),
      (1UL, "minute", "23:00:59"),
      (2UL, "second", "23:59:00"),
    ] {
    f.step_key(@engine.vk_up)
    assert_eq(v.get().iso(), expected)
    assert_eq(f.ax_by_key(time_segment(i)).label, "Alarm " + name + ", 00")
    f.step_key(@engine.vk_down)
    assert_eq(v.get().iso(), "23:59:59")
    f.step_key(@engine.vk_tab)
  }
}

///|
test "time field limits stop steps and clamp typed times" {
  let f = fx()
  let v = time_fixture(
    f,
    clock_time(10, 15),
    min=clock_time(10, 15),
    max=clock_time(14, 45),
  )
  f.step_key(@engine.vk_down)
  assert_eq(v.get().iso(), "10:15:00")
  f.time_char('2')
  f.time_char('0')
  assert_eq(v.get().iso(), "14:45:00")
  f.step_key(@engine.vk_up)
  assert_eq(v.get().iso(), "14:45:00")
  f.step_key(@engine.vk_left)
  f.time_char('9')
  assert_eq(v.get().iso(), "10:15:00")
}

///|
test "time field displays midnight and noon as 12 and accepts A and P in the period" {
  let f = fx()
  let v = time_fixture(f, clock_time(0, 5), hour12=true)
  assert_eq(f.ax_by_key(time_segment(0UL)).label, "Alarm hour, 12")
  f.time_char('1')
  f.time_char('2')
  f.step_key(@engine.vk_right)
  assert_eq(f.ax_by_key(time_segment(3UL)).label, "Alarm AM/PM, AM")
  assert_eq(v.get().hour, 0)
  f.time_char('p')
  assert_eq(v.get().hour, 12)
  assert_eq(f.ax_by_key(time_segment(0UL)).label, "Alarm hour, 12")
  assert_eq(f.ax_by_key(time_segment(3UL)).label, "Alarm AM/PM, PM")
  f.time_char('a')
  assert_eq(v.get().hour, 0)
}

///|
test "disabled time field skips all segments" {
  let f = fx()
  let v = time_fixture(f, clock_time(9, 12), enabled=false)
  assert_false(f.focused().is_present())
  f.click_key(time_segment(0UL))
  f.step_key(@engine.vk_up)
  assert_eq(v.get().iso(), "09:12:00")
  assert_false(has(f.ax_by_key(time_segment(0UL)).flags, ax_enabled))
}

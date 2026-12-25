///|
/// Clamp `date` into `[min, max]` and, if `selectable` refuses it, pick the nearest allowed day in
/// the same month within `[min, max]`. Returns `None` if no day in that month is allowed.
fn resolve_wheel_date(
  year : Int32,
  month : Int32,
  day : Int32,
  min : CalendarDate,
  max : CalendarDate,
  selectable : (CalendarDate) -> Bool,
) -> CalendarDate? {
  guard min <= max else { return None }
  let last = month_days(year, month)
  let raw : CalendarDate = { year, month, day: day.clamp(min=1, max=last), }
  let clamped = if raw < min { min } else if raw > max { max } else { raw }
  let allows = (d : CalendarDate) => d >= min && d <= max && selectable(d)
  if allows(clamped) {
    return Some(clamped)
  }
  let count = month_days(clamped.year, clamped.month)
  let idx = nearest_row(clamped.day - 1, count, i => {
    allows({ year: clamped.year, month: clamped.month, day: i + 1, })
  })
  if idx < 0 {
    None
  } else {
    Some({ year: clamped.year, month: clamped.month, day: idx + 1, })
  }
}

///|
/// Date picker built on `Ui::wheel_picker` with year, month and day wheels ordered by the active
/// `Locale`. Changing the month or year corrects the day at month ends (including leap years),
/// respects `[min, max]` and skips days refused by `selectable`. An inverted range disables it.
pub fn Ui::date_wheel(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> CalendarDate,
  on_change : (CalendarDate) -> Unit,
  min~ : CalendarDate = first_date,
  max~ : CalendarDate = last_date,
  selectable~ : (CalendarDate) -> Bool = every_date,
  rows~ : Int32 = 5,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let valid = min <= max
  let on = () => valid && enabled()
  let min_year = min.year
  let year_count = if valid { max.year - min.year + 1 } else { 0 }
  let graph = sc.graph()
  let cur = () => {
    let d = value()
    if !valid {
      d
    } else if d < min {
      min
    } else if d > max {
      max
    } else {
      d
    }
  }
  let send = (y : Int32, m : Int32, d : Int32) => {
    guard graph.untrack(on) else { return }
    if resolve_wheel_date(y, m, d, min, max, selectable) is Some(next) &&
      next != graph.untrack(value) {
      on_change(next)
    }
  }
  let make_columns = (order : (Int32, Int32, Int32)) => {
    let year_col = WheelColumn::new(
      self.word(Year, "Year"),
      () => year_count,
      i => date_digits(min_year + i, 4),
      () => (cur().year - min_year).clamp(min=0, max=(year_count - 1).max(0)),
      i => {
        let now = graph.untrack(cur)
        send(min_year + i, now.month, now.day)
      },
      width=80.0,
    )
    let month_col = WheelColumn::new(
      self.word(Month, "Month"),
      () => if valid { 12 } else { 0 },
      i => {
        self
        .locale_now()
        .map(l => l.month_name(i + 1, true))
        .unwrap_or_else(() => date_digits(i + 1, 2))
      },
      () => cur().month - 1,
      i => {
        let now = graph.untrack(cur)
        send(now.year, i + 1, now.day)
      },
      disabled=i => {
        let y = cur().year
        let m = i + 1
        (y == min.year && m < min.month) || (y == max.year && m > max.month)
      },
      wrap=true,
      width=84.0,
    )
    let day_col = WheelColumn::new(
      self.word(Day, "Day"),
      () => if valid { month_days(cur().year, cur().month) } else { 0 },
      i => date_digits(i + 1, 2),
      () => cur().day - 1,
      i => {
        let now = graph.untrack(cur)
        send(now.year, now.month, i + 1)
      },
      disabled=i => {
        let now = cur()
        let d : CalendarDate = { year: now.year, month: now.month, day: i + 1, }
        d < min || d > max || !selectable(d)
      },
      wrap=true,
      width=64.0,
    )
    let (yi, mi, di) = order
    let cols : Array[WheelColumn] = [year_col, month_col, day_col]
    let placed : Array[WheelColumn] = [year_col, month_col, day_col]
    placed[yi] = cols[0]
    placed[mi] = cols[1]
    placed[di] = cols[2]
    placed
  }
  let order_of = () => {
    match self.locale_now() {
      Some(l) => {
        let (y, m, d, _) = l.order()
        (y, m, d)
      }
      None => (0, 1, 2)
    }
  }
  if self.locale is Some(_) {
    let host = self.add_box(sc, parent, part_key(key, 0x44574853UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
    })
    @signal.for_each_in(
      sc,
      host,
      () => {
        let (y, m, d) = order_of()
        [(y * 9 + m * 3 + d + 1).to_uint64()]
      },
      (s, _) => {
        let box = self.new_box(s, 0UL, layout={
          ..@engine.LayoutStyle::default(),
          direction: Row,
          flex_shrink: 0.0,
        })
        self.wheel_picker(
          s,
          box,
          key,
          label,
          make_columns(sc.graph().untrack(order_of)),
          rows~,
          enabled=on,
        )
        |> ignore
        box
      },
    )
    host
  } else {
    self.wheel_picker(
      sc,
      parent,
      key,
      label,
      make_columns((0, 1, 2)),
      rows~,
      enabled=on,
    )
  }
}

///|
/// Apply a minute wheel change to `cur`, carrying the hour forward or backward when `carry` is
/// set and the wheel, which turns the shorter way, passes between 59 and 0.
fn time_wheel_minute(
  cur : TimeOfDay,
  next_min : Int32,
  carry : Bool,
) -> TimeOfDay {
  let by = next_min - cur.minute
  let hour_delta = if !carry {
    0
  } else if by < -30 {
    1
  } else if by > 30 {
    -1
  } else {
    0
  }
  let hour = (cur.hour + hour_delta + 24) % 24
  { ..cur, hour, minute: next_min, }
}

///|
/// Time picker built on `Ui::wheel_picker` with hour, minute, optional second, and 12/24-hour
/// period columns ordered by the active `Locale`. When `carry` is true, wrapping minutes across
/// the hour boundary carries the hour (and AM/PM on a 12-hour clock). Respects `[min, max]`.
pub fn Ui::time_wheel(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> TimeOfDay,
  on_change : (TimeOfDay) -> Unit,
  min? : TimeOfDay,
  max? : TimeOfDay,
  seconds~ : Bool = false,
  hour12? : Bool,
  carry~ : Bool = false,
  rows~ : Int32 = 5,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let day_start : TimeOfDay = { hour: 0, minute: 0, second: 0, }
  let day_end : TimeOfDay = { hour: 23, minute: 59, second: 59, }
  let low = min.unwrap_or(day_start)
  let high = max.unwrap_or(day_end)
  let valid = low <= high
  let on = () => valid && enabled()
  let graph = sc.graph()
  let mount = (
    s : @signal.Scope,
    box : @signal.NodeHandle,
    use12 : Bool,
    prefix : Bool,
  ) => {
    let spec : TimeSpec = { hour12: use12, min: low, max: high, }
    let cur = () => if valid { spec.clamp(value()) } else { value() }
    let send = (next : TimeOfDay) => {
      guard graph.untrack(on) else { return }
      let clamped = spec.clamp(next)
      if clamped != graph.untrack(value) {
        on_change(clamped)
      }
    }
    let hour_col = WheelColumn::new(
      self.word(Hour, "hour"),
      () => if !valid { 0 } else if use12 { 12 } else { 24 },
      i => date_digits(if use12 { i + 1 } else { i }, 2),
      () => if use12 { spec.read(cur(), Hour) - 1 } else { cur().hour },
      i => {
        let now = graph.untrack(cur)
        send(spec.write(now, Hour, if use12 { i + 1 } else { i }))
      },
      disabled=i => {
        let h = if use12 { cur().hour / 12 * 12 + (i + 1) % 12 } else { i }
        h < low.hour || h > high.hour
      },
      wrap=true,
      width=64.0,
    )
    let min_col = WheelColumn::new(
      self.word(Minute, "minute"),
      () => if valid { 60 } else { 0 },
      i => date_digits(i, 2),
      () => cur().minute,
      i => {
        let now = graph.untrack(cur)
        send(time_wheel_minute(now, i, carry))
      },
      disabled=i => {
        let now = cur()
        let cand = time_wheel_minute(now, i, carry)
        cand < low || cand > high
      },
      wrap=true,
      width=64.0,
    )
    let cols : Array[WheelColumn] = [hour_col, min_col]
    if seconds {
      cols.push(
        WheelColumn::new(
          self.word(Second, "second"),
          () => if valid { 60 } else { 0 },
          i => date_digits(i, 2),
          () => cur().second,
          i => {
            let now = graph.untrack(cur)
            send({ ..now, second: i, })
          },
          disabled=i => {
            let now = cur()
            let cand : TimeOfDay = { ..now, second: i, }
            cand < low || cand > high
          },
          wrap=true,
          width=64.0,
        ),
      )
    }
    if use12 {
      let period_col = WheelColumn::new(
        self.word(Period, "AM/PM"),
        () => if valid { 2 } else { 0 },
        i => {
          if i == 0 {
            self.word(Morning, "AM")
          } else {
            self.word(Afternoon, "PM")
          }
        },
        () => cur().hour / 12,
        i => {
          let now = graph.untrack(cur)
          send(spec.write(now, Period, i))
        },
        disabled=i => (i == 0 && low.hour >= 12) || (i == 1 && high.hour < 12),
        width=72.0,
      )
      if prefix {
        cols.insert(0, period_col)
      } else {
        cols.push(period_col)
      }
    }
    self.wheel_picker(s, box, key, label, cols, rows~, enabled=on)
  }
  if self.locale is Some(read) {
    let host = self.add_box(sc, parent, part_key(key, 0x54574853UL), layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
    })
    let mode = () => {
      let l = read()
      if !hour12.unwrap_or(!l.hour24) {
        return [1UL]
      }
      let pref = if l.pack is Some(_) {
        l.item("clock").has_prefix("a")
      } else {
        l.east()
      }
      [if pref { 2UL } else { 3UL }]
    }
    @signal.for_each_in(sc, host, mode, (s, id) => {
      let box = self.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Row,
        flex_shrink: 0.0,
      })
      mount(s, box, id != 1UL, id == 2UL) |> ignore
      box
    })
    host
  } else {
    mount(sc, parent, hour12.unwrap_or(false), false)
  }
}

///|
/// A date in the proleptic Gregorian calendar, without time or zone.
#derive(Eq, Compare)
pub struct CalendarDate {
  year : Int32
  month : Int32
  day : Int32
}

///|
fn month_days(year : Int32, month : Int32) -> Int32 {
  match month {
    2 =>
      if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
        29
      } else {
        28
      }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
/// Years 1–9999. Months and days start at 1.
pub fn CalendarDate::new(
  year : Int32,
  month : Int32,
  day : Int32,
) -> CalendarDate? {
  guard year >= 1 &&
    year <= 9999 &&
    month >= 1 &&
    month <= 12 &&
    day >= 1 &&
    day <= month_days(year, month) else {
    return None
  }
  Some({ year, month, day, })
}

///|
fn date_digits(n : Int32, width : Int32) -> String {
  let s = n.to_string()
  String::make(width - s.length(), '0') + s
}

///|
/// ISO 8601 extended calendar date (YYYY-MM-DD).
pub fn CalendarDate::iso(self : CalendarDate) -> String {
  date_digits(self.year, 4) +
  "-" +
  date_digits(self.month, 2) +
  "-" +
  date_digits(self.day, 2)
}

///|
fn CalendarDate::month_index(self : CalendarDate) -> Int32 {
  (self.year - 1) * 12 + self.month - 1
}

///|
fn CalendarDate::page(self : CalendarDate, delta : Int32) -> CalendarDate {
  let index = (self.month_index() + delta).clamp(min=0, max=9999 * 12 - 1)
  let year = index / 12 + 1
  let month = index % 12 + 1
  { year, month, day: self.day.min(month_days(year, month)), }
}

///|
/// A day or week step can cross at most one month boundary.
fn CalendarDate::step(self : CalendarDate, delta : Int32) -> CalendarDate {
  let day = self.day + delta
  let last = month_days(self.year, self.month)
  if day < 1 {
    let prev = self.page(-1)
    {
      ..prev,
      day: if prev == self {
        1
      } else {
        month_days(prev.year, prev.month) + day
      },
    }
  } else if day > last {
    let next = self.page(1)
    { ..next, day: if next == self { last } else { day - last }, }
  } else {
    { ..self, day, }
  }
}

///|
/// The day of the week: 0 is Monday. 0001-01-01 was a Monday.
pub fn CalendarDate::weekday(self : CalendarDate) -> Int32 {
  let y = self.year - 1
  let mut days = 365 * y + y / 4 - y / 100 + y / 400 + self.day - 1
  for month in 1..<self.month {
    days += month_days(self.year, month)
  }
  days % 7
}

///|
/// The day in the first column of a calendar.
#derive(Eq, Debug)
pub(all) enum WeekStart {
  Monday
  Saturday
  Sunday
}

///|
fn CalendarSpec::offset(self : CalendarSpec, ui : Ui) -> Int32 {
  match self.week_start {
    Some(Monday) => 0
    Some(Saturday) => 5
    Some(Sunday) => 6
    None => ui.locale_now().map(l => l.first_day - 1).unwrap_or(0)
  }
}

///|
/// A span of days, both ends included. `start` is never after `end`.
#derive(Eq)
pub struct DateRange {
  start : CalendarDate
  end : CalendarDate
}

///|
/// The range between two dates given in either order.
pub fn DateRange::new(a : CalendarDate, b : CalendarDate) -> DateRange {
  if a <= b {
    { start: a, end: b, }
  } else {
    { start: b, end: a, }
  }
}

///|
pub fn DateRange::contains(self : DateRange, date : CalendarDate) -> Bool {
  date >= self.start && date <= self.end
}

///|
let first_date : CalendarDate = { year: 1, month: 1, day: 1, }

///|
let last_date : CalendarDate = { year: 9999, month: 12, day: 31, }

///|
fn no_date() -> CalendarDate? {
  None
}

///|
fn every_date(_ : CalendarDate) -> Bool {
  true
}

///|
priv enum DayMark {
  Plain
  Picked
  Between
}

///|
/// App-drawn content placed below the day number in a calendar or date picker, with a taller row
/// height when needed and extra words read by the screen reader after the date. `draw` also gets the
/// colour of the day number, which stays readable when the day is picked or disabled.
struct CalendarDay {
  draw : (@signal.Scope, @signal.NodeHandle, CalendarDate, () -> @nb.Color) -> Unit
  height : Float?
  label : (CalendarDate) -> String
}

///|
pub fn CalendarDay::new(
  draw : (@signal.Scope, @signal.NodeHandle, CalendarDate, () -> @nb.Color) -> Unit,
  height? : Float,
  label~ : (CalendarDate) -> String = _ => "",
) -> CalendarDay {
  { draw, height, label, }
}

///|
/// What a calendar shows and which days it takes.
priv struct CalendarSpec {
  label : String
  months : Int32
  preview : @signal.Signal[CalendarDate?]?
  cursor : @signal.Signal[CalendarDate]
  mark : (CalendarDate) -> DayMark
  pick : (CalendarDate) -> Unit
  min : CalendarDate
  max : CalendarDate
  selectable : (CalendarDate) -> Bool
  week_start : WeekStart?
  today : () -> CalendarDate?
  enabled : () -> Bool
  day : CalendarDay?
}

///|
fn CalendarSpec::clamp(
  self : CalendarSpec,
  date : CalendarDate,
) -> CalendarDate {
  if date < self.min {
    self.min
  } else if date > self.max {
    self.max
  } else {
    date
  }
}

///|
fn CalendarSpec::allows(self : CalendarSpec, date : CalendarDate) -> Bool {
  date >= self.min && date <= self.max && (self.selectable)(date)
}

///|
/// A month calendar for one date. The caller owns `selected`; `on_pick` gets a date chosen by a
/// click, Return or Space. The inclusive bounds and `selectable`, a reactive read, say which dates
/// can be picked: the cursor stops at the bounds and passes over the others. `today` draws a mark, and
/// `week_start` names the first column. An inverted range disables the calendar.
///
/// The grid is one Tab stop. Alt+Up opens months, then years. Escape cancels browsing.
/// `months` (1–12) is an upper bound. The measured grid fits whole columns into `width`.
/// Arrows move by day and week, Home and End to the ends of the week,
/// Page Up and Page Down by month, and with Shift by year. It opens on the selected date, else on
/// today, else at `min`, so give one of them; when `selected` changes, it turns to that.
///
/// AX: a list box named `label` whose options are the days, named by ISO date; NBAX has no
/// grid role. Returns the list box, keyed `key`.
pub fn Ui::calendar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> CalendarDate?,
  on_pick : (CalendarDate) -> Unit,
  min~ : CalendarDate = first_date,
  max~ : CalendarDate = last_date,
  selectable~ : (CalendarDate) -> Bool = every_date,
  week_start? : WeekStart,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  months~ : Int32 = 1,
  width~ : Float = 260 * Float::from_int(months.clamp(min=1, max=12)),
  day? : CalendarDay,
) -> @signal.NodeHandle {
  let start = selected().unwrap_or(today().unwrap_or(first_date))
  let spec : CalendarSpec = {
    label,
    months,
    preview: None,
    cursor: sc.signal(start),
    mark: date => if selected() == Some(date) { Picked } else { Plain },
    pick: on_pick,
    min,
    max,
    selectable,
    week_start,
    today,
    enabled: () => min <= max && enabled(),
    day,
  }
  spec.follow(sc, selected)
  self.calendar_box(sc, parent, key, spec, width)
}

///|
/// Keeps the cursor within the bounds, and moves it to `target` when that changes.
fn CalendarSpec::follow(
  self : CalendarSpec,
  sc : @signal.Scope,
  target : () -> CalendarDate?,
) -> Unit {
  self.cursor.set(self.clamp(self.cursor.peek()))
  let shown = sc.memo(target)
  sc.effect(() => if shown.get() is Some(d) { self.cursor.set(self.clamp(d)) })
}

///|
/// What picking `date` does to a range calendar: the start waiting for its end, or the finished
/// range. A range over a date that cannot be picked is not made; `date` starts a new one.
fn range_pick(
  anchor : CalendarDate?,
  date : CalendarDate,
  allows : (CalendarDate) -> Bool,
) -> (CalendarDate?, DateRange?) {
  guard anchor is Some(a) else { return (Some(date), None) }
  let range = DateRange::new(a, date)
  let mut d = range.start
  while d < range.end {
    if !allows(d) {
      return (Some(date), None)
    }
    d = d.step(1)
  }
  // The end is the first pick when that is the later day, and may be refused by now.
  if !allows(range.end) {
    return (Some(date), None)
  }
  (None, Some(range))
}

///|
/// A month calendar for a range of dates. The first pick marks one end and the second, before or
/// after it, calls `on_change` with the range; between the two the days up to the cursor are
/// tinted and Escape drops the first. A range cannot hold a date `selectable` refuses: such a
/// second pick is the first of a new range. A half-picked range is dropped when `selected` changes.
/// Everything else is as in `Ui::calendar`.
pub fn Ui::range_calendar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> DateRange?,
  on_change : (DateRange) -> Unit,
  min~ : CalendarDate = first_date,
  max~ : CalendarDate = last_date,
  selectable~ : (CalendarDate) -> Bool = every_date,
  week_start? : WeekStart,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  months~ : Int32 = 1,
  width~ : Float = 260 * Float::from_int(months.clamp(min=1, max=12)),
  day? : CalendarDay,
) -> @signal.NodeHandle {
  self.range_view(
    sc,
    parent,
    key,
    label,
    selected,
    on_change,
    min~,
    max~,
    selectable~,
    week_start?,
    today~,
    enabled~,
    months~,
    width~,
    day?,
    popup=false,
  )
}

///|
fn Ui::range_view(
  self : Ui,
  popup~ : Bool,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> DateRange?,
  on_change : (DateRange) -> Unit,
  min~ : CalendarDate = first_date,
  max~ : CalendarDate = last_date,
  selectable~ : (CalendarDate) -> Bool = every_date,
  week_start? : WeekStart,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  months~ : Int32 = 1,
  width~ : Float = 260 * Float::from_int(months.clamp(min=1, max=12)),
  day? : CalendarDay,
) -> @signal.NodeHandle {
  let anchor : @signal.Signal[CalendarDate?] = sc.signal(None)
  let start = match selected() {
    Some(range) => range.start
    None => today().unwrap_or(first_date)
  }
  let cursor = sc.signal(start)
  let mark : (CalendarDate) -> DayMark = date => {
    let range = match anchor.get() {
      Some(a) => Some(DateRange::new(a, cursor.get()))
      None => selected()
    }
    match range {
      Some(r) if r.contains(date) =>
        match anchor.get() {
          Some(a) => if date == a { Picked } else { Between }
          None =>
            if date == r.start || date == r.end {
              Picked
            } else {
              Between
            }
        }
      _ => Plain
    }
  }
  let allows = (d : CalendarDate) => d >= min && d <= max && selectable(d)
  let spec : CalendarSpec = {
    label,
    months,
    preview: Some(anchor),
    cursor,
    mark,
    pick: date => {
      let (next, range) = range_pick(anchor.peek(), date, allows)
      anchor.set(next)
      if range is Some(r) {
        on_change(r)
      }
    },
    min,
    max,
    selectable,
    week_start,
    today,
    enabled: () => min <= max && enabled(),
    day,
  }
  spec.follow(sc, () => selected().map(r => r.start))
  let outside = sc.memo(selected)
  sc.effect(() => {
    outside.get() |> ignore
    anchor.set_if_changed(None) |> ignore
  })
  sc.effect(() => if !(spec.enabled)() { anchor.set_if_changed(None) |> ignore })
  self.calendar_box(sc, parent, key, spec, width, keys=() => {
    if !popup && anchor.peek() is Some(_) {
      [(@engine.chord_key(0U, @engine.vk_escape), () => anchor.set(None))]
    } else {
      []
    }
  })
}

///|
fn Ui::calendar_box(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  spec : CalendarSpec,
  width : Float,
  keys~ : () -> Array[(UInt32, () -> Unit)] = no_keys,
) -> @signal.NodeHandle {
  let width = if width.is_finite() && width > 0 { width } else { 260 }
  let outer = self.add_box(sc, parent, part_key(key, 0x43414C4F55544552UL), layout={
    ..@engine.LayoutStyle::default().with_w(Pt(width)).with_max_w(Pct(100.0)),
    direction: Column,
    flex_shrink: 0.0,
  })
  self.calendar_month(sc, outer, key, spec, keys~)
}

///|
/// The header, the weekday names and the days, stacked in `parent`. Returns the day list.
fn Ui::calendar_month(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  spec : CalendarSpec,
  keys~ : () -> Array[(UInt32, () -> Unit)] = no_keys,
) -> @signal.NodeHandle {
  let cursor = spec.cursor
  let enabled = spec.enabled
  let page = (delta : Int32) => {
    cursor.set(spec.clamp(cursor.peek().page(delta)))
  }
  let step = (delta : Int32) => {
    cursor.set(spec.clamp(cursor.peek().step(delta)))
  }
  let pick = (date : CalendarDate) => {
    guard enabled() && spec.allows(date) else { return }
    cursor.set(date)
    (spec.pick)(date)
  }
  // Days, months and years share the same focus stop and date cursor.
  let level = sc.signal(0)
  let saved = Ref(cursor.peek())
  let stride = () => if level.peek() == 2 { 12 } else { 1 }
  let index = () => {
    if level.peek() == 2 {
      (cursor.peek().year - 1) % 12
    } else {
      cursor.peek().month - 1
    }
  }
  let zoom = (date : CalendarDate) => {
    if level.peek() == 0 {
      saved.val = cursor.peek()
      cursor.set(spec.clamp(date))
      level.set(1)
    } else {
      level.set(2)
    }
  }
  let header = self.row(
    sc,
    parent,
    key=part_key(key, 0x43414C48454144UL),
    gap=2,
  )
  let center = {
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
    direction: Row,
    justify_content: Center,
    align_items: Center,
    flex_grow: 1.0,
  }
  // Keep the keyboard stop stable when a month and its day actions are replaced.
  let grid = self.row(sc, parent, key~, gap=8)
  grid.bind_control_flags(() => control_flags(enabled(), 0U))
  grid.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
    })
  })
  grid.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=1.0,
        ),
      },
    ]
  })
  self.driver.set_ax_role(grid, Some(ListBox)) |> ignore
  self.driver.set_ax_label(grid, spec.label) |> ignore
  let size = self.driver.watch_layout(grid)
  let count = sc.memo(() => {
    let n = ((size().w + 8) / 224)
      .to_int()
      .clamp(min=1, max=spec.months.clamp(min=1, max=12))
    n.min((spec.max.month_index() - spec.min.month_index() + 1).max(1))
  })
  let start = sc.signal(cursor.peek().month_index())
  sc.effect(() => {
    let i = cursor.get().month_index()
    let n = count.get()
    start.set_if_changed(
      start
      .peek()
      .clamp(min=i - n + 1, max=i)
      .min(spec.max.month_index() - n + 1)
      .max(0),
    )
    |> ignore
  })
  // Month indices end at 119987. Separate keys preserve the grid across view changes.
  let shown = () => {
    let i = cursor.get()
    match level.get() {
      1 => [120000UL + i.year.to_uint64()]
      2 => [140000UL + ((i.year - 1) / 12).to_uint64()]
      _ => Array::makei(count.get(), j => (start.get() + j).to_uint64())
    }
  }
  let pager = (delta : Int32, glyph : String, name : () -> String) => {
    let btn = self.button(
      sc,
      header,
      part_key_at(
        key,
        0x43414C50414745UL,
        delta.to_int64().reinterpret_as_uint64(),
      ),
      () => glyph,
      () => {
        if level.peek() == 0 {
          start.set((start.peek() + delta).max(spec.min.month_index()))
          page(delta)
        } else {
          page(delta * 12)
        }
        self.driver.focus_id(grid.id()) |> ignore
      },
      enabled=() => {
        let index = cursor.get().month_index()
        enabled() &&
        (if delta < 0 {
          index > spec.min.month_index()
        } else {
          index < spec.max.month_index()
        })
      },
      focusable=false,
      variant=Ghost,
      layout=l => { ..l.with_w(Pt(30.0)), pad_l: 0.0, pad_r: 0.0, },
    )
    self.bind_ax_label(sc, btn, () => {
      if level.get() == 0 {
        name()
      } else if delta.abs() == 1 {
        if delta < 0 {
          self.word(PreviousYear, "Previous year")
        } else {
          self.word(NextYear, "Next year")
        }
      } else if delta < 0 {
        self.word(PreviousYears, "Previous 12 years")
      } else {
        self.word(NextYears, "Next 12 years")
      }
    })
  }
  pager(-12, "«", () => self.word(PreviousYear, "Previous year"))
  pager(-1, "‹", () => self.word(PreviousMonth, "Previous month"))
  @signal.for_each_in(sc, header, shown, (s, id) => {
    let title = self.new_box(s, 0UL, layout=center)
    let date = first_date.page(id.to_int())
    let name = () => {
      match level.get() {
        1 => date_digits(cursor.get().year, 4)
        2 => {
          let y = (id.to_int() - 140000) * 12 + 1
          "\{y}–\{(y+11).min(9999)}"
        }
        _ =>
          match self.locale_now() {
            Some(l) if l.pack is Some(_) => l.packed_date(date, "head")
            Some(l) if l.east() => "\{date.year}年\{date.month}月"
            Some(l) =>
              l.month_name(date.month, true) + " " + date.year.to_string()
            None => date_digits(date.year, 4) + "-" + date_digits(date.month, 2)
          }
      }
    }
    self.button(
      s,
      title,
      self.next_key(),
      name,
      () => {
        zoom({
          ..date,
          day: cursor.peek().day.min(month_days(date.year, date.month)),
        })
        self.driver.focus_id(grid.id()) |> ignore
      },
      enabled=() => enabled() && level.get() != 2,
      focusable=false,
      variant=Ghost,
      layout=l => { ..l, pad_l: 0, pad_r: 0, },
    )
    |> ignore
    title
  })
  pager(1, "›", () => self.word(NextMonth, "Next month"))
  pager(12, "»", () => self.word(NextYear, "Next year"))
  let confirm = () => pick(cursor.peek())
  let confirms = [
    return_chord(),
    @engine.chord_key(0U, @engine.vk_space),
    @engine.chord_key(0U, @engine.vk_escape),
  ]
  let column = () => (cursor.peek().weekday() + 7 - spec.offset(self)) % 7
  self.driver.on_keys(
    grid,
    () => {
      let key = @engine.chord_key
      let shift = @engine.mod_shift
      if level.peek() != 0 {
        let nav = (n : Int32) => () => page(n * stride())
        return [
          (key(0U, @engine.vk_left), nav(-1)),
          (key(0U, @engine.vk_right), nav(1)),
          (key(0U, @engine.vk_up), nav(-3)),
          (key(0U, @engine.vk_down), nav(3)),
          (key(0U, @engine.vk_home), nav(-index())),
          (key(0U, @engine.vk_end), nav(11 - index())),
          (key(0U, @engine.vk_page_up), nav(-12)),
          (key(0U, @engine.vk_page_down), nav(12)),
          (
            key(0U, @engine.vk_escape),
            () => {
              cursor.set(saved.val)
              level.set(0)
            },
          ),
          (key(@engine.mod_alt, @engine.vk_up), () => level.set(2)),
          (return_chord(), () => level.set(0)),
          (key(0U, @engine.vk_space), () => level.set(0)),
        ]
      }
      [
        (key(@engine.mod_alt, @engine.vk_up), () => zoom(cursor.peek())),
        (key(0U, @engine.vk_left), () => step(-1)),
        (key(0U, @engine.vk_right), () => step(1)),
        (key(0U, @engine.vk_up), () => step(-7)),
        (key(0U, @engine.vk_down), () => step(7)),
        (key(0U, @engine.vk_home), () => step(-column())),
        (key(0U, @engine.vk_end), () => step(6 - column())),
        (key(0U, @engine.vk_page_up), () => page(-1)),
        (key(0U, @engine.vk_page_down), () => page(1)),
        (key(shift, @engine.vk_page_up), () => page(-12)),
        (key(shift, @engine.vk_page_down), () => page(12)),
        (return_chord(), confirm),
        (key(0U, @engine.vk_space), confirm),
        ..keys(),
      ]
    },
    repeat=chord => !confirms.contains(chord),
  )
  |> ignore
  let bodies = () => shown().map(id => id * 7UL + spec.offset(self).to_uint64())
  @signal.for_each_in(sc, grid, bodies, (s, token) => {
    let id = token / 7UL
    let shift = (token % 7UL).to_int()
    let body = self.new_box(s, 0UL, layout={
      ..center,
      direction: Column,
      align_items: Stretch,
      justify_content: Start,
    })
    if id >= 120000UL {
      let first = cursor.peek().month_index() - index() * stride()
      let unit = stride()
      for row in 0..<4 {
        let line = self.row(s, body)
        for col in 0..<3 {
          let target = first + (row * 3 + col) * unit
          let date = first_date.page(target)
          let label = () => {
            if unit == 1 {
              self
              .locale_now()
              .map(l => l.month_name(date.month, true))
              .unwrap_or(date_digits(date.month, 2))
            } else {
              date_digits(date.year, 4)
            }
          }
          if target > last_date.month_index() {
            self.add_box(s, line, 0UL, layout=center) |> ignore
            continue
          }
          let active = () => cursor.get().month_index() / unit == target / unit
          let item = self.button(
            s,
            line,
            self.next_key(),
            label,
            () => {
              page((target / unit - cursor.peek().month_index() / unit) * unit)
              level.set(0)
              self.driver.focus_id(grid.id()) |> ignore
            },
            enabled=() => {
              enabled() &&
              target / unit >= spec.min.month_index() / unit &&
              target / unit <= spec.max.month_index() / unit
            },
            focusable=false,
            variant=Ghost,
            layout=l => { ..center.with_h(l.h()), border_width: 1, },
          )
          item.bind_paint(() => {
            Some(
              self.palette
              .get()
              .control_style(if active() { Soft } else { Ghost })
              .paint(4),
            )
          })
          s.effect(() => {
            self.driver.set_ax_role(item, Some(ListOption(active(), active())))
            |> ignore
          })
        }
      }
      return body
    }
    let month = first_date.page(id.to_int())
    let first = (({ ..month, day: 1, } : CalendarDate).weekday() + 7 - shift) %
      7
    let last = month_days(month.year, month.month)
    // All visible months share one list box. Reindex retained days when the window slides.
    let positions = s.memo(() => {
      let mut offset = 0
      let mut total = 0
      for j in 0..<count.get() {
        let m = first_date.page(start.get() + j)
        if m.month_index() == month.month_index() {
          offset = total
        }
        total += month_days(m.year, m.month)
      }
      (offset, total)
    })
    let weekdays = self.row(s, body)
    self.driver.set_ax_hidden(weekdays, true) |> ignore
    let names = [
      () => self.word(Monday, "Mo"),
      () => self.word(Tuesday, "Tu"),
      () => self.word(Wednesday, "We"),
      () => self.word(Thursday, "Th"),
      () => self.word(Friday, "Fr"),
      () => self.word(Saturday, "Sa"),
      () => self.word(Sunday, "Su"),
    ]
    for i in 0..<7 {
      let col = self.add_box(s, weekdays, 0UL, layout=center.with_h(Pt(24.0)))
      self.add_text(
        s,
        col,
        0UL,
        () => {
          match self.locale_now() {
            Some(l) if l.pack is Some(_) =>
              l.item("D" + ((i + shift) % 7).to_string())
            _ => names[(i + shift) % 7]()
          }
        },
        size=m => m.label_size_pt,
        color=p => if enabled() { p.text_muted } else { p.text_disabled },
      )
      |> ignore
    }
    for week in 0..<6 {
      let row = self.row(s, body)
      row.bind_layout(() => {
        let base = Float::from_double(self.metrics.get().row_h_pt)
        let h = match spec.day {
          Some({ height: Some(v), .. }) if v.is_finite() && v > 0.0 =>
            v.max(base)
          _ => base
        }
        { ..@engine.LayoutStyle::default().with_h(Pt(h)), direction: Row, }
      })
      for col in 0..<7 {
        let day = week * 7 + col - first + 1
        let cell = self.add_box(s, row, 0UL, layout={
          ..center,
          direction: Column,
          // Numbers share one line whether or not a day has content of its own.
          justify_content: if spec.day is None {
            Center
          } else {
            Start
          },
          pad_t: if spec.day is None {
            0.0
          } else {
            4.0
          },
          border_width: 1.0,
        })
        if day >= 1 && day <= last {
          self.calendar_day(
            s,
            cell,
            { ..month, day, },
            () => {
              let (offset, total) = positions.get()
              @signal.AxPosition::new(day + offset, total.max(day + offset)).unwrap()
            },
            spec,
            pick,
          )
        }
      }
    }
    body
  })
  grid
}

///|
/// The size of the mark under today's number.
let today_mark_pt : Float = 3.0

///|
fn Ui::calendar_day(
  self : Ui,
  sc : @signal.Scope,
  cell : @signal.NodeHandle,
  date : CalendarDate,
  position : () -> @signal.AxPosition,
  spec : CalendarSpec,
  pick : (CalendarDate) -> Unit,
) -> Unit {
  let cursor = spec.cursor
  if spec.preview is Some(anchor) {
    let hovered = self.driver.watch_hover(cell)
    sc.effect(() => {
      if hovered() && anchor.get() is Some(_) && spec.allows(date) {
        cursor.set_if_changed(date) |> ignore
      }
    })
  }
  let allowed = sc.memo(() => spec.allows(date))
  let usable = () => allowed.get() && (spec.enabled)()
  let is_today = () => (spec.today)() == Some(date)
  let style = (p : Palette) => {
    p.control_style(
      match (spec.mark)(date) {
        Plain => Ghost
        Picked => Solid
        Between => Soft
      },
      disabled=!usable(),
    )
  }
  let ink = (p : Palette) => {
    let base = style(p).foreground
    if usable() && is_today() && (spec.mark)(date) is Plain {
      p.accent
    } else if usable() && (spec.mark)(date) is Between {
      p.text_primary
    } else {
      base
    }
  }
  cell.bind_paint(() => {
    let p = self.palette.get()
    let base = style(p).paint(self.metrics.get().radius(Sm))
    Some(
      if (spec.enabled)() && date == cursor.get() {
        { ..base, border_color: p.focus_ring, }
      } else {
        base
      },
    )
  })
  cell.bind_style_deltas(() => style(self.palette.get()).deltas(0.0))
  cell.bind_control_flags(() => control_flags(usable(), 0U, focusable=false))
  let number = self.add_text(
    sc,
    cell,
    0UL,
    () => date.day.to_string(),
    size=m => m.font_size_pt,
    color=ink,
  )
  self.driver.set_ax_hidden(number, true) |> ignore
  @signal.show_in(sc, cell, is_today, s => {
    // The margins add up to minus its height, so the number stays where it is on other days.
    let dot = self.new_box(s, 0UL, layout={
      ..@engine.LayoutStyle::default()
      .with_w(Pt(today_mark_pt))
      .with_h(Pt(today_mark_pt)),
      flex_shrink: 0.0,
      margin_t: -0.5,
      margin_b: 0.5 - today_mark_pt,
    })
    dot.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: ink(self.palette.get()),
        radius: @nb.Corners::all(today_mark_pt / 2.0),
      })
    })
    dot
  })
  if spec.day is Some(extra) {
    let slot = self.add_box(sc, cell, 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      margin_t: 2.0,
    })
    self.driver.set_ax_hidden(slot, true) |> ignore
    (extra.draw)(sc, slot, date, () => ink(self.palette.get()))
  }
  sc.effect(() => {
    let formatted = self.short_date(date)
    let base = if is_today() {
      self.word(Today(formatted), "\{formatted}, today")
    } else {
      formatted
    }
    let note = match spec.day {
      Some(extra) => (extra.label)(date)
      None => ""
    }
    let name = if note.is_empty() { base } else { "\{base}, \{note}" }
    self.driver.set_ax_label(cell, name) |> ignore
    self.driver.set_ax_role(
      cell,
      Some(
        CalendarDay(
          !((spec.mark)(date) is Plain),
          cursor.get() == date,
          position(),
          is_today(),
        ),
      ),
    )
    |> ignore
  })
  self.driver.on_action(cell, () => pick(date)) |> ignore
}

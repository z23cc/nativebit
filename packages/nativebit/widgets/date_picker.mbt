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
/// Monday is column zero. 0001-01-01 was a Monday.
fn CalendarDate::first_column(self : CalendarDate) -> Int32 {
  let y = self.year - 1
  let mut days = 365 * y + y / 4 - y / 100 + y / 400
  for month in 1..<self.month {
    days += month_days(self.year, month)
  }
  days % 7
}

///|
/// A controlled, single-date picker. Returns the trigger. The inclusive bounds apply
/// to picks. Opening starts at the selected date, clamped to the range. An inverted
/// range or a root without layers disables the control.
///
/// Arrows move by day or week, Page Up/Down by month. Return or Space confirms.
/// Escape and outside presses discard navigation. Focus returns to the trigger.
pub fn Ui::date_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> CalendarDate,
  on_pick : (CalendarDate) -> Unit,
  min~ : CalendarDate = { year: 1, month: 1, day: 1, },
  max~ : CalendarDate = { year: 9999, month: 12, day: 31, },
  enabled~ : () -> Bool = always,
  width~ : Float = 230.0,
) -> @signal.NodeHandle {
  let trigger = self.add_box(sc, parent, key)
  let open = sc.signal(false)
  let close = () => open.set(false)
  let pick = (date : CalendarDate) => {
    guard open.peek() && enabled() && date >= min && date <= max else { return }
    close()
    self.driver.push_app_input(sc, () => {
      self.driver.focus_id(trigger.id()) |> ignore
      on_pick(date)
    })
    |> ignore
  }
  let layered = self.driver.show_layer(
    sc,
    () => open.get() && enabled(),
    @signal.LayerSpec::new(
      part_key(trigger.key(), 0x44415445504F50UL),
      topmost=true,
      autofocus=true,
      restore_focus=true,
      dismiss_on_outside=true,
      anchor_key=trigger.key(),
      placement=BottomStart,
    ),
    (s, mount) => {
      self.date_popup(
        s, mount, trigger, label, selected, pick, min, max, width, close,
      )
    },
    on_dismiss=_ => close(),
  )
  let available = () => layered && min <= max && enabled()
  let expand = (want : Bool) => open.set(want && available())
  sc.effect(() => if !available() && open.get() { close() })
  trigger.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(width))
      .with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      border_width: 1.0,
      pad_l: m.space(Md),
      pad_r: m.space(Md),
    }
  })
  let style = () => self.palette.get().input_style(disabled=!available())
  trigger.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  trigger.bind_style_deltas(() => style().deltas(2.0))
  trigger.bind_control_flags(() => control_flags(available(), 0U))
  let value = sc.memo(() => selected().iso())
  let text = self.add_text(
    sc,
    trigger,
    0UL,
    () => value.get(),
    size=m => m.font_size_pt,
    color=p => if available() { p.text_primary } else { p.text_disabled },
    layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1.0,
      flex_shrink: 1.0,
      overflow: Clip,
    },
  )
  let arrow = self.add_text(
    sc,
    trigger,
    0UL,
    () => if open.get() { "▴" } else { "▾" },
    size=m => m.label_size_pt,
    color=p => if available() { p.text_muted } else { p.text_disabled },
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  self.driver.set_ax_hidden(arrow, true) |> ignore
  self.driver.set_ax_label(trigger, label) |> ignore
  sc.effect(() => {
    self.driver.set_ax_role(trigger, Some(ComboBox(open.get()))) |> ignore
    self.driver.set_ax_value(trigger, value.get()) |> ignore
  })
  self.driver.on_ax_expand(trigger, expand) |> ignore
  self.driver.on_action(trigger, () => expand(!open.peek()), keys=() => {
    [@engine.vk_return, @engine.vk_keypad_enter, @engine.vk_down, @engine.vk_up].map(key => {
        (@engine.chord_key(0U, key), () => expand(true))
      },
    )
  })
  |> ignore
  trigger
}

///|
fn Ui::date_popup(
  self : Ui,
  sc : @signal.Scope,
  mount : @signal.NodeHandle,
  trigger : @signal.NodeHandle,
  label : String,
  selected : () -> CalendarDate,
  pick : (CalendarDate) -> Unit,
  min : CalendarDate,
  max : CalendarDate,
  width : Float,
  close : () -> Unit,
) -> Unit {
  let clamp = (d : CalendarDate) => {
    if d < min {
      min
    } else if d > max {
      max
    } else {
      d
    }
  }
  let cursor = sc.signal(clamp(selected()))
  let page = (delta : Int32) => cursor.set(clamp(cursor.peek().page(delta)))
  let step = (delta : Int32) => cursor.set(clamp(cursor.peek().step(delta)))
  let confirm = () => pick(cursor.peek())
  mount.write_layout({ ..@engine.LayoutStyle::default(), direction: Row, })
  |> ignore
  let panel = self.add_box(sc, mount, 0UL)
  panel.bind_layout(() => {
    let pad = self.metrics.get().padding_pt
    {
      ..@engine.LayoutStyle::default().with_w(Pt(width.max(224.0))),
      direction: Column,
      border_width: 1.0,
      flex_shrink: 1.0,
      pad_l: pad,
      pad_r: pad,
      pad_t: pad,
      pad_b: pad,
    }
  })
  panel.bind_paint(() => Some(self.overlay_paint(72, 12.0, 4.0)))
  panel.bind_focus_scope(() => @engine.scope_trap)
  self.driver.on_press_outside(panel, () => {
    close()
    true
  })
  |> ignore
  self.driver.set_ax_role(panel, Some(Dialog)) |> ignore
  self.driver.set_ax_label(panel, label) |> ignore
  let header = self.row(sc, panel)
  let pager = (delta : Int32) => {
    let btn = self.button(
      sc,
      header,
      self.next_key(),
      () => if delta < 0 { "‹" } else { "›" },
      () => page(delta),
      enabled=() => {
        let index = cursor.get().month_index()
        if delta < 0 {
          index > min.month_index()
        } else {
          index < max.month_index()
        }
      },
      focusable=false,
      layout=l => { ..l.with_w(Pt(30.0)), pad_l: 0.0, pad_r: 0.0, },
    )
    self.bind_ax_label(sc, btn, () => {
      if delta < 0 {
        "Previous month"
      } else {
        "Next month"
      }
    })
  }
  pager(-1)
  let center = {
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
    direction: Row,
    justify_content: Center,
    align_items: Center,
    flex_grow: 1.0,
  }
  let title = self.add_box(sc, header, 0UL, layout=center)
  self.add_text(
    sc,
    title,
    0UL,
    () => {
      let d = cursor.get()
      date_digits(d.year, 4) + "-" + date_digits(d.month, 2)
    },
    size=m => m.font_size_pt,
    color=p => p.text_primary,
  )
  |> ignore
  pager(1)
  let weekdays = self.row(sc, panel)
  self.driver.set_ax_hidden(weekdays, true) |> ignore
  for name in ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"] {
    let col = self.add_box(sc, weekdays, 0UL, layout=center.with_h(Pt(24.0)))
    self.add_text(sc, col, 0UL, () => name, size=m => m.label_size_pt, color=p => {
      p.text_muted
    })
    |> ignore
  }
  // Keep the keyboard stop stable when a month and its day actions are replaced.
  let grid = self.column(sc, panel)
  grid.bind_control_flags(() => @engine.ctrl_focusable)
  self.driver.set_ax_role(grid, Some(ListBox)) |> ignore
  self.driver.set_ax_owner(grid, Some(trigger)) |> ignore
  self.driver.set_ax_label(grid, label) |> ignore
  self.driver.on_keys(
    grid,
    () => {
      [
        (@engine.chord_key(0U, @engine.vk_left), () => step(-1)),
        (@engine.chord_key(0U, @engine.vk_right), () => step(1)),
        (@engine.chord_key(0U, @engine.vk_up), () => step(-7)),
        (@engine.chord_key(0U, @engine.vk_down), () => step(7)),
        (@engine.chord_key(0U, @engine.vk_page_up), () => page(-1)),
        (@engine.chord_key(0U, @engine.vk_page_down), () => page(1)),
        (return_chord(), confirm),
        (@engine.chord_key(0U, @engine.vk_keypad_enter), confirm),
        (@engine.chord_key(0U, @engine.vk_space), confirm),
      ]
    },
    repeat=chord => {
      chord != return_chord() &&
      chord != @engine.chord_key(0U, @engine.vk_keypad_enter) &&
      chord != @engine.chord_key(0U, @engine.vk_space)
    },
  )
  |> ignore
  @signal.for_each_in(
    sc,
    grid,
    () => [cursor.get().month_index().to_uint64()],
    (s, _) => {
      let month = cursor.peek()
      let first = month.first_column()
      let last = month_days(month.year, month.month)
      let body = self.new_box(s, 0UL, layout={
        ..@engine.LayoutStyle::default(),
        direction: Column,
      })
      for week in 0..<6 {
        let row = self.row(s, body)
        row.bind_layout(() => {
          ..@engine.LayoutStyle::default().with_h(
            Pt(Float::from_double(self.metrics.get().row_h_pt)),
          ),
          direction: Row,
        })
        for col in 0..<7 {
          let day = week * 7 + col - first + 1
          let cell = self.add_box(s, row, 0UL, layout={
            ..center,
            border_width: 1.0,
          })
          if day < 1 || day > last {
            continue
          }
          let date = { ..month, day, }
          let allowed = date >= min && date <= max
          let style = (p : Palette) => {
            p.control_style(
              if selected() == date {
                Solid
              } else {
                Ghost
              },
              disabled=!allowed,
            )
          }
          cell.bind_paint(() => {
            let p = self.palette.get()
            let base = style(p).paint(self.metrics.get().radius(Sm))
            Some(
              if date == cursor.get() {
                { ..base, border_color: p.focus_ring, }
              } else {
                base
              },
            )
          })
          cell.bind_style_deltas(() => style(self.palette.get()).deltas(0.0))
          cell.bind_control_flags(() => {
            control_flags(allowed, 0U, focusable=false)
          })
          let number = self.add_text(
            s,
            cell,
            0UL,
            () => day.to_string(),
            size=m => m.font_size_pt,
            color=p => style(p).foreground,
          )
          self.driver.set_ax_hidden(number, true) |> ignore
          self.driver.set_ax_label(cell, date.iso()) |> ignore
          s.effect(() => {
            self.driver.set_ax_role(
              cell,
              Some(ListOption(selected() == date, cursor.get() == date)),
            )
            |> ignore
          })
          if allowed {
            self.driver.on_action(cell, () => pick(date)) |> ignore
          }
        }
      }
      body
    },
  )
}

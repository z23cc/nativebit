///|
/// A controlled, single-date picker. Returns the trigger. The inclusive bounds apply
/// to picks. Opening starts at the selected date, clamped to the range. An inverted
/// range or a root without layers disables the control. `selectable`, `week_start` and
/// `today` are those of `Ui::calendar`, which the popup shows.
/// With `empty` true the picker does not read `selected`. Supply `on_clear` for a Clear button.
///
/// Arrows move by day or week, Page Up/Down by month, with Shift by year. Return or
/// Space confirms. Escape and outside presses discard navigation. Focus returns to the
/// trigger.
pub fn Ui::date_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> CalendarDate,
  on_pick : (CalendarDate) -> Unit,
  min~ : CalendarDate = first_date,
  max~ : CalendarDate = last_date,
  selectable~ : (CalendarDate) -> Bool = every_date,
  week_start? : WeekStart,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  presets~ : Array[(String, CalendarDate)] = [],
  empty~ : () -> Bool = () => false,
  on_clear? : () -> Unit,
  open~ : @signal.Signal[Bool] = sc.signal(false),
  width~ : Float = 230,
  day? : CalendarDay,
) -> @signal.NodeHandle {
  let read = () => if empty() { None } else { Some(selected()) }
  self.date_shell(
    sc,
    parent,
    key,
    label,
    read,
    v => {
      match v {
        Some(date) => on_pick(date)
        None => if on_clear is Some(clear) { clear() }
      }
    },
    d => self.short_date(d),
    () => min <= max && enabled(),
    open,
    width,
    224,
    on_clear is Some(_),
    presets,
    d => d >= min && d <= max && selectable(d),
    (s, p, k, commit) => {
      self.calendar(
        s,
        p,
        k,
        label,
        read,
        d => commit(Some(d)),
        min~,
        max~,
        selectable~,
        week_start?,
        today~,
        enabled~,
        width=width.max(224),
        day?,
      )
    },
  )
}

///|
/// A second endpoint commits the ordered range. Escape abandons the pending start.
/// Presets must satisfy the same bounds and selectable days as manual selection.
pub fn Ui::date_range_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> DateRange?,
  on_pick : (DateRange?) -> Unit,
  presets~ : Array[(String, DateRange)] = [],
  min~ : CalendarDate = first_date,
  max~ : CalendarDate = last_date,
  selectable~ : (CalendarDate) -> Bool = every_date,
  week_start? : WeekStart,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  open~ : @signal.Signal[Bool] = sc.signal(false),
  width~ : Float = 260,
  day? : CalendarDay,
) -> @signal.NodeHandle {
  let valid = (r : DateRange) => {
    r.start >= min &&
    r.end <= max &&
    range_pick(Some(r.start), r.end, selectable).1 is Some(_)
  }
  self.date_shell(
    sc,
    parent,
    key,
    label,
    selected,
    on_pick,
    r => self.short_date(r.start) + " – " + self.short_date(r.end),
    () => min <= max && enabled(),
    open,
    width,
    520,
    true,
    presets,
    valid,
    (s, p, k, commit) => {
      self.range_view(
        s,
        p,
        k,
        label,
        selected,
        r => commit(Some(r)),
        min~,
        max~,
        selectable~,
        week_start?,
        today~,
        enabled~,
        months=2,
        day?,
        popup=true,
      )
    },
  )
}

///|
/// Local civil time, without an offset or a time zone.
#derive(Eq, Compare)
pub(all) struct CalendarDateTime {
  date : CalendarDate
  time : TimeOfDay
}

///|
pub fn CalendarDateTime::iso(self : CalendarDateTime) -> String {
  self.date.iso() + "T" + self.time.iso()
}

///|
/// Apply commits the local date and time together. Only boundary days constrain the clock.
pub fn Ui::date_time_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> CalendarDateTime?,
  on_pick : (CalendarDateTime?) -> Unit,
  min~ : CalendarDateTime = {
    date: first_date,
    time: { hour: 0, minute: 0, second: 0, },
  },
  max~ : CalendarDateTime = {
    date: last_date,
    time: { hour: 23, minute: 59, second: 59, },
  },
  seconds~ : Bool = false,
  hour12? : Bool,
  selectable~ : (CalendarDate) -> Bool = every_date,
  week_start? : WeekStart,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  open~ : @signal.Signal[Bool] = sc.signal(false),
  width~ : Float = 230.0,
) -> @signal.NodeHandle {
  self.date_shell(
    sc,
    parent,
    key,
    label,
    selected,
    on_pick,
    v => {
      if self.locale_now() is Some(l) {
        return l.date(v.date) + " " + l.time(v.time, seconds~, hour12?)
      }
      let hour12 = hour12.unwrap_or(false)
      let spec : TimeSpec = { hour12, min: min.time, max: max.time, }
      let part = segment => spec.segment_text(self, v.time, segment)
      let clock = v.time.label_hour(hour12) + ":" + part(Minute)
      let suffix = if seconds { ":" + part(Second) } else { "" }
      let period = if hour12 { " " + part(Period) } else { "" }
      v.date.iso() + " " + clock + suffix + period
    },
    () => min <= max && enabled(),
    open,
    width,
    270,
    true,
    [],
    _ => true,
    (s, p, k, commit) => {
      let initial = selected().unwrap_or({
        date: today().unwrap_or(min.date),
        time: min.time,
      })
      let draft = s.signal(initial.clamp(min~, max~))
      let grid = self.calendar(
        s,
        p,
        k,
        label,
        () => Some(draft.get().date),
        date => {
          draft.set(
            ({ ..draft.peek(), date, } : CalendarDateTime).clamp(min~, max~),
          )
        },
        min=min.date,
        max=max.date,
        selectable~,
        today~,
        week_start?,
        enabled~,
        width=270,
      )
      @signal.for_each_in(
        s,
        p,
        () => {
          [
            (draft.get().date.month_index() * 32 + draft.get().date.day).to_uint64(),
          ]
        },
        (child, _) => {
          let row = self.new_box(child, 0UL, layout={
            ..@engine.LayoutStyle::default(),
            direction: Row,
          })
          let day = draft.peek().date
          self.live_time_field(
            child,
            row,
            part_key(k, 0x54494D45UL),
            () => self.word(Time, "Time"),
            () => draft.get().time,
            time => draft.set({ ..draft.peek(), time, }),
            seconds~,
            hour12?,
            enabled~,
            show_label=false,
            min?=if day == min.date { Some(min.time) } else { None },
            max?=if day == max.date { Some(max.time) } else { None },
          )
          |> ignore
          row
        },
      )
      self.button(
        s,
        p,
        self.next_key(),
        () => self.word(Apply, "Apply"),
        () => commit(Some(draft.peek())),
        enabled=() => selectable(draft.get().date),
        primary=true,
      )
      |> ignore
      grid
    },
  )
}

///|
fn[T : Eq] Ui::date_shell(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  selected : () -> T?,
  on_pick : (T?) -> Unit,
  format : (T) -> String,
  enabled : () -> Bool,
  open : @signal.Signal[Bool],
  width : Float,
  minimum : Float,
  clearable : Bool,
  presets : Array[(String, T)],
  valid : (T) -> Bool,
  build : (@signal.Scope, @signal.NodeHandle, UInt64, (T?) -> Unit) -> @signal.NodeHandle,
) -> @signal.NodeHandle {
  let width = if width.is_finite() && width > 0 { width } else { 230 }
  let trigger = self.add_box(sc, parent, key)
  let close = () => open.set(false)
  let pick = (date : T?) => {
    guard open.peek() && enabled() else { return }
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
      let panel = self.date_popup(s, mount, label, width.max(minimum), close)
      if !presets.is_empty() {
        let actions = self.add_box(s, panel, 0UL, layout={
          ..@engine.LayoutStyle::default(),
          direction: Row,
          flex_wrap: true,
          gap: 4,
        })
        for (name, v) in presets {
          self.toggle(
            s,
            actions,
            self.next_key(),
            name,
            () => selected() == Some(v),
            () => if valid(v) { pick(Some(v)) },
            enabled=() => valid(v),
          )
          |> ignore
        }
      }
      let grid = build(s, panel, part_key(key, 0x444154454C495354UL), pick)
      self.driver.set_ax_owner(grid, Some(trigger)) |> ignore
      if clearable {
        self.button(
          s,
          panel,
          self.next_key(),
          () => self.word(Clear, "Clear"),
          () => pick(None),
          enabled=() => selected() is Some(_),
        )
        |> ignore
      }
    },
    on_dismiss=_ => close(),
  )
  let available = () => layered && enabled()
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
  let value = sc.memo(() => {
    selected()
    .map(format)
    .unwrap_or_else(() => self.word(SelectDate, "Select date"))
  })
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
  label : String,
  width : Float,
  close : () -> Unit,
) -> @signal.NodeHandle {
  mount.write_layout({ ..@engine.LayoutStyle::default(), direction: Row, })
  |> ignore
  let panel = self.add_box(sc, mount, 0UL)
  panel.bind_layout(() => {
    let pad = self.metrics.get().padding_pt
    {
      ..@engine.LayoutStyle::default().with_w(
        Pt(width.min((self.driver.watch_viewport().0 - 16).max(1))),
      ),
      direction: Column,
      gap: 4,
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
  panel
}

///|
fn CalendarDateTime::clamp(
  self : CalendarDateTime,
  min~ : CalendarDateTime,
  max~ : CalendarDateTime,
) -> CalendarDateTime {
  if self < min {
    min
  } else if self > max {
    max
  } else {
    self
  }
}

///|
fn Ui::short_date(self : Ui, d : CalendarDate) -> String {
  self.locale_now().map(l => l.date(d)).unwrap_or_else(() => d.iso())
}

///|
pub fn Ui::date_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  value : () -> CalendarDate,
  on_change : (CalendarDate) -> Unit,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let (buffer, draft, refused, reset) = self.formatted_draft(sc, _ => {
    self.short_date(value())
  })
  let parse = () => {
    draft.val
    .unwrap_or_else(() => Locale::new("en-CA"))
    .parse_date(buffer.text())
  }
  let commit = () => {
    if buffer.is_dirty() && !buffer.is_composing() {
      guard parse() is Some(date) else {
        refused.set(true)
        return
      }
      if value() != date {
        on_change(date)
      }
      reset()
    }
  }
  let error = () => {
    buffer.display() |> ignore
    if refused.get() && parse() is None {
      self.word(InvalidDate, "Enter a valid date")
    } else {
      ""
    }
  }
  let submit = _ => commit()
  let field = self.text_input(
    sc,
    parent,
    key,
    buffer,
    label~,
    error~,
    enabled~,
    on_submit=submit,
  )
  self.on_leave(sc, field, enabled, commit)
  field
}

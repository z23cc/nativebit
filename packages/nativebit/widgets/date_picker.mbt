///|
/// A controlled, single-date picker. Returns the trigger. The inclusive bounds apply
/// to picks. Opening starts at the selected date, clamped to the range. An inverted
/// range or a root without layers disables the control. `selectable`, `week_start` and
/// `today` are those of `Ui::calendar`, which the popup shows.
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
  week_start~ : WeekStart = Monday,
  today~ : () -> CalendarDate? = no_date,
  enabled~ : () -> Bool = always,
  width~ : Float = 230.0,
) -> @signal.NodeHandle {
  let trigger = self.add_box(sc, parent, key)
  let open = sc.signal(false)
  let close = () => open.set(false)
  let pick = (date : CalendarDate) => {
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
      let spec : CalendarSpec = {
        label,
        cursor: s.signal(selected()),
        mark: date => if selected() == date { Picked } else { Plain },
        pick,
        min,
        max,
        selectable,
        week_start,
        today,
        enabled,
      }
      spec.cursor.set(spec.clamp(spec.cursor.peek()))
      self.date_popup(s, mount, trigger, spec, width, close)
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
  spec : CalendarSpec,
  width : Float,
  close : () -> Unit,
) -> Unit {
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
  self.driver.set_ax_label(panel, spec.label) |> ignore
  let grid = self.calendar_month(
    sc,
    panel,
    part_key(trigger.key(), 0x444154454C495354UL),
    spec,
  )
  self.driver.set_ax_owner(grid, Some(trigger)) |> ignore
}

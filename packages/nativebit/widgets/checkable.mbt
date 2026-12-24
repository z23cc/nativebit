///|
let indicator_pt : Float = 16.0

///|
let switch_track_w_pt : Float = 36.0

///|
let switch_track_h_pt : Float = 20.0

///|
let switch_knob_pt : Float = 14.0

///|
/// One choice of a radio group, segmented control or tabs. `key` must be non-zero and unique
/// in the window: it also keys the item.
#derive(Eq, Debug)
pub struct Choice {
  key : UInt64
  label : String
  disabled : Bool
}

///|
pub fn Choice::new(
  key : UInt64,
  label : String,
  disabled~ : Bool = false,
) -> Choice {
  { key, label, disabled, }
}

///|
/// The shared row: stretches to its parent, `control_h` tall, hit-tested as a whole.
fn Ui::check_row(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  enabled : () -> Bool,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      gap: m.padding_pt,
      pad_l: m.padding_pt,
      pad_r: m.padding_pt,
    }
  })
  let style = () => self.palette.get().control_style(Ghost, disabled=!enabled())
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(0.0))
  node
}

///|
fn Ui::check_label(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  enabled : () -> Bool,
  grow~ : Bool = false,
  solid~ : () -> Bool = () => false,
) -> @signal.NodeHandle {
  let node = self.add_text(
    sc,
    parent,
    key,
    label,
    size=m => m.font_size_pt,
    color=p => {
      if solid() {
        p.control_style(Solid, disabled=!enabled()).foreground
      } else if enabled() {
        p.text_primary
      } else {
        p.text_disabled
      }
    },
    layout={
      ..@engine.LayoutStyle::default(),
      flex_shrink: 1.0,
      flex_grow: if grow {
        1.0
      } else {
        0.0
      },
      overflow: Clip,
    },
  )
  self.driver.set_ax_hidden(node, true) |> ignore
  node
}

///|
/// A square (checkbox) or round (radio) indicator with an inner mark while on.
fn Ui::indicator(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  checked : () -> Bool,
  enabled : () -> Bool,
  round : Bool,
  mixed~ : () -> Bool = () => false,
) -> Unit {
  let size = indicator_pt
  let box = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(size)).with_h(Pt(size)),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_shrink: 0.0,
    border_width: 1.5,
  })
  let mark_size : Float = if round { 8.0 } else { 6.0 }
  let mark = self.add_box(
    sc,
    box,
    part_key(key, 0x4D41524BUL),
    layout=@engine.LayoutStyle::default()
      .with_w(Pt(mark_size))
      .with_h(Pt(mark_size)),
  )
  if !round {
    mark.bind_layout(() => {
      if mixed() {
        @engine.LayoutStyle::default().with_w(Pt(10.0)).with_h(Pt(2.0))
      } else {
        @engine.LayoutStyle::default()
        .with_w(Pt(mark_size))
        .with_h(Pt(mark_size))
      }
    })
  }
  box.bind_paint(() => {
    let p = self.palette.get()
    let checked = checked()
    let disabled = !enabled()
    let on = if disabled { p.text_disabled } else { p.accent }
    let (bg, border) = if !checked {
      (p.bg_input, if disabled { p.border } else { p.text_muted })
    } else if round {
      (p.bg_input, on)
    } else {
      (on, on)
    }
    Some({
      ..@engine.PaintStyle::default(),
      bg,
      border_color: border,
      radius: @nb.Corners::all(if round { size / 2.0 } else { 4.0 }),
    })
  })
  mark.bind_paint(() => {
    let p = self.palette.get()
    let on = if enabled() { p.accent } else { p.text_disabled }
    let color = if !checked() {
      @nb.Color::transparent()
    } else if round {
      on
    } else {
      p.bg_surface
    }
    Some({
      ..@engine.PaintStyle::default(),
      bg: color,
      radius: @nb.Corners::all(if round { mark_size / 2.0 } else { 1.0 }),
    })
  })
}

///|
/// A controlled checkbox: the indicator on the left, the label on the right. `on_toggle` fires
/// on click and Space; Return is left to an ancestor such as a dialog's default action.
pub fn Ui::checkbox(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  checked : () -> Bool,
  on_toggle : () -> Unit,
  mixed~ : () -> Bool = () => false,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  self.live_checkbox(
    sc,
    parent,
    key,
    () => label,
    checked,
    on_toggle,
    mixed~,
    enabled~,
  )
}

///|
fn Ui::live_checkbox(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  checked : () -> Bool,
  on_toggle : () -> Unit,
  mixed~ : () -> Bool = () => false,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let row = self.check_row(sc, parent, key, enabled)
  self.indicator(
    sc,
    row,
    part_key(key, 0x494E4443UL),
    () => mixed() || checked(),
    enabled,
    false,
    mixed~,
  )
  self.check_label(sc, row, part_key(key, 0x4C41424CUL), label, enabled)
  |> ignore
  row.bind_control_flags(() => control_flags(enabled(), 0U))
  self.driver.on_action(row, on_toggle) |> ignore
  self.bind_ax_label(sc, row, label)
  sc.effect(() => {
    self.driver.set_ax_role(
      row,
      Some(if mixed() { MixedCheckBox } else { CheckBox(checked()) }),
    )
    |> ignore
  })
  row
}

///|
/// A controlled switch: the label on the left, the track on the right.
pub fn Ui::toggle_switch(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  on : () -> Bool,
  on_toggle : () -> Unit,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let row = self.check_row(sc, parent, key, enabled)
  self.check_label(
    sc,
    row,
    part_key(key, 0x4C41424CUL),
    () => label,
    enabled,
    grow=true,
  )
  |> ignore
  let track = self.add_box(sc, row, part_key(key, 0x5452414BUL))
  track.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(switch_track_w_pt))
    .with_h(Pt(switch_track_h_pt)),
    direction: Row,
    align_items: Center,
    justify_content: if on() {
      End
    } else {
      Start
    },
    flex_shrink: 0.0,
    border_width: 1.0,
    pad_l: 2.0,
    pad_r: 2.0,
  })
  track.bind_paint(() => {
    let p = self.palette.get()
    let (bg, border) = match (on(), enabled()) {
      (true, true) => (p.accent, p.accent)
      (true, false) => (p.text_disabled, p.text_disabled)
      (false, true) => (p.bg_input, p.text_muted)
      (false, false) => (p.bg_input, p.border)
    }
    Some({
      ..@engine.PaintStyle::default(),
      bg,
      border_color: border,
      radius: @nb.Corners::all(switch_track_h_pt / 2.0),
    })
  })
  let knob = self.add_box(
    sc,
    track,
    part_key(key, 0x4B4E4F42UL),
    layout=@engine.LayoutStyle::default()
      .with_w(Pt(switch_knob_pt))
      .with_h(Pt(switch_knob_pt)),
  )
  knob.bind_paint(() => {
    let p = self.palette.get()
    let color = match (on(), enabled()) {
      (true, true) => p.bg_surface
      (true, false) => p.bg_input
      (false, true) => p.text_muted
      (false, false) => p.text_disabled
    }
    Some({
      ..@engine.PaintStyle::default(),
      bg: color,
      radius: @nb.Corners::all(switch_knob_pt / 2.0),
    })
  })
  row.bind_control_flags(() => control_flags(enabled(), 0U))
  self.driver.on_action(row, on_toggle) |> ignore
  self.driver.set_ax_label(row, label) |> ignore
  sc.effect(() => self.driver.set_ax_role(row, Some(Switch(on()))) |> ignore)
  row
}

///|
/// A radio group on a roving focus group in both axes: Tab enters on the selected choice and the
/// arrows move focus and select. `direction` and `gap` lay the choices out. Re-selecting the
/// selected choice fires `on_select` again.
pub fn Ui::radio_group(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  choices : Array[Choice],
  selected : () -> UInt64,
  on_select : (UInt64) -> Unit,
  enabled~ : () -> Bool = always,
  direction~ : @engine.FlexDirection = Column,
  gap~ : Float = 0.0,
) -> @signal.NodeHandle {
  let group = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction,
    gap,
  })
  self.bind_choices(
    sc,
    group,
    () => label,
    choices,
    selected,
    on_select,
    enabled,
    (choice, item_on, is_selected) => {
      let row = self.check_row(sc, group, choice.key, item_on)
      self.indicator(
        sc,
        row,
        part_key(choice.key, 0x494E4443UL),
        is_selected,
        item_on,
        true,
      )
      self.check_label(
        sc,
        row,
        part_key(choice.key, 0x4C41424CUL),
        () => choice.label,
        item_on,
      )
      |> ignore
      row
    },
  )
}

///|
/// A horizontal single-choice group. Each segment gets an equal share of the
/// available width. Supply short labels and stable non-zero keys as for radio_group.
pub fn Ui::segmented_control(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  choices : Array[Choice],
  selected : () -> UInt64,
  on_select : (UInt64) -> Unit,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let group = self.add_box(sc, parent, key)
  group.bind_layout(() => {
    let m = self.metrics.get()
    let inset = m.track_inset()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h() + 2.0 * inset)),
      direction: Row,
      flex_shrink: 0.0,
      gap: m.space(Xs) * 0.5,
      pad_l: inset,
      pad_r: inset,
      pad_t: inset,
      pad_b: inset,
    }
  })
  group.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().bg_input,
      radius: @nb.Corners::all(
        self.metrics.get().radius(Md) + self.metrics.get().track_inset(),
      ),
    })
  })
  self.bind_choices(
    sc,
    group,
    () => label,
    choices,
    selected,
    on_select,
    enabled,
    (choice, item_on, is_selected) => {
      let row = self.add_box(sc, group, choice.key, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
        direction: Row,
        align_items: Center,
        justify_content: Center,
        flex_grow: 1.0,
      })
      let style = () => {
        self.palette
        .get()
        .control_style(
          if is_selected() {
            Solid
          } else {
            Ghost
          },
          disabled=!item_on(),
        )
      }
      row.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
      row.bind_style_deltas(() => style().deltas(0.0))
      self.check_label(
        sc,
        row,
        part_key(choice.key, 0x4C41424CUL),
        () => choice.label,
        item_on,
        solid=is_selected,
      )
      |> ignore
      row
    },
  )
}

///|
fn Ui::bind_choices(
  self : Ui,
  sc : @signal.Scope,
  group : @signal.NodeHandle,
  label : () -> String,
  name~ : (Choice) -> String = c => c.label,
  choices : Array[Choice],
  selected : () -> UInt64,
  on_select : (UInt64) -> Unit,
  enabled : () -> Bool,
  build : (Choice, () -> Bool, () -> Bool) -> @signal.NodeHandle,
) -> @signal.NodeHandle {
  self.scene().set_focus_group(group.id(), @engine.focus_group_roving_both)
  |> ignore
  group.bind_control_flags(() => {
    if enabled() {
      0U
    } else {
      @engine.ctrl_disabled
    }
  })
  self.driver.set_ax_role(group, Some(RadioGroup)) |> ignore
  self.bind_ax_label(sc, group, label)
  for choice in choices {
    let item_on = () => enabled() && !choice.disabled
    let is_selected = () => selected() == choice.key
    let row = build(choice, item_on, is_selected)
    row.bind_control_flags(() => {
      control_flags(
        item_on(),
        if is_selected() {
          @engine.ctrl_roving_choice | @engine.ctrl_roving_selected
        } else {
          @engine.ctrl_roving_choice
        },
      )
    })
    self.driver.on_action(row, () => on_select(choice.key)) |> ignore
    self.bind_ax_label(sc, row, () => name(choice))
    sc.effect(() => {
      self.driver.set_ax_role(row, Some(RadioButton(is_selected()))) |> ignore
    })
  }
  group
}

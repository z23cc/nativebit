///|
fn return_chord() -> UInt32 {
  @engine.chord_key(0U, @engine.vk_return)
}

///|
/// A push button. Pointer, Space and Return fire `on_press`; Return is bound on the button
/// itself so a focused button takes it before an ancestor's default action. `primary` fills with
/// the accent; `variant` picks another surface and `tone` its colour, `Solid` with `Danger` for a
/// destructive action say. A disabled button draws as one and is not focusable, clickable or in
/// the Tab order. Set focusable=false for a mouse-only auxiliary window.
pub fn Ui::button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  on_press : () -> Unit,
  enabled~ : () -> Bool = always,
  primary~ : Bool = false,
  focusable~ : Bool = true,
  variant~ : ControlVariant = if primary { Solid } else { Outline },
  tone~ : Tone = Accent,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  self.button_body(
    sc, parent, key, label, label, on_press, enabled, focusable, variant, tone, layout,
  )
}

///|
fn Ui::button_body(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  ax_label : () -> String,
  on_press : () -> Unit,
  enabled : () -> Bool,
  focusable : Bool,
  variant : ControlVariant,
  tone : Tone,
  layout : (@engine.LayoutStyle) -> @engine.LayoutStyle,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  // A surface without a border fills the control's whole size.
  let border : Float = if variant is (Ghost | Soft) { 0.0 } else { 1.0 }
  node.bind_layout(() => {
    let m = self.metrics.get()
    layout({
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: border,
      pad_l: m.space(Md) + 1.0 - border,
      pad_r: m.space(Md) + 1.0 - border,
    })
  })
  let style = () => {
    self.palette.get().control_style(variant, disabled=!enabled(), tone~)
  }
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(2.0))
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable~))
  let text = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    label,
    size=m => m.font_size_pt,
    color=p => p.control_style(variant, disabled=!enabled(), tone~).foreground,
  )
  self.driver.on_action(node, on_press, keys=() => [(return_chord(), on_press)])
  |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.driver.set_ax_hidden(text, true) |> ignore
  self.bind_ax_label(sc, node, ax_label)
  node
}

///|
/// Keeps focus and the label's width while busy. The accessible name includes
/// busy_text because NBAX has no separate busy state.
pub fn Ui::busy_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  busy : () -> Bool,
  on_press : () -> Unit,
  enabled~ : () -> Bool = always,
  primary~ : Bool = false,
  focusable~ : Bool = true,
  variant~ : ControlVariant = if primary { Solid } else { Outline },
  tone~ : Tone = Accent,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
  busy_text? : String,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let node = self.button_body(
    sc,
    parent,
    key,
    label,
    () => {
      let name = label()
      if !busy() {
        name
      } else if busy_text is Some(text) {
        "\{name}, \{text}"
      } else {
        self.word(Busy(name), "\{name}, Busy")
      }
    },
    () => if enabled() && !busy() { on_press() },
    enabled,
    focusable,
    variant,
    tone,
    base => {
      let box = layout({ ..base, gap: 6, })
      // Reserve the spinner and gap equally on both sides while idle.
      let pad : Float = if busy() { 0 } else { (16 + box.gap) / 2 }
      { ..box, pad_l: box.pad_l + pad, pad_r: box.pad_r + pad, }
    },
  )
  @signal.show_in(sc, node, busy, s => {
    self.new_spinner(s, part_key(key, 0x5350494EUL), 16, "", motion, colors=p => {
      let style = p.control_style(variant, disabled=!enabled(), tone~)
      let fg = style.foreground
      (fg, mix_color(style.background.unwrap_or(p.bg_elevated), fg, 100))
    })
  })
  node
}

///|
/// Live state of a `Ui::custom_button`, passed to its content builder so colours and graphics
/// update reactively without remounting the content.
pub struct ButtonState {
  foreground : () -> @nb.Color
  enabled : () -> Bool
  hovered : () -> Bool
  pressed : () -> Bool
  focused : () -> Bool
}

///|
/// A push button whose content is drawn by the app, with every state, keyboard shortcut, surface
/// variant and tone of `Ui::button`. `label` is required for the screen reader; the drawn content
/// is hidden from AX so assistive technology reads only `label`. `build` runs once and receives
/// `ButtonState` functions for foreground colour, enabled, hovered, pressed and focused states.
pub fn Ui::custom_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  on_press : () -> Unit,
  build : (@signal.Scope, @signal.NodeHandle, ButtonState) -> Unit,
  enabled~ : () -> Bool = always,
  primary~ : Bool = false,
  focusable~ : Bool = true,
  variant~ : ControlVariant = if primary { Solid } else { Outline },
  tone~ : Tone = Accent,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  let border : Float = if variant is (Ghost | Soft) { 0.0 } else { 1.0 }
  node.bind_layout(() => {
    let m = self.metrics.get()
    layout({
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: border,
      pad_l: m.space(Md) + 1.0 - border,
      pad_r: m.space(Md) + 1.0 - border,
    })
  })
  let style = () => {
    self.palette.get().control_style(variant, disabled=!enabled(), tone~)
  }
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(2.0))
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable~))
  let hovered = self.driver.watch_hover(node)
  let focused = self.driver.watch_focus(node)
  let pressed = sc.signal(false)
  self.driver.on_drag(node, event => {
    match event.phase {
      Down => pressed.set_if_changed(enabled()) |> ignore
      Move => pressed.set_if_changed(enabled() && drag_inside(event)) |> ignore
      Up | Cancel => pressed.set_if_changed(false) |> ignore
    }
  })
  |> ignore
  sc.effect(() => if !enabled() { pressed.set_if_changed(false) |> ignore })
  let content = self.add_box(sc, node, part_key(key, 0x434F4E54UL))
  content.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    gap: self.metrics.get().space(Xs),
  })
  self.driver.set_ax_hidden(content, true) |> ignore
  build(sc, content, {
    foreground: () => style().foreground,
    enabled,
    hovered: () => enabled() && hovered(),
    pressed: () => enabled() && pressed.get(),
    focused: () => enabled() && focused(),
  })
  self.driver.on_action(node, on_press, keys=() => [(return_chord(), on_press)])
  |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, label)
  node
}

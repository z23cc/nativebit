///|
fn return_chord() -> UInt32 {
  @engine.chord_key(0U, @engine.vk_return)
}

///|
/// A push button. Pointer, Space and Return fire `on_press`; Return is bound on the button
/// itself so a focused button takes it before an ancestor's default action. `primary` fills with
/// the accent. A disabled button draws as one and is not focusable, clickable or in the Tab order.
/// Set focusable=false for a mouse-only auxiliary window.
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
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    layout({
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: 1.0,
      pad_l: m.space(Md),
      pad_r: m.space(Md),
    })
  })
  let variant = if primary { Solid } else { Outline }
  let style = () => {
    self.palette.get().control_style(variant, disabled=!enabled())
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
    color=p => p.control_style(variant, disabled=!enabled()).foreground,
  )
  self.driver.on_action(node, on_press, keys=() => [(return_chord(), on_press)])
  |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.driver.set_ax_hidden(text, true) |> ignore
  self.bind_ax_label(sc, node, label)
  node
}

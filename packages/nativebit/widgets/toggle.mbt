///|
/// A button that stays on or off: bold in a text toolbar, a starred item, a view option.
/// Pointer, Space and Return fire `on_toggle`. `text` is what it shows, `label` what it is called;
/// a short glyph can stand for the label. AX publishes the pressed state. Set focusable=false to
/// leave the focus where it is when it is pressed.
pub fn Ui::toggle(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  pressed : () -> Bool,
  on_toggle : () -> Unit,
  text~ : String = label,
  enabled~ : () -> Bool = always,
  focusable~ : Bool = true,
) -> @signal.NodeHandle {
  self.live_toggle(
    sc,
    parent,
    key,
    () => label,
    pressed,
    on_toggle,
    text=() => text,
    enabled~,
    focusable~,
  )
}

///|
fn Ui::live_toggle(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  pressed : () -> Bool,
  on_toggle : () -> Unit,
  text~ : () -> String = label,
  enabled~ : () -> Bool = always,
  focusable~ : Bool = true,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(m.control_h()))
      .with_min_w(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      pad_l: m.space(Sm),
      pad_r: m.space(Sm),
    }
  })
  let style = () => {
    self.palette
    .get()
    .control_style(if pressed() { Soft } else { Ghost }, disabled=!enabled())
  }
  node.bind_paint(() => Some(style().paint(self.metrics.get().radius(Md))))
  node.bind_style_deltas(() => style().deltas(0.0))
  node.bind_control_flags(() => control_flags(enabled(), 0U, focusable~))
  let face = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    text,
    size=m => m.font_size_pt,
    color=p => {
      p.control_style(if pressed() { Soft } else { Ghost }, disabled=!enabled()).foreground
    },
  )
  self.driver.set_ax_hidden(face, true) |> ignore
  self.driver.on_action(node, on_toggle, keys=() => {
    [(return_chord(), on_toggle)]
  })
  |> ignore
  self.bind_ax_label(sc, node, label)
  sc.effect(() => {
    self.driver.set_ax_role(node, Some(ToggleButton(pressed()))) |> ignore
  })
  node
}

///|
/// A row of toggles that is one Tab stop: Left and Right move between them without changing any.
/// Each toggle is on or off by itself; for a single choice use `Ui::segmented_control`.
/// `texts`, when given, holds the visible text of each item in order.
pub fn Ui::toggle_group(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  items : Array[Choice],
  pressed : (UInt64) -> Bool,
  on_toggle : (UInt64) -> Unit,
  texts~ : Array[String] = [],
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let group = self.add_box(sc, parent, key)
  group.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_shrink: 0.0,
    gap: self.metrics.get().space(Xs) * 0.5,
  })
  roving_horizontal(group) |> ignore
  self.driver.set_ax_role(group, Some(Group)) |> ignore
  self.driver.set_ax_label(group, label) |> ignore
  for i, item in items {
    self.toggle(
      sc,
      group,
      item.key,
      item.label,
      () => pressed(item.key),
      () => on_toggle(item.key),
      text=texts.get(i).unwrap_or(item.label),
      enabled=() => enabled() && !item.disabled,
    )
    |> ignore
  }
  group
}

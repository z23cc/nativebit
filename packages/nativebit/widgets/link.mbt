///|
/// Underlined text that goes somewhere: a page, a document, a route of the app. Pointer, Space
/// and Return fire `on_open`; where it leads is the caller's business.
/// Embedded links fill a fixed-height row, with the focus ring inside the hit area.
pub fn Ui::link(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  on_open : () -> Unit,
  enabled~ : () -> Bool = always,
  embedded~ : Bool = false,
) -> @signal.NodeHandle {
  // A column stretches its children; the line and the focus ring stay as wide as the text.
  let layout = if embedded {
    @engine.LayoutStyle::default().with_h(Pct(100.0))
  } else {
    @engine.LayoutStyle::default()
  }
  let slot = self.add_box(sc, parent, 0UL, layout={
    ..layout,
    direction: Row,
    flex_shrink: 0.0,
  })
  let hit = if embedded {
    { ..layout, justify_content: Center, pad_l: 5.0, pad_r: 5.0, }
  } else {
    layout
  }
  let node = self.add_box(sc, slot, key, layout={
    ..hit,
    direction: Column,
    flex_shrink: 0.0,
    gap: 1.0,
  })
  let color = (p : Palette) => {
    if enabled() {
      p.tone_text(Accent)
    } else {
      p.text_disabled
    }
  }
  let text = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    self.display_literals(sc, label),
    size=m => if embedded { m.label_size_pt } else { m.font_size_pt },
    color~,
  )
  let line = self.add_box(sc, node, part_key(key, 0x4C494E45UL), layout={
    ..@engine.LayoutStyle::default().with_h(Pt(1.0)),
    flex_shrink: 0.0,
  })
  line.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: color(self.palette.get()).with_opacity(0.5),
    })
  })
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(self.metrics.get().radius(Sm)),
    })
  })
  node.bind_style_deltas(() => {
    self.palette
    .get()
    .control_style(Ghost, disabled=!enabled())
    .deltas(if embedded { -2.0 } else { 2.0 })
  })
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  self.driver.set_ax_hidden(text, true) |> ignore
  self.driver.set_ax_role(node, Some(Link)) |> ignore
  self.bind_ax_label(sc, node, label)
  self.driver.on_action(node, on_open, keys=() => [(return_chord(), on_open)])
  |> ignore
  node
}

///|
/// A raised panel with an optional title and description above the content. `build` fills the
/// panel; its children are spaced by the theme.
pub fn Ui::card(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  build : (@signal.NodeHandle) -> Unit,
  title~ : String = "",
  description~ : String = "",
  key~ : UInt64 = 0UL,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    let pad = m.space(Lg)
    layout({
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
      gap: m.space(Md),
      border_width: 1.0,
      pad_l: pad,
      pad_r: pad,
      pad_t: pad,
      pad_b: pad,
    })
  })
  node.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
      border_color: p.border,
      radius: @nb.Corners::all(self.metrics.get().radius(Lg)),
    })
  })
  self.heading_block(sc, node, () => title, () => description)
  if !title.is_empty() {
    self.driver.set_ax_role(node, Some(Group)) |> ignore
    self.driver.set_ax_label(node, title) |> ignore
  }
  build(node)
  node
}

///|
/// A title with text under it, muted unless `body_color` says otherwise; either can be empty.
fn Ui::heading_block(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  title : () -> String,
  body : () -> String,
  color~ : (Palette) -> @nb.Color = p => p.text_primary,
  body_color~ : (Palette) -> @nb.Color = p => p.text_muted,
) -> Unit {
  let some = sc.memo(() => !title().is_empty() || !body().is_empty())
  @signal.show_in(sc, parent, () => some.get(), child => {
    let block = self.new_box(child, 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      gap: 2.0,
      flex_shrink: 0.0,
    })
    let line = (
      heading : Bool,
      text : () -> String,
      size : (Metrics) -> Float,
      color : (Palette) -> @nb.Color,
    ) => {
      @signal.show_in(child, block, () => !text().is_empty(), s => {
        let node = self.new_text(s, 0UL, text, size~, color~, wrap=true)
        if heading {
          self.driver.set_ax_role(node, Some(Heading(2))) |> ignore
        }
        node
      })
    }
    line(true, title, m => m.font_size_pt, color)
    line(false, body, m => m.label_size_pt, body_color)
    block
  })
}

///|
/// Names at the inline start, values after them, one pair per row: `rows` are label and value.
/// A value wraps under itself.
pub fn Ui::description_list(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  rows : Array[(String, () -> String)],
  label_w_pt~ : Float = 120.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let list = self.add_box(sc, parent, key)
  list.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
    gap: self.metrics.get().space(Sm),
  })
  self.driver.set_ax_role(list, Some(Table(rows.length(), 2))) |> ignore
  for i, pair in rows {
    let (label, value) = pair
    let row = self.row(sc, list, gap=self.metrics.peek().space(Md))
    self.driver.set_ax_role(row, Some(TableRow(i + 1, false))) |> ignore
    let name = self.add_text(
      sc,
      row,
      0UL,
      () => label,
      size=m => m.font_size_pt,
      color=p => p.text_muted,
      wrap=true,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(label_w_pt)),
        flex_shrink: 0.0,
      },
    )
    self.driver.set_ax_role(
      name,
      Some(RowHeader(@signal.AxCell::new(i + 1, 1).unwrap())),
    )
    |> ignore
    let content = self.add_text(
      sc,
      row,
      0UL,
      self.display_literals(sc, value),
      size=m => m.font_size_pt,
      color=p => p.text_primary,
      wrap=true,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
      },
    )
    self.bind_ax_label(sc, content, value)
    self.driver.set_ax_role(
      content,
      Some(Cell(@signal.AxCell::new(i + 1, 2).unwrap(), false)),
    )
    |> ignore
  }
  list
}

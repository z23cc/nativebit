// Pieces the navigation and overlay widgets share.

///|
/// A square button that shows a glyph and is called `name()`: previous, next, close, more.
/// `lit` tints it while it stands for what is current or open.
fn Ui::glyph_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  glyph : () -> String,
  name : () -> String,
  on_press : () -> Unit,
  enabled~ : () -> Bool = always,
  lit~ : () -> Bool = () => false,
  size~ : (Metrics) -> Float = m => m.control_h(),
  pad~ : (Metrics) -> Float = m => m.space(Xs),
  flags~ : () -> UInt32 = () => 0U,
  keys~ : () -> Array[(UInt32, () -> Unit)] = no_keys,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default()
      .with_h(Pt(size(m)))
      .with_min_w(Pt(size(m))),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      pad_l: pad(m),
      pad_r: pad(m),
    }
  })
  let style = (p : Palette) => {
    p.control_style(if lit() { Soft } else { Ghost }, disabled=!enabled())
  }
  node.bind_paint(() => {
    Some(style(self.palette.get()).paint(self.metrics.get().radius(Md)))
  })
  node.bind_style_deltas(() => style(self.palette.get()).deltas(0.0))
  node.bind_control_flags(() => control_flags(enabled(), flags()))
  let face = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    glyph,
    size=m => m.font_size_pt,
    color=p => style(p).foreground,
  )
  self.driver.on_action(node, on_press, keys=() => {
    [(return_chord(), on_press), ..keys()]
  })
  |> ignore
  self.driver.set_ax_hidden(face, true) |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, name)
  node
}

///|
/// Focuses the first control in `node` after the next layout. `SceneDriver::focus_id` needs a node
/// that is already laid out; a node mounted or uncovered just now is not.
fn Ui::focus_soon(self : Ui, node : @signal.NodeHandle) -> Unit {
  let scene = self.scene()
  scene.set_focus_scope(node.id(), 0U) |> ignore
  if scene.set_focus_scope(node.id(), @engine.scope_autofocus) {
    scene.mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
  }
}

///|
/// A row slot that can take its content out of the row and keep it mounted: closed it is 0 pt
/// wide, takes no input and is gone from AX, while `content` keeps its natural width. What fits can
/// then be worked out from widths that do not depend on what is shown.
priv struct FoldSlot {
  node : @signal.NodeHandle
  content : @signal.NodeHandle
  width : () -> Float
}

///|
/// The caller puts `node` in the row.
fn Ui::fold_slot(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  shown : () -> Bool,
) -> FoldSlot {
  let slot = self.new_box(sc, key)
  slot.bind_layout(() => {
    let base = {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
    }
    if shown() {
      base
    } else {
      { ..base.with_w(Pt(0.0)), overflow: Clip, }
    }
  })
  sc.effect(() => self.driver.set_hidden(slot, !shown()) |> ignore)
  let content = self.add_box(sc, slot, part_key(key, 0x464F4C44UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
  })
  let rect = self.driver.watch_layout(content)
  { node: slot, content, width: () => rect().w, }
}

///|
/// A row that may fold what does not fit: `node`, with the caller's key, name and role, and `row`,
/// which holds the parts. In a column that stretches it, it is as wide as the column; elsewhere it asks for the width
/// given to `Ui::fold_row_width` and shrinks from there. A percentage would do neither in a parent
/// sized by its content: it then resolves to the width of the parts, and nothing ever folds.
fn Ui::fold_row(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> (@signal.NodeHandle, @signal.NodeHandle) {
  // The limit holds in a column that does not stretch what is in it.
  let node = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_max_w(Pct(100.0)),
    direction: Column,
    flex_shrink: 1.0,
    overflow: Clip,
  })
  let row = self.add_box(sc, node, part_key(key, 0x464F5257UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
  })
  (node, row)
}

///|
/// Makes the `node` of a `fold_row` ask for `width`, that of the row with nothing folded, so that it
/// gets wider again when there is room.
fn Ui::fold_row_width(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  key : UInt64,
  width : () -> Float,
) -> Unit {
  let strut = self.add_box(sc, node, part_key(key, 0x464F5354UL))
  strut.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width())).with_h(Pt(0.0)),
    flex_shrink: 0.0,
  })
}

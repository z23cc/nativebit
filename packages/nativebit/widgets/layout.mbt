///|
/// Horizontal flex container.
pub fn Ui::row(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  gap~ : Float = 0.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    gap,
  })
}

///|
/// Vertical flex container.
pub fn Ui::column(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  gap~ : Float = 0.0,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap,
  })
}

///|
/// Flexible filler that takes what is left of its row or column.
pub fn Ui::spacer(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle {
  self.add_box(sc, parent, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0,
  })
}

///|
/// A 1pt hairline in the border colour: horizontal for a column, `vertical` for a row.
pub fn Ui::divider(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  vertical~ : Bool = false,
) -> @signal.NodeHandle {
  let node = self.hairline(sc, parent, vertical~)
  self.driver.set_ax_role(node, Some(Separator)) |> ignore
  node
}

///|
/// A border within a control carries no independent semantics.
fn Ui::hairline(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  vertical~ : Bool = false,
) -> @signal.NodeHandle {
  let base = { ..@engine.LayoutStyle::default(), flex_shrink: 0.0, }
  let node = self.add_box(
    sc,
    parent,
    0UL,
    layout=if vertical { base.with_w(Pt(1.0)) } else { base.with_h(Pt(1.0)) },
  )
  node.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().border, })
  })
  node
}

///|
/// Equal-width tracks filled in row order. `cells` are the children, each a box the caller
/// fills; a partial last row keeps the leading tracks aligned.
pub fn Ui::grid(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  count : Int32,
  columns~ : Int32,
  gap~ : Float = 0.0,
) -> Array[@signal.NodeHandle] {
  let columns = columns.max(1)
  let gap = @nb.sanitize_float(gap).max(0.0)
  let grid = self.add_box(sc, parent, 0UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
    direction: Column,
    gap,
  })
  let cells : Array[@signal.NodeHandle] = []
  let mut index = 0
  while index < count {
    let row = self.add_box(sc, grid, 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
    })
    let n = columns.min(count - index)
    for col in 0..<n {
      if col > 0 && gap > 0.0 {
        self.add_box(
          sc,
          row,
          0UL,
          layout=@engine.LayoutStyle::default().with_w(Pt(gap)),
        )
        |> ignore
      }
      cells.push(
        self.add_box(sc, row, 0UL, layout={
          ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
          direction: Column,
          flex_grow: 1.0,
          overflow: Clip,
        }),
      )
    }
    let missing = columns - n
    if missing > 0 {
      let span = Float::from_int(missing)
      self.add_box(sc, row, 0UL, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(gap * span)),
        flex_grow: span,
      })
      |> ignore
    }
    index += n
  }
  cells
}

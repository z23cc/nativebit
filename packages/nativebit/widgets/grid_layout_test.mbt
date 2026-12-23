///|
fn legacy_grid(
  self : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  count : Int32,
  columns~ : Int32,
  gap~ : Float = 0.0,
) -> Array[@signal.NodeHandle] {
  let add_box = (
    scope : @signal.Scope,
    owner : @signal.NodeHandle,
    key : UInt64,
    layout : @engine.LayoutStyle,
  ) => {
    let box = self.new_box(scope, key, layout~)
    owner.append(box) |> ignore
    box
  }
  let columns = columns.max(1)
  let gap = @nb.sanitize_float(gap).max(0.0)
  let grid = add_box(sc, parent, 0UL, {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
    direction: Column,
    gap,
  })
  let cells : Array[@signal.NodeHandle] = []
  let mut index = 0
  while index < count {
    let row = add_box(sc, grid, 0UL, {
      ..@engine.LayoutStyle::default(),
      direction: Row,
    })
    let n = columns.min(count - index)
    for col in 0..<n {
      if col > 0 && gap > 0.0 {
        add_box(sc, row, 0UL, @engine.LayoutStyle::default().with_w(Pt(gap)))
        |> ignore
      }
      cells.push(
        add_box(sc, row, 0UL, {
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
      add_box(sc, row, 0UL, {
        ..@engine.LayoutStyle::default().with_w(Pt(gap * span)),
        flex_grow: span,
      })
      |> ignore
    }
    index += n
  }
  cells
}

///|
test "equal grid matches flex rows in window coordinates" {
  for cols in [1, 3, 4] {
    for gap in [(0.0 : Float), 7.5, 16.0] {
      let old = fx(w=301.25)
      let new = fx(w=301.25)
      let a = legacy_grid(old.ui, old.scope, old.root, 7, columns=cols, gap~)
      let b = new.ui.grid(new.scope, new.root, 7, columns=cols, gap~)
      for (f, cells) in [(old, a), (new, b)] {
        for i, cell in cells {
          let child = f.ui.new_box(
            f.scope,
            0UL,
            layout=@engine.LayoutStyle::default().with_h(
              Pt(Float::from_int(i * 3 + 10)),
            ),
          )
          cell.append(child) |> ignore
        }
        f.frame()
      }
      for i in 0..<7 {
        assert_eq(
          old.scene().abs_rect(a[i].id()),
          new.scene().abs_rect(b[i].id()),
        )
      }
    }
  }
}

///|
test "image demo percentage tiles and progress use plain and spanned cell widths" {
  for span in [1, 2] {
    let f = fx(w=448)
    let cells = f.ui.grid(f.scope, f.root, 8, columns=4, gap=16)
    if span == 2 {
      cells[0].bind_layout(() => {
        ..@engine.LayoutStyle::default().with_span(columns=2),
        overflow: Clip,
      })
    }
    let tile = f.ui.new_box(
      f.scope,
      0UL,
      layout=@engine.LayoutStyle::default().with_w(Pct(100)).with_h(Pt(150)),
    )
    cells[0].append(tile) |> ignore
    let bar = f.ui.progress(f.scope, cells[0], 71UL, "p", () => 0.5)
    f.frame()
    let width : Float = if span == 2 { 216 } else { 100 }
    assert_eq(
      (
        f.scene().abs_rect(tile.id()).unwrap().w,
        f.scene().abs_rect(bar.id()).unwrap().w,
      ),
      (width, width),
    )
    assert_eq(
      f.scene().abs_rect(f.scene().children_ids(bar.id())[0]).unwrap().w,
      width / 2,
    )
  }
}

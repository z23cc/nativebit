///|
/// Lay out children in row order on equal-width tracks. A partial final row
/// keeps the leading tracks aligned. The grid fills its available width, and
/// horizontal gaps shrink only when there is no room left for the tracks.
pub fn[Msg] grid(
  children : Array[@element.Element[Msg]],
  columns~ : Int32,
  gap~ : Float = 0.0,
) -> @element.Element[Msg] {
  let columns = columns.max(1)
  let gap = @nb.sanitize_float(gap).max(0.0)
  let grid = @element.div().col().w(Pct(100.0)).gap(gap)
  let mut index = 0
  while index < children.length() {
    let row = @element.div().row()
    let count = columns.min(children.length() - index)
    for col = 0; col < count; col = col + 1 {
      if col > 0 && gap > 0.0 {
        row.child(@element.div().w_pt(gap)) |> ignore
      }
      row.child(
        @element.div()
        .col()
        .w_pt(0.0)
        .flex_grow(1.0)
        .overflow(Clip)
        .child(children[index + col]),
      )
      |> ignore
    }
    let missing = columns - count
    if missing > 0 {
      let span = Float::from_int(missing)
      // One spacer accounts for the trailing tracks and all their gaps.
      row.child(@element.div().w_pt(gap * span).flex_grow(span)) |> ignore
    }
    grid.child(row) |> ignore
    index += count
  }
  grid
}

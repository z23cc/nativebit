///|
/// Track lengths are logical points, shares of remaining space or intrinsic sizes.
#derive(Eq, Debug)
pub(all) enum GridTrack {
  Fixed(Float)
  Fraction(Float)
  Content
}

///|
/// Immutable snapshot. Only constructing a grid links its solver.
struct GridStyle {
  tracks : GridSpec?
  absolute : Absolute?
}

///|
let plain_grid : GridStyle = { tracks: None, absolute: None, }

///|
priv struct GridSpec {
  columns : Array[GridTrack]
  rows : Array[GridTrack]
  equal : (GridSpec, GridSpec) -> Bool
  solve : (
    Scene,
    Int32,
    Float,
    Float,
    Float,
    (Int32, Float, Float, Float, Float, Float) -> (Float, Float),
    ((Int32, Float, Float, Float, Float, Float, Float) -> Unit)?,
  ) -> (Float, Float)
}

///|
pub impl Eq for GridStyle with fn equal(a, b) {
  match (a.absolute, b.absolute) {
    (None, None) => ()
    (Some(x), Some(y)) if (x.equal)(x.edges, y.edges) => ()
    _ => return false
  }
  match (a.tracks, b.tracks) {
    (None, None) => true
    (Some(a), Some(b)) => (a.equal)(a, b)
    _ => false
  }
}

///|
pub impl Debug for GridStyle with fn to_repr(g) {
  match g.tracks {
    None => Debug::to_repr(("Flex", g.absolute.map(a => a.edges)))
    Some(t) => Debug::to_repr((t.columns, t.rows, g.absolute.map(a => a.edges)))
  }
}

///|
/// Extra rows size to their content. Content tracks never shrink.
/// Cells fill their tracks regardless of margin, align_self, width, height or maximums.
pub fn LayoutStyle::with_grid(
  self : LayoutStyle,
  columns : Array[GridTrack],
  rows~ : Array[GridTrack] = [],
) -> LayoutStyle {
  {
    ..self,
    grid: {
      ..self.grid,
      tracks: Some({
        columns: if columns.is_empty() {
          [Content]
        } else {
          columns.copy()
        },
        rows: rows.copy(),
        equal: (a, b) => {
          physical_equal(a, b) || (a.columns == b.columns && a.rows == b.rows)
        },
        solve: solve_grid,
      }),
    },
  }
}

///|
/// Span includes gaps and can extend into implicit rows. Content tracks never shrink.
/// Placement ignores the cell's margin, align_self, width, height and maximums.
pub fn LayoutStyle::with_span(
  self : LayoutStyle,
  columns~ : Int32 = 1,
  rows~ : Int32 = 1,
) -> LayoutStyle {
  { ..self, column_span: columns.max(1), row_span: rows.max(1), }
}

///|
priv struct GridCell {
  slot : Int32
  col : Int32
  row : Int32
  cols : Int32
  rows : Int32
  mut need : Float
}

///|
fn track_extent(
  sizes : Array[Float],
  start : Int32,
  count : Int32,
  gap : Float,
) -> Float {
  let mut sum : Float = 0
  for i in start..<(start + count) {
    if i > start {
      sum += gap
    }
    sum += sizes[i]
  }
  sum
}

///|
/// Resolve single tracks first, then share each remaining deficit across
/// intrinsic tracks in source order. Definite fractions have a zero minimum.
fn grid_axis(
  tracks : Array[GridTrack],
  cells : Array[GridCell],
  horizontal : Bool,
  available : Float,
  gap : Float,
) -> Array[Float] {
  let sizes : Array[Float] = []
  let mut weight : Float = 0
  for t in tracks {
    match t {
      Fixed(v) => sizes.push(@nb.sanitize_float(v).max(0))
      Fraction(v) => {
        weight += @nb.sanitize_float(v).max(0)
        sizes.push(0)
      }
      Content => sizes.push(0)
    }
  }
  let fraction = (i : Int32) => {
    match tracks[i] {
      Fraction(v) => @nb.sanitize_float(v).max(0)
      _ => (0.0 : Float)
    }
  }
  for single in [true, false] {
    for c in cells {
      let (start, n) = if horizontal {
        (c.col, c.cols)
      } else {
        (c.row, c.rows)
      }
      if (n == 1) != single {
        continue
      }
      let extra = c.need - track_extent(sizes, start, n, gap)
      if extra <= 0 {
        continue
      }
      let mut flex : Float = 0
      let mut contents = 0
      for i in start..<(start + n) {
        flex += fraction(i)
        if tracks[i] is Content {
          contents += 1
        }
      }
      if flex > 0 {
        if available < 0 {
          for i in start..<(start + n) {
            sizes[i] += extra * (fraction(i) / flex)
          }
        }
      } else if contents > 0 {
        for i in start..<(start + n) {
          if tracks[i] is Content {
            sizes[i] += extra / Float::from_int(contents)
          }
        }
      }
    }
  }
  // An intrinsic grid must still reproduce these widths when placed with a definite size.
  if available < 0 && weight > 0 {
    let mut unit : Float = 0
    for i, v in sizes {
      if fraction(i) > 0 {
        unit = unit.max(v / fraction(i))
      }
    }
    for i in 0..<sizes.length() {
      if fraction(i) > 0 {
        sizes[i] = unit * fraction(i)
      }
    }
  }
  if available >= 0 && weight > 0 {
    let free = (available - track_extent(sizes, 0, sizes.length(), gap)).max(0)
    for i, t in tracks {
      if t is Fraction(v) {
        sizes[i] = free * (@nb.sanitize_float(v).max(0) / weight)
      }
    }
  }
  sizes
}

///|
fn grid_offsets(sizes : Array[Float], gap : Float) -> Array[Float] {
  let offsets = [(0.0 : Float)]
  for i, v in sizes {
    offsets.push(offsets[i] + v + gap)
  }
  offsets
}

///|
fn solve_grid(
  scene : Scene,
  slot : Int32,
  w : Float,
  h : Float,
  avail_h : Float,
  measure : (Int32, Float, Float, Float, Float, Float) -> (Float, Float),
  place : ((Int32, Float, Float, Float, Float, Float, Float) -> Unit)?,
) -> (Float, Float) {
  let style = scene.layouts[slot]
  guard style.grid.tracks is Some(grid) else { return (0, 0) }
  let gap = @nb.sanitize_float(style.gap).max(0)
  let n = grid.columns.length()
  // The cursor never moves backwards, so each column needs only its first free row.
  let until = Array::make(n, 0)
  let cells : Array[GridCell] = []
  let mut row = 0
  let mut col = 0
  let mut height = grid.rows.length()
  let mut child = scene.first_child[slot]
  let mut count = 0
  while child >= 0 {
    if scene.layouts[child].grid.absolute is None {
      count += 1
    }
    child = scene.next_sibling[child]
  }
  child = scene.first_child[slot]
  while child >= 0 {
    let st = scene.layouts[child]
    if st.grid.absolute is Some(a) {
      if place is Some(_) {
        scene.measure_cache[slot].floating = Some(a)
      }
      child = scene.next_sibling[child]
      continue
    }
    let cols = st.column_span.clamp(min=1, max=n)
    let rows = st.row_span.clamp(
      min=1,
      max=count.max(grid.rows.length()).max(2),
    )
    while true {
      if col > n - cols {
        col = 0
        row += 1
      }
      let mut next = col
      for i in col..<(col + cols) {
        if until[i] > row {
          next = i + 1
        }
      }
      if next == col {
        break
      }
      col = next
    }
    for i in col..<(col + cols) {
      until[i] = row + rows
    }
    height = height.max(row + rows)
    let mut need : Float = 0
    for i in col..<(col + cols) {
      if grid.columns[i] is Content || (w < 0 && grid.columns[i] is Fraction(_)) {
        need = measure(child, -1, avail_h, -1, -1, -1).0
        break
      }
    }
    cells.push({ slot: child, col, row, cols, rows, need, })
    col += cols
    child = scene.next_sibling[child]
  }
  if count == 0 {
    return (0, 0)
  }
  let widths = grid_axis(grid.columns, cells, true, w, gap)
  let tracks = grid.rows.copy()
  while tracks.length() < height {
    tracks.push(Content)
  }
  for c in cells {
    let cw = track_extent(widths, c.col, c.cols, gap)
    c.need = measure(c.slot, cw, avail_h, cw, -1, cw).1
  }
  let heights = grid_axis(tracks, cells, false, h, gap)
  if place is Some(put) {
    let xs = grid_offsets(widths, gap)
    let ys = grid_offsets(heights, gap)
    let (pl, _, pt, _, _, _) = box_edges(style)
    for c in cells {
      let cw = track_extent(widths, c.col, c.cols, gap)
      let ch = track_extent(heights, c.row, c.rows, gap)
      put(c.slot, pl + xs[c.col], pt + ys[c.row], cw, ch, cw, ch)
    }
  }
  (track_extent(widths, 0, n, gap), track_extent(heights, 0, height, gap))
}

///|
/// Track lengths are logical points, shares of remaining space or intrinsic sizes.
#derive(Eq, Debug)
pub(all) enum GridTrack {
  Fixed(Float)
  Fraction(Float)
  Content
  MinMax(Float, Float)
}

///|
/// Immutable snapshot. Only constructing a grid links its solver.
struct GridStyle {
  equal : ((GridStyle, GridStyle) -> Bool)?
  tracks : GridSpec?
  absolute : Absolute?
  reverse : ((Array[Int32]) -> Unit)?
  aspect : Float
  leaf : ((Float?, Float?, Float, Float) -> (Float, Float))?
  flip : Bool
  line_gap : Float
  press : PressInsets?
  column_wrap : Bool
  col : Int32
  row : Int32
}

///|
let plain_grid : GridStyle = {
  equal: None,
  tracks: None,
  absolute: None,
  reverse: None,
  aspect: 0,
  leaf: None,
  flip: false,
  line_gap: -1,
  press: None,
  column_wrap: false,
  col: -1,
  row: -1,
}

///|
priv struct GridSpec {
  repeat : GridRepeat?
  column_first : Bool
  dense : Bool
  columns : Array[GridTrack]
  rows : Array[GridTrack]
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
  if physical_equal(a, b) {
    return a.leaf is None
  }
  if a.equal is Some(eq) {
    eq(a, b)
  } else {
    false
  }
}

///|
/// The shared default carries no comparator, keeping extension code out of plain flex apps.
fn layout_options_equal(a : GridStyle, b : GridStyle) -> Bool {
  guard b.equal is Some(_) else { return false }
  if (a.reverse is Some(_)) != (b.reverse is Some(_)) ||
    a.column_wrap != b.column_wrap ||
    a.aspect != b.aspect ||
    a.leaf is Some(_) ||
    b.leaf is Some(_) ||
    a.flip != b.flip ||
    a.line_gap != b.line_gap ||
    a.press != b.press ||
    a.col != b.col ||
    a.row != b.row {
    return false
  }
  match (a.absolute, b.absolute) {
    (None, None) => ()
    (Some(x), Some(y)) if x.edges == y.edges => ()
    _ => return false
  }
  match (a.tracks, b.tracks) {
    (None, None) => true
    (Some(a), Some(b)) =>
      physical_equal(a, b) ||
      (
        a.columns == b.columns &&
        a.rows == b.rows &&
        a.repeat == b.repeat &&
        a.dense == b.dense &&
        a.column_first == b.column_first
      )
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
/// Column-first fills the declared rows (one if empty) and adds content columns.
/// Extra rows size to their content. Content tracks never shrink.
/// Cells fill their tracks regardless of margin, align_self, width, height or maximums.
pub fn LayoutStyle::with_grid(
  self : LayoutStyle,
  columns : Array[GridTrack],
  column_first~ : Bool = false,
  rows~ : Array[GridTrack] = [],
) -> LayoutStyle {
  {
    ..self,
    grid: {
      ..self.grid,
      equal: Some(layout_options_equal),
      tracks: Some({
        repeat: None,
        column_first,
        dense: false,
        columns: if columns.is_empty() {
          [Content]
        } else {
          columns.copy()
        },
        rows: rows.copy(),
        solve: solve_grid,
      }),
    },
  }
}

///|
#derive(Eq, Debug)
pub(all) enum GridRepeat {
  Fit
  Fill
}

///|
/// Repeat minmax(min_pt, 1fr) across the available width. Fit removes
/// empty columns and their gaps after placement. Fill retains them.
pub fn LayoutStyle::with_repeat(
  self : LayoutStyle,
  min_pt : Float,
  mode : GridRepeat,
  rows~ : Array[GridTrack] = [],
) -> LayoutStyle {
  let st = self.with_grid([MinMax(@nb.sanitize_float(min_pt).max(1), 1)], rows~)
  {
    ..st,
    grid: {
      ..st.grid,
      tracks: Some({ ..st.grid.tracks.unwrap(), repeat: Some(mode), }),
    },
  }
}

///|
/// Backfill holes left by earlier spans. Apply after with_grid or with_repeat.
pub fn LayoutStyle::with_dense(self : LayoutStyle) -> LayoutStyle {
  guard self.grid.tracks is Some(t) else { return self }
  { ..self, grid: { ..self.grid, tracks: Some({ ..t, dense: true, }), }, }
}

///|
/// Zero-based cell. Span is set separately with with_span.
pub fn LayoutStyle::with_cell(
  self : LayoutStyle,
  column~ : Int32,
  row~ : Int32,
) -> LayoutStyle {
  {
    ..self,
    grid: {
      ..self.grid,
      equal: Some(layout_options_equal),
      col: column.max(0),
      row: row.clamp(min=0, max=65535),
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
  mut col : Int32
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
  let mut bounded = false
  for t in tracks {
    match t {
      Fixed(v) => sizes.push(@nb.sanitize_float(v).max(0))
      MinMax(lo, v) => {
        bounded = true
        weight += @nb.sanitize_float(v).max(0)
        sizes.push(@nb.sanitize_float(lo).max(0))
      }
      Fraction(v) => {
        weight += @nb.sanitize_float(v).max(0)
        sizes.push(0)
      }
      Content => sizes.push(0)
    }
  }
  let fraction = (i : Int32) => {
    match tracks[i] {
      Fraction(v) | MinMax(_, v) => @nb.sanitize_float(v).max(0)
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
  if available >= 0 && bounded && weight > 0 {
    // Freeze tracks whose weighted share falls below their minimum.
    let mut free = available -
      gap * Float::from_int((sizes.length() - 1).max(0))
    let active = Array::makei(sizes.length(), i => fraction(i) > 0)
    for i, size in sizes {
      if !active[i] {
        free -= size
      }
    }
    while weight > 0 {
      let unit = free.max(0) / weight.max(1)
      let mut frozen = false
      for i, size in sizes {
        if active[i] && size > unit * fraction(i) {
          active[i] = false
          free -= size
          weight -= fraction(i)
          frozen = true
        }
      }
      if !frozen {
        for i in 0..<sizes.length() {
          if active[i] {
            sizes[i] = unit * fraction(i)
          }
        }
        break
      }
    }
  } else if available >= 0 && weight > 0 {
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
  let cross = if style.grid.line_gap >= 0 { style.grid.line_gap } else { gap }
  let (gap, row_gap) = if style.direction is Row {
    (gap, cross)
  } else {
    (cross, gap)
  }
  let mut columns = grid.columns
  if grid.repeat is Some(_) && w >= 0 && columns[0] is MinMax(minimum, _) {
    let count = ((w.to_double() + gap.to_double()) /
      (minimum.to_double() + gap.to_double()))
      .floor()
      .clamp(min=1, max=10000)
      .to_int()
    columns = Array::make(count, columns[0])
  }
  let n = if grid.column_first {
    grid.rows.length().max(1)
  } else {
    columns.length()
  }
  // Search in flow order, then transpose each placed cell back for physical track sizing.
  if grid.column_first {
    columns = columns.copy()
  }
  let axis = (st : LayoutStyle) => {
    if grid.column_first {
      {
        ..st,
        grid: { ..st.grid, row: st.grid.col.min(65535), col: st.grid.row, },
        column_span: st.row_span,
        row_span: st.column_span,
      }
    } else {
      st
    }
  }
  // The sparse cursor only needs each column’s first free row. Fit also tracks which columns are occupied.
  let until = Array::make(n, 0)
  let cells : Array[GridCell] = []
  let mut row = 0
  let mut col = 0
  let mut height = if grid.column_first {
    columns.length()
  } else {
    grid.rows.length()
  }
  let mut child = scene.first_child[slot]
  let mut count = 0
  let mut positioned = false
  while child >= 0 {
    if scene.layouts[child].grid.absolute is None {
      count += 1
      if scene.layouts[child].grid.row >= 0 {
        positioned = true
      }
    }
    child = scene.next_sibling[child]
  }
  // Simple forward grids keep only the frontier. Reserve explicit rectangles
  // before searching for auto placements, regardless of source order.
  let occupied : Array[GridCell] = []
  let complex = positioned || grid.dense
  let max_span = count.max(height).max(2)
  if positioned {
    for i = scene.first_child[slot]; i >= 0; i = scene.next_sibling[i] {
      let st = axis(scene.layouts[i])
      if st.grid.absolute is None && st.grid.row >= 0 {
        let col = st.grid.col.min(n - 1)
        occupied.push({
          slot: i,
          col,
          row: st.grid.row,
          cols: st.column_span.clamp(min=1, max=n - col),
          rows: st.row_span.clamp(min=1, max=max_span),
          need: 0,
        })
      }
    }
  }
  child = scene.first_child[slot]
  while child >= 0 {
    let st = axis(scene.layouts[child])
    if st.grid.absolute is Some(a) {
      if place is Some(_) {
        scene.measure_cache[slot].floating = Some(a)
      }
      child = scene.next_sibling[child]
      continue
    }
    let fixed = st.grid.row >= 0
    let start = if fixed { st.grid.col.min(n - 1) } else { 0 }
    let cols = st.column_span.clamp(min=1, max=n - start)
    let rows = st.row_span.clamp(min=1, max=max_span)
    if !fixed {
      if grid.dense {
        col = 0
        row = 0
      }
      while true {
        if col > n - cols {
          col = 0
          row += 1
        }
        let mut next = col
        if complex {
          for c in occupied {
            if c.row < row + rows &&
              row < c.row + c.rows &&
              c.col < col + cols &&
              col < c.col + c.cols {
              next = next.max(c.col + c.cols)
            }
          }
        } else {
          for i in col..<(col + cols) {
            if until[i] > row {
              next = i + 1
            }
          }
        }
        if next == col {
          break
        }
        col = next
      }
    }
    let at = if fixed { start } else { col }
    let line = if fixed { st.grid.row } else { row }
    for i in at..<(at + cols) {
      until[i] = line + rows
    }
    let cell : GridCell = {
      slot: child,
      col: at,
      row: line,
      cols,
      rows,
      need: 0,
    }
    if complex && !fixed {
      occupied.push(cell)
    }
    let cell = if grid.column_first {
      { ..cell, col: line, row: at, cols: rows, rows: cols, }
    } else {
      cell
    }
    cells.push(cell)
    if !fixed {
      col += cols
    }
    height = height.max(line + rows)
    while columns.length() < cell.col + cell.cols {
      columns.push(Content)
    }
    for i in cell.col..<(cell.col + cell.cols) {
      if columns[i] is Content ||
        (w < 0 && columns[i] is (Fraction(_) | MinMax(_, _))) {
        cell.need = measure(child, -1, avail_h, -1, -1, -1).0
        break
      }
    }
    child = scene.next_sibling[child]
  }
  if count == 0 {
    return (0, 0)
  }
  if grid.repeat is Some(Fit) {
    let kept : Array[GridTrack] = []
    for i in 0..<n {
      let used = until[i] > 0
      until[i] = kept.length()
      if used {
        kept.push(columns[i])
      }
    }
    for c in cells {
      c.col = until[c.col]
    }
    columns = kept
  }
  if grid.column_first {
    height = n
  }
  let widths = grid_axis(columns, cells, true, w, gap)
  let tracks = grid.rows.copy()
  while tracks.length() < height {
    tracks.push(Content)
  }
  for c in cells {
    let cw = track_extent(widths, c.col, c.cols, gap)
    c.need = measure(c.slot, cw, avail_h, cw, -1, cw).1
  }
  let heights = grid_axis(tracks, cells, false, h, row_gap)
  if place is Some(put) {
    if complex || grid.column_first {
      scene.children_y_sorted[slot] = false
    }
    let xs = grid_offsets(widths, gap)
    let ys = grid_offsets(heights, row_gap)
    let (pl, _, pt, _, _, _) = box_edges(style)
    for c in cells {
      let cw = track_extent(widths, c.col, c.cols, gap)
      let ch = track_extent(heights, c.row, c.rows, row_gap)
      put(c.slot, pl + xs[c.col], pt + ys[c.row], cw, ch, cw, ch)
    }
  }
  (
    track_extent(widths, 0, widths.length(), gap),
    track_extent(heights, 0, height, row_gap),
  )
}

///|
pub fn LayoutStyle::with_aspect(
  self : LayoutStyle,
  ratio : Float,
) -> LayoutStyle {
  {
    ..self,
    grid: {
      ..self.grid,
      aspect: @nb.sanitize_float(ratio).max(0),
      equal: Some(layout_options_equal),
    },
  }
}

///|
/// A pure leaf callback. Rebuild this style in bind_layout to invalidate its cached measurement.
/// Only childless boxes call it, with definite outer dimensions and available inner space (-1 if unbounded).
pub fn LayoutStyle::with_measure(
  self : LayoutStyle,
  measure : (Float?, Float?, Float, Float) -> (Float, Float),
) -> LayoutStyle {
  // A changed percentage basis can miss the scene cache without changing any leaf input.
  let mut last : ((Float?, Float?, Float, Float), (Float, Float))? = None
  let checked = (w, h, aw, ah) => {
    let key = (w, h, aw, ah)
    if last is Some((previous, size)) && key == previous {
      return size
    }
    let (cw, ch) = measure(w, h, aw, ah)
    let size = (@nb.sanitize_float(cw).max(0), @nb.sanitize_float(ch).max(0))
    last = Some((key, size))
    size
  }
  {
    ..self,
    grid: {
      ..self.grid,
      leaf: Some(checked),
      equal: Some(layout_options_equal),
    },
  }
}

///|
pub fn LayoutStyle::wrap_reverse(self : LayoutStyle) -> LayoutStyle {
  let st = self.with_flow(wrap=true, reverse=self.grid.reverse is Some(_))
  { ..st, grid: { ..st.grid, flip: true, }, }
}

///|
/// Set direction first. The gap field controls the main axis, line_gap the cross axis.
pub fn LayoutStyle::with_gaps(
  self : LayoutStyle,
  row~ : Float,
  column~ : Float,
) -> LayoutStyle {
  let (main, cross) = if self.direction is Row {
    (column, row)
  } else {
    (row, column)
  }
  {
    ..self,
    gap: main,
    grid: {
      ..self.grid,
      line_gap: @nb.sanitize_float(cross).max(0),
      equal: Some(layout_options_equal),
    },
  }
}

///|
/// Extra distances in local points for presses only. Actual buttons in other branches have priority.
pub fn LayoutStyle::with_press_insets(
  self : LayoutStyle,
  left~ : Float = 0,
  top~ : Float = 0,
  right~ : Float = 0,
  bottom~ : Float = 0,
) -> LayoutStyle {
  let clean = x => @nb.sanitize_float(x).max(0)
  let (l, t, r, b) = (clean(left), clean(top), clean(right), clean(bottom))
  let expand = (e : AcceptedHitEntry) => {
    let rect = e.layout_rect
    if rect.w <= 0 || rect.h <= 0 {
      e
    } else {
      let area = @nb.Rect::new(-l, -t, rect.w + l + r, rect.h + t + b)
      { ..e, rect: e.shown().group_rect(area), }
    }
  }
  {
    ..self,
    grid: {
      ..self.grid,
      press: Some({ edges: (l, t, r, b), expand, }),
      equal: Some(layout_options_equal),
    },
  }
}

///|
/// Freeze just the press geometry with the hit, without retaining a measurement callback.
priv struct PressInsets {
  edges : (Float, Float, Float, Float)
  expand : (AcceptedHitEntry) -> AcceptedHitEntry
}

///|
impl Eq for PressInsets with fn equal(a, b) {
  a.edges == b.edges
}

///|
impl Debug for PressInsets with fn to_repr(self) {
  Debug::to_repr(self.edges)
}

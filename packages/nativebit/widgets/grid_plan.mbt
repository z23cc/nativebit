///|
pub fn data_grid_group_key(
  grid_key : UInt64,
  level : Int32,
  first_column_id : UInt64,
) -> UInt64 {
  let base = data_grid_mix(grid_key, 0x4447475250000000UL + level.to_uint64())
  data_grid_mix(base, first_column_id)
}

///|
#derive(Eq)
priv struct GroupRun {
  key : UInt64
  title : String
  start : Int32
  end : Int32
  zone : GridPin
}

///|
#derive(Eq)
priv struct ColumnOrder {
  cols : Array[GridColumnState]
  sources : FixedArray[Int32]
  by_id : Map[UInt64, Int32]
  paths : Array[Array[String]]
  left_end : Int32
  right_start : Int32
  levels : Int32
  runs : Array[Array[GroupRun]]
}

///|
#derive(Eq)
priv struct ColumnGeom {
  widths : FixedArray[Float]
  offsets : FixedArray[Double]
  left_w : Double
  right_w : Double
  total_w : Double
  sheet_w : Double
}

///|
priv struct ColumnPlan {
  source_by_id : Map[UInt64, Int32]
  order : @signal.Memo[ColumnOrder]
  geom : @signal.Memo[ColumnGeom]
}

///|
fn same_group_prefix(a : Array[String], b : Array[String], lvl : Int32) -> Bool {
  guard a.length() > lvl && b.length() > lvl else { return false }
  for k in 0..<=lvl {
    if a[k] != b[k] || a[k].is_empty() {
      return false
    }
  }
  true
}

///|
fn build_column_order(
  src_map : Map[UInt64, Int32],
  states : Array[GridColumnState],
  groups : ((UInt64) -> Array[String])?,
) -> ColumnOrder {
  let (ls, fs, rs) = ([], [], [])
  for c in states {
    if !c.hidden && src_map.contains(c.id) {
      (if c.pin is Left { ls } else if c.pin is Free { fs } else { rs }).push(c)
    }
  }
  let (left_end, right_start) = (ls.length(), ls.length() + fs.length())
  let cols = ls + fs + rs
  let n = cols.length()
  let sources = FixedArray::make(n, 0)
  let by_id : Map[UInt64, Int32] = Map([], capacity=n)
  let paths : Array[Array[String]] = Array(capacity=n)
  let mut levels = 0
  for i, c in cols {
    sources[i] = src_map[c.id]
    by_id[c.id] = i
    let p = groups.map_or([], f => f(c.id))
    levels = levels.max(p.length())
    paths.push(p)
  }
  let zones = [
    (0, left_end, GridPin::Left, 1UL),
    (left_end, right_start, Free, 2UL),
    (right_start, n, Right, 3UL),
  ]
  let runs = Array::makei(levels, l => {
    let row : Array[GroupRun] = []
    for z in zones {
      let (za, zb, zone, ztag) = z
      let mut i = za
      while i < zb {
        let p = paths[i]
        guard p.length() > l && !p[l].is_empty() else {
          i += 1
          continue
        }
        let mut j = i + 1
        while j < zb && same_group_prefix(p, paths[j], l) {
          j += 1
        }
        let k0 = data_grid_mix(cols[i].id, (l + 1).to_uint64())
        row.push({
          key: data_grid_mix(k0, ztag),
          title: p[l],
          start: i,
          end: j,
          zone,
        })
        i = j
      }
    }
    row
  })
  { cols, sources, by_id, paths, left_end, right_start, levels, runs, }
}

///|
fn build_column_geom(
  columns : Array[DataGridColumn],
  ord : ColumnOrder,
  avail : Float,
  col_w : ((UInt64) -> Float?)?,
  resize : GridResize?,
) -> ColumnGeom {
  let n = ord.cols.length()
  let widths = FixedArray::make(n, 0.0F)
  let preview = resize.bind(r => r.preview.get())
  let sizes = resize.map(r => r.sizes.get())
  let pos = (x : Float) => x.is_finite() && x > 0.0
  let mut fixed_sum = 0.0
  let mut flex_n = 0
  for i in 0..<n {
    let base = columns[ord.sources[i]]
    let cw = col_w.bind(g => g(base.id)).filter(Float::is_finite)
    let mut w = cw.unwrap_or(base.width_pt)
    if resize is Some(r) && base.width_pt > 0.0 {
      let ov = sizes.bind(m => m.get(base.id)).filter(pos)
      let pw = match preview {
        Some((pid, x)) if pid == base.id => Some(x)
        _ => ov
      }
      if pw is Some(x) {
        w = r.bounded(base.id, x)
      }
    }
    if pos(w) {
      widths[i] = w
      fixed_sum += w.to_double()
    } else {
      flex_n += 1
    }
  }
  let av = if avail.is_finite() { avail.to_double().max(0.0) } else { 0.0 }
  let rest = av - fixed_sum
  let fw = if flex_n > 0 && rest > 0.0 {
    rest / flex_n.to_double()
  } else {
    0.0
  }
  let flex_w = Float::from_double(fw)
  let offsets = FixedArray::make(n + 1, 0.0)
  for i in 0..<n {
    if widths[i] <= 0.0 {
      widths[i] = flex_w
    }
    offsets[i + 1] = offsets[i] + widths[i].to_double()
  }
  let (left_w, total_w) = (offsets[ord.left_end], offsets[n])
  let right_w = total_w - offsets[ord.right_start]
  { widths, offsets, left_w, right_w, total_w, sheet_w: total_w.max(av), }
}

///|
fn ColumnGeom::local_w(self : ColumnGeom, za : Int32, i : Int32) -> Float {
  let orig = self.offsets[za]
  (Float::from_double(self.offsets[i + 1] - orig) -
  Float::from_double(self.offsets[i] - orig)).max(0.0)
}

///|
fn ColumnGeom::inline_view(
  self : ColumnGeom,
  isx : Double,
  vw : Double,
) -> (Double, Double, Double) {
  let w = if vw.is_finite() && vw > 0.0 { vw } else { 0.0 }
  let max_x = (self.sheet_w - w).max(0.0)
  let s = if isx.is_finite() { isx.clamp(min=0.0, max=max_x) } else { 0.0 }
  (s, w, max_x)
}

///|
fn col_after(
  xs : FixedArray[Double],
  lo : Int32,
  hi : Int32,
  x : Double,
  inc : Bool,
) -> Int32 {
  let mut l = lo
  let mut r = hi
  while l < r {
    let m = l + (r - l) / 2
    if (if inc { xs[m + 1] >= x } else { xs[m + 1] > x }) {
      r = m
    } else {
      l = m + 1
    }
  }
  l
}

///|
fn ColumnPlan::window(
  self : ColumnPlan,
  isx : Double,
  vw : Double,
  overscan~ : Int32 = 2,
  stride~ : Int32 = 2,
) -> (Int32, Int32) {
  let (ord, g) = (self.order.get(), self.geom.get())
  let (lo, hi) = (ord.left_end, ord.right_start)
  guard lo < hi else { return (lo, lo) }
  let (sx, w, _) = g.inline_view(isx, vw)
  let (v0, s, os) = (sx + g.left_w, stride.max(1), overscan.max(0))
  let v1 = (sx + w - g.right_w).max(v0)
  let a0 = col_after(g.offsets, lo, hi, v0, false).min(hi - 1)
  let l = col_after(g.offsets, a0, hi - 1, v1, true) + 1
  let first = (lo + (a0 - lo) / s * s - os).max(lo)
  let end = (lo + (l - lo + s - 1) / s * s + os).min(hi)
  (first, end.max(first))
}

///|
fn ColumnPlan::hit_x(
  self : ColumnPlan,
  px : Double,
  isx : Double,
  vw : Double,
  dir : @engine.WritingDirection,
) -> Int32? {
  guard px.is_finite() else { return None }
  let (ord, g) = (self.order.get(), self.geom.get())
  let (n, (sx, w, _)) = (ord.cols.length(), g.inline_view(isx, vw))
  guard n > 0 && w > 0.0 && px >= 0.0 && px < w else { return None }
  let (rtl, ix, rs) = (dir is Rtl, dir.offset(px, w), ord.right_start)
  for
    q in [
      (0, ord.left_end, 0.0, g.left_w, ix),
      (rs, n, g.offsets[rs], g.total_w, g.offsets[rs] + ix - (w - g.right_w)),
      (ord.left_end, rs, g.left_w, g.offsets[rs], sx + ix),
    ] {
    let (lo, hi, a, b, x) = q
    if lo < hi && b > a && (if rtl { x > a && x <= b } else { x >= a && x < b }) {
      let i = col_after(g.offsets, lo, hi, x, rtl)
      if i < hi {
        return Some(i)
      }
    }
  }
  None
}

///|
fn ColumnPlan::reveal_delta(
  self : ColumnPlan,
  col : Int32,
  isx : Double,
  vw : Double,
) -> Double {
  let (ord, g) = (self.order.get(), self.geom.get())
  guard col >= ord.left_end && col < ord.right_start else { return 0.0 }
  let (sx, w, max_x) = g.inline_view(isx, vw)
  let (c0, c1, v0) = (g.offsets[col], g.offsets[col + 1], sx + g.left_w)
  let v1 = (sx + w - g.right_w).max(v0)
  let d1 = if c1 > v1 { (c1 - v1).min(c0 - v0) } else { 0.0 }
  let raw = if c0 < v0 { c0 - v0 } else { d1 }
  (sx + raw).clamp(min=0.0, max=max_x) - sx
}

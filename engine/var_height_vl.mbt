///|
/// Variable-height VirtualList adaptive Fenwick index, sliding-window edit log,
/// anchor encoding/decoding, and Runtime-only `Scene` cold-path bindings
/// (`docs/phase3-spec.md` §3.2).
/// Strictly unreachable from `examples/web_preview.wasm` (0 extra functions).
let vl_q_scale : Double = 64.0

///|
fn vl_quantize_pt(h_pt : Double) -> Int64 {
  if h_pt.is_nan() || h_pt.is_inf() || h_pt <= 0.0 {
    return 0L
  }
  let q = (h_pt * vl_q_scale).round().to_int64()
  if q < 0L {
    0L
  } else {
    q
  }
}

///|
fn vl_quantize_est_pt(est_pt : Double) -> Int64 {
  if est_pt.is_nan() || est_pt.is_inf() || est_pt <= 0.0 {
    return 2560L // 40.0 pt * 64
  }
  let q = (est_pt * vl_q_scale).round().to_int64()
  if q < 64L {
    64L
  } else {
    q
  }
}

///|
/// Pure-value structural edit emitted by an application for a variable-height VirtualList.
#derive(Eq, Debug)
pub(all) enum VarListEdit {
  Splice(Int32, Int32, Int32) // (pos, del, ins)
  Append(Int32) // count
  Reset(Int32) // total_rows
}

///|
/// Bounded sliding-window revision log (`edits[i]` has revision `rev - edits.length() + 1 + i`).
/// Applications may trim the head to keep memory bounded in streaming lists.
#derive(Eq, Debug)
pub(all) struct VarListEditLog {
  rev : UInt32
  edits : Array[VarListEdit]
}

///|
pub fn VarListEditLog::empty() -> VarListEditLog {
  { rev: 0U, edits: [], }
}

///|
pub fn VarListEditLog::push(
  self : VarListEditLog,
  edit : VarListEdit,
  max_keep~ : Int32 = 64,
) -> VarListEditLog {
  let keep = if max_keep > 0 { max_keep } else { 1 }
  let next_rev = self.rev + 1U
  let cur_len = self.edits.length()
  let start = if cur_len + 1 > keep { cur_len + 1 - keep } else { 0 }
  let next_edits : Array[VarListEdit] = Array(capacity=cur_len - start + 1)
  for i = start; i < cur_len; i = i + 1 {
    next_edits.push(self.edits[i])
  }
  next_edits.push(edit)
  { rev: next_rev, edits: next_edits, }
}

///|
/// Scroll anchoring policy for variable-height VirtualList compensation.
#derive(Eq, Debug)
pub(all) enum VarListAnchorMode {
  TopAnchor
  BottomAnchor
}

///|
/// Sparse order-statistic AVL adaptive mean index over measured rows ONLY
/// (`docs/phase3-spec.md` §3.2.2):
/// - Only measured rows (`M = measured_count`) allocate tree nodes; unmeasured rows anywhere
///   in `[0, len)` (prefix, gaps, or tail) take 0 bytes, so `new(1M)`, `reset(1M)`,
///   `push(1M)` are O(1) and `set_measured(999_999, h)` allocates 1 node in O(log M).
/// - `prefix_q(r) = (r - count_measured_lt(r)) * est_q + sum_measured_lt(r)` keeps `est_q`
///   updates strictly O(1) while `prefix_q` and `row_at_y_q` run in O(log M).
pub struct VarHeightIndex {
  priv mut len : Int32
  priv initial_est_q : Int64
  priv mut measured_count : Int32
  priv mut measured_sum_q : Int64
  priv mut root : Int32
  priv mut n_row : Array[Int32]
  priv mut n_val : Array[Int64]
  priv mut n_cnt : Array[Int32]
  priv mut n_sum : Array[Int64]
  priv mut n_h : Array[Int32]
  priv mut n_l : Array[Int32]
  priv mut n_r : Array[Int32]
}

///|
pub fn VarHeightIndex::new(
  total_rows : Int32,
  initial_est_pt~ : Double = 40.0,
) -> VarHeightIndex {
  let n = if total_rows > 0 { total_rows } else { 0 }
  let init_q = vl_quantize_est_pt(initial_est_pt)
  {
    len: n,
    initial_est_q: init_q,
    measured_count: 0,
    measured_sum_q: 0L,
    root: -1,
    n_row: [],
    n_val: [],
    n_cnt: [],
    n_sum: [],
    n_h: [],
    n_l: [],
    n_r: [],
  }
}

///|
pub fn VarHeightIndex::len(self : VarHeightIndex) -> Int32 {
  self.len
}

///|
pub fn VarHeightIndex::measured_count(self : VarHeightIndex) -> Int32 {
  self.measured_count
}

///|
pub fn VarHeightIndex::est_q(self : VarHeightIndex) -> Int64 {
  if self.measured_count > 0 && self.measured_sum_q > 0L {
    let avg = self.measured_sum_q / self.measured_count.to_int64()
    if avg >= 1L {
      avg
    } else {
      1L
    }
  } else {
    self.initial_est_q
  }
}

///|
pub fn VarHeightIndex::est_pt(self : VarHeightIndex) -> Double {
  self.est_q().to_double() / vl_q_scale
}

///|
fn VarHeightIndex::avl_find(self : VarHeightIndex, row : Int32) -> Int32 {
  let mut u = self.root
  while u >= 0 {
    let r = self.n_row[u]
    if row == r {
      return u
    } else if row < r {
      u = self.n_l[u]
    } else {
      u = self.n_r[u]
    }
  }
  -1
}

///|
pub fn VarHeightIndex::is_measured(self : VarHeightIndex, row : Int32) -> Bool {
  row >= 0 && row < self.len && self.avl_find(row) >= 0
}

///|
pub fn VarHeightIndex::row_h_q(self : VarHeightIndex, row : Int32) -> Int64 {
  if row < 0 || row >= self.len {
    return 0L
  }
  let u = self.avl_find(row)
  if u >= 0 {
    return self.n_val[u]
  }
  self.est_q()
}

///|
pub fn VarHeightIndex::row_h_pt(self : VarHeightIndex, row : Int32) -> Double {
  self.row_h_q(row).to_double() / vl_q_scale
}

///|
fn VarHeightIndex::avl_alloc(
  self : VarHeightIndex,
  row : Int32,
  val_q : Int64,
) -> Int32 {
  let idx = self.n_row.length()
  self.n_row.push(row)
  self.n_val.push(val_q)
  self.n_cnt.push(1)
  self.n_sum.push(val_q)
  self.n_h.push(1)
  self.n_l.push(-1)
  self.n_r.push(-1)
  idx
}

///|
fn VarHeightIndex::avl_pull(self : VarHeightIndex, u : Int32) -> Unit {
  let l = self.n_l[u]
  let r = self.n_r[u]
  let lh = if l >= 0 { self.n_h[l] } else { 0 }
  let rh = if r >= 0 { self.n_h[r] } else { 0 }
  let lc = if l >= 0 { self.n_cnt[l] } else { 0 }
  let rc = if r >= 0 { self.n_cnt[r] } else { 0 }
  let ls = if l >= 0 { self.n_sum[l] } else { 0L }
  let rs = if r >= 0 { self.n_sum[r] } else { 0L }
  self.n_h[u] = (if lh > rh { lh } else { rh }) + 1
  self.n_cnt[u] = 1 + lc + rc
  self.n_sum[u] = self.n_val[u] + ls + rs
}

///|
fn VarHeightIndex::avl_bf(self : VarHeightIndex, u : Int32) -> Int32 {
  let l = self.n_l[u]
  let r = self.n_r[u]
  let lh = if l >= 0 { self.n_h[l] } else { 0 }
  let rh = if r >= 0 { self.n_h[r] } else { 0 }
  lh - rh
}

///|
fn VarHeightIndex::avl_rot_right(self : VarHeightIndex, y : Int32) -> Int32 {
  let x = self.n_l[y]
  let t2 = self.n_r[x]
  self.n_r[x] = y
  self.n_l[y] = t2
  self.avl_pull(y)
  self.avl_pull(x)
  x
}

///|
fn VarHeightIndex::avl_rot_left(self : VarHeightIndex, x : Int32) -> Int32 {
  let y = self.n_r[x]
  let t2 = self.n_l[y]
  self.n_l[y] = x
  self.n_r[x] = t2
  self.avl_pull(x)
  self.avl_pull(y)
  y
}

///|
fn VarHeightIndex::avl_rebalance(self : VarHeightIndex, u : Int32) -> Int32 {
  self.avl_pull(u)
  let bf = self.avl_bf(u)
  if bf > 1 {
    let l = self.n_l[u]
    if self.avl_bf(l) < 0 {
      self.n_l[u] = self.avl_rot_left(l)
    }
    return self.avl_rot_right(u)
  }
  if bf < -1 {
    let r = self.n_r[u]
    if self.avl_bf(r) > 0 {
      self.n_r[u] = self.avl_rot_right(r)
    }
    return self.avl_rot_left(u)
  }
  u
}

///|
fn VarHeightIndex::avl_insert(
  self : VarHeightIndex,
  u : Int32,
  row : Int32,
  val_q : Int64,
) -> (Int32, Bool) {
  if u < 0 {
    let idx = self.avl_alloc(row, val_q)
    self.measured_count = self.measured_count + 1
    self.measured_sum_q = self.measured_sum_q + val_q
    return (idx, true)
  }
  let r = self.n_row[u]
  if row == r {
    let old = self.n_val[u]
    if old == val_q {
      return (u, false)
    }
    self.n_val[u] = val_q
    self.measured_sum_q = self.measured_sum_q + (val_q - old)
    self.avl_pull(u)
    return (u, true)
  }
  if row < r {
    let (nl, changed) = self.avl_insert(self.n_l[u], row, val_q)
    self.n_l[u] = nl
    if changed {
      (self.avl_rebalance(u), true)
    } else {
      (u, false)
    }
  } else {
    let (nr, changed) = self.avl_insert(self.n_r[u], row, val_q)
    self.n_r[u] = nr
    if changed {
      (self.avl_rebalance(u), true)
    } else {
      (u, false)
    }
  }
}

///|
fn VarHeightIndex::avl_build_sorted(
  self : VarHeightIndex,
  rows : Array[Int32],
  vals : Array[Int64],
  lo : Int32,
  hi : Int32,
) -> Int32 {
  if lo >= hi {
    return -1
  }
  let mid = lo + (hi - lo) / 2
  let u = self.avl_alloc(rows[mid], vals[mid])
  self.n_l[u] = self.avl_build_sorted(rows, vals, lo, mid)
  self.n_r[u] = self.avl_build_sorted(rows, vals, mid + 1, hi)
  self.avl_pull(u)
  u
}

///|
/// Exact prefix height in 1/64-pt units for rows `[0, row)` in O(log M).
pub fn VarHeightIndex::prefix_q(self : VarHeightIndex, row : Int32) -> Int64 {
  let r = if row <= 0 { 0 } else if row > self.len { self.len } else { row }
  if r == 0 {
    return 0L
  }
  let mut u = self.root
  let mut cnt_lt = 0
  let mut sum_lt = 0L
  while u >= 0 {
    let nr = self.n_row[u]
    if nr < r {
      let l = self.n_l[u]
      cnt_lt = cnt_lt + 1 + (if l >= 0 { self.n_cnt[l] } else { 0 })
      sum_lt = sum_lt +
        self.n_val[u] +
        (if l >= 0 { self.n_sum[l] } else { 0L })
      u = self.n_r[u]
    } else {
      u = self.n_l[u]
    }
  }
  (r.to_int64() - cnt_lt.to_int64()) * self.est_q() + sum_lt
}

///|
pub fn VarHeightIndex::prefix_pt(self : VarHeightIndex, row : Int32) -> Double {
  self.prefix_q(row).to_double() / vl_q_scale
}

///|
/// Total list height in 1/64-pt units in O(1).
pub fn VarHeightIndex::total_h_q(self : VarHeightIndex) -> Int64 {
  (self.len.to_int64() - self.measured_count.to_int64()) * self.est_q() +
  self.measured_sum_q
}

///|
pub fn VarHeightIndex::total_h_pt(self : VarHeightIndex) -> Double {
  self.total_h_q().to_double() / vl_q_scale
}

///|
/// O(log M) sparse order-statistic descent returning the largest row `r` in `[0, len - 1]`
/// with `prefix_q(r) <= y_q`.
pub fn VarHeightIndex::row_at_y_q(self : VarHeightIndex, y_q : Int64) -> Int32 {
  let n = self.len
  if n <= 1 || y_q <= 0L {
    return 0
  }
  let eq = self.est_q()
  let mut u = self.root
  let mut base_cnt = 0
  let mut base_sum = 0L
  let mut low_r = 0
  let mut high_r = n
  let mut pref_low = 0L
  while u >= 0 {
    let l = self.n_l[u]
    let lc = if l >= 0 { self.n_cnt[l] } else { 0 }
    let ls = if l >= 0 { self.n_sum[l] } else { 0L }
    let r = self.n_row[u]
    let cnt_before = base_cnt + lc
    let sum_before = base_sum + ls
    let pref_before = (r.to_int64() - cnt_before.to_int64()) * eq + sum_before
    let pref_after = pref_before + self.n_val[u]
    if y_q < pref_before {
      high_r = r
      u = l
    } else if y_q < pref_after {
      return r
    } else {
      base_cnt = cnt_before + 1
      base_sum = sum_before + self.n_val[u]
      low_r = r + 1
      pref_low = pref_after
      u = self.n_r[u]
    }
  }
  if low_r >= n {
    return n - 1
  }
  let extra = if y_q > pref_low { (y_q - pref_low) / eq } else { 0L }
  let max_in_gap = (if high_r < n { high_r } else { n }) - 1
  let cand = low_r.to_int64() + extra
  if cand >= max_in_gap.to_int64() {
    max_in_gap
  } else {
    cand.to_int()
  }
}

///|
pub fn VarHeightIndex::row_at_y(self : VarHeightIndex, y_pt : Double) -> Int32 {
  if self.len <= 1 ||
    y_pt.is_nan() ||
    (y_pt.is_inf() && y_pt < 0.0) ||
    y_pt <= 0.0 {
    return 0
  }
  if y_pt.is_inf() && y_pt > 0.0 {
    return self.len - 1
  }
  let y_q = (y_pt * vl_q_scale).floor().to_int64()
  self.row_at_y_q(y_q)
}

///|
/// Record a measured row height in O(log M) time and O(1) space (zero prefix materialization).
/// Returns `true` iff the quantized height changed.
pub fn VarHeightIndex::set_measured(
  self : VarHeightIndex,
  row : Int32,
  h_pt : Double,
) -> Bool {
  if row < 0 || row >= self.len {
    return false
  }
  let q = vl_quantize_pt(h_pt)
  let (next_root, changed) = self.avl_insert(self.root, row, q)
  self.root = next_root
  changed
}

///|
/// O(1) batch tail append fast path: unmeasured tail rows remain implicit with zero allocation.
pub fn VarHeightIndex::push(self : VarHeightIndex, count : Int32) -> Unit {
  if count <= 0 {
    return
  }
  self.len = self.len + count
}

///|
/// Structural splice at `[pos, pos + del)` replacing with `ins` unmeasured rows:
/// - O(1) when empty, O(log M) when strictly past the highest measured row.
/// - O(M) balanced rebuild over ONLY the `M` measured rows otherwise (never touches unmeasured rows).
pub fn VarHeightIndex::splice(
  self : VarHeightIndex,
  pos : Int32,
  del : Int32,
  ins : Int32,
) -> Unit {
  let p = if pos < 0 { 0 } else if pos > self.len { self.len } else { pos }
  let d = if del < 0 {
    0
  } else if del > self.len - p {
    self.len - p
  } else {
    del
  }
  let k = if ins > 0 { ins } else { 0 }
  if d == 0 && k == 0 {
    return
  }
  let new_len = self.len - d + k
  if self.root < 0 {
    self.len = new_len
    return
  }
  // Check highest measured row along right spine in O(log M).
  let mut max_u = self.root
  while self.n_r[max_u] >= 0 {
    max_u = self.n_r[max_u]
  }
  if p > self.n_row[max_u] {
    self.len = new_len
    return
  }
  // Iterative in-order collect of surviving shifted measured rows in O(M).
  let rows : Array[Int32] = Array(capacity=self.measured_count)
  let vals : Array[Int64] = Array(capacity=self.measured_count)
  let stack : Array[Int32] = []
  let mut cur = self.root
  let mut next_sum = 0L
  let shift = k - d
  while cur >= 0 || !stack.is_empty() {
    while cur >= 0 {
      stack.push(cur)
      cur = self.n_l[cur]
    }
    let u = stack.pop().unwrap()
    let r = self.n_row[u]
    let v = self.n_val[u]
    if r < p {
      rows.push(r)
      vals.push(v)
      next_sum = next_sum + v
    } else if r >= p + d {
      rows.push(r + shift)
      vals.push(v)
      next_sum = next_sum + v
    }
    cur = self.n_r[u]
  }
  self.len = new_len
  self.measured_count = rows.length()
  self.measured_sum_q = next_sum
  self.n_row = []
  self.n_val = []
  self.n_cnt = []
  self.n_sum = []
  self.n_h = []
  self.n_l = []
  self.n_r = []
  self.root = self.avl_build_sorted(rows, vals, 0, rows.length())
}

///|
/// Reset index to `total_rows` unmeasured rows in O(1) (preserving `initial_est_q`).
pub fn VarHeightIndex::reset(self : VarHeightIndex, total_rows : Int32) -> Unit {
  let n = if total_rows > 0 { total_rows } else { 0 }
  self.len = n
  self.measured_count = 0
  self.measured_sum_q = 0L
  self.root = -1
  self.n_row = []
  self.n_val = []
  self.n_cnt = []
  self.n_sum = []
  self.n_h = []
  self.n_l = []
  self.n_r = []
}

///|
/// Compute the pixel-overscan row window `(first_row, end_row_exclusive)` covering
/// `[scroll_y_pt - overscan_pt, scroll_y_pt + viewport_h_pt + overscan_pt]` in O(log cap).
pub fn VarHeightIndex::visible_window(
  self : VarHeightIndex,
  scroll_y_pt : Double,
  viewport_h_pt : Double,
  overscan_pt~ : Double = 240.0,
) -> (Int32, Int32) {
  if self.len <= 0 {
    return (0, 0)
  }
  let sy = if scroll_y_pt.is_nan() || scroll_y_pt.is_inf() || scroll_y_pt < 0.0 {
    0.0
  } else {
    scroll_y_pt
  }
  let vh = if viewport_h_pt.is_nan() ||
    viewport_h_pt.is_inf() ||
    viewport_h_pt < 0.0 {
    0.0
  } else {
    viewport_h_pt
  }
  let os = if overscan_pt.is_nan() || overscan_pt.is_inf() || overscan_pt < 0.0 {
    0.0
  } else {
    overscan_pt
  }
  let top_y = max_d(0.0, sy - os)
  let bot_y = sy + vh + os
  let first = self.row_at_y(top_y)
  let last = self.row_at_y(bot_y)
  let end_excl = if last + 1 <= self.len { last + 1 } else { self.len }
  (first, if end_excl < first { first } else { end_excl })
}

///|
/// Encode a variable-height VirtualList scroll offset `sy` into `(first_row, offset_in_row)`
/// for `PersistSlice` serialization (`row_h_bits == 0UL` sentinel, `docs/phase3-spec.md` §3.2.3).
pub fn encode_vl_anchor_var(
  sy : Double,
  index : VarHeightIndex,
) -> (Int32, Double) {
  let sy_c = if sy.is_nan() || sy.is_inf() || sy <= 0.0 { 0.0 } else { sy }
  if index.len <= 0 {
    return (0, 0.0)
  }
  let row = index.row_at_y(sy_c)
  let pref = index.prefix_pt(row)
  let off = if sy_c > pref { sy_c - pref } else { 0.0 }
  (row, off)
}

///|
/// Decode a variable-height `VirtualListAnchor` (`row_h_bits == 0UL`) against `index`.
pub fn decode_vl_anchor_var(
  first_row : Int32,
  offset_bits : UInt64,
  index : VarHeightIndex,
) -> Double {
  if index.len <= 0 {
    return 0.0
  }
  let row = if first_row < 0 {
    0
  } else if first_row >= index.len {
    index.len - 1
  } else {
    first_row
  }
  let raw_off = offset_bits.reinterpret_as_double()
  let safe_off = if raw_off.is_nan() || raw_off.is_inf() || raw_off < 0.0 {
    0.0
  } else {
    let rh = index.row_h_pt(row)
    if rh > 0.0 && raw_off > rh {
      rh
    } else {
      raw_off
    }
  }
  index.prefix_pt(row) + safe_off
}

///|
/// Runtime-only single writer for variable-height VirtualList geometry on `Scene`
/// (`docs/phase3-spec.md` §3.2.1), updating `vl_total_rows`, `vl_first_row`,
/// `vl_origin_d`, and `vl_total_h_d` without invalidating `measure_cache`.
pub fn Scene::set_var_vl_metrics(
  self : Scene,
  id : StableId,
  total_rows : Int32,
  first_row : Int32,
  origin_d : Double,
  total_h_d : Double,
) -> Unit {
  if !self.is_valid(id) {
    return
  }
  let slot = id.idx
  if (self.control_flags[slot] & ctrl_virtual_list) == 0U ||
    self.vl_row_h[slot] > 0.0 {
    return
  }
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  let safe_first = if first_row > 0 { first_row } else { 0 }
  let safe_origin = max_d(0.0, sanitize_double(origin_d))
  let safe_total_h = max_d(0.0, sanitize_double(total_h_d))
  let old_origin = self.vl_origin_d[slot]
  let old_total_h = self.vl_total_h_d[slot]
  let changed = self.vl_total_rows[slot] != safe_total ||
    self.vl_first_row[slot] != safe_first ||
    old_origin != safe_origin ||
    old_total_h != safe_total_h
  self.vl_total_rows[slot] = safe_total
  self.vl_first_row[slot] = safe_first
  self.vl_origin_d[slot] = safe_origin
  self.vl_total_h_d[slot] = safe_total_h
  if changed {
    // Re-clamp existing scroll_y against updated total_h_d without clearing inertia.
    let (_, max_sy) = self.max_scroll_d(slot)
    let clamped_sy = self.scroll_y[slot].clamp(min=0.0, max=max_sy)
    if clamped_sy != self.scroll_y[slot] {
      self.scroll_y[slot] = clamped_sy
      self.dirty = self.dirty | dirty_scroll | dirty_paint | dirty_hit
    } else {
      self.dirty = self.dirty | dirty_paint | dirty_hit
    }
    self.mutated_since_accept = true
  }
}

///|
/// Record mounted rows' indexed heights on `SceneColdState` so `audit_scene_ext` can verify
/// `|measured_h - indexed_h| <= 0.5 pt` (`docs/phase3-spec.md` §3.2.3).
pub fn Scene::set_var_vl_indexed_heights(
  self : Scene,
  id : StableId,
  heights : Array[Float],
) -> Unit {
  if !self.is_valid(id) {
    return
  }
  let cold = self.ensure_cold()
  cold.var_vl_indexed_heights[pack_stable_id(id)] = heights
}

///|
/// Sweep stale or non-var-VL entries from `SceneColdState.var_vl_indexed_heights`
/// so unmount/remount cycles never accumulate dead per-generation audit records.
pub fn Scene::prune_var_vl_indexed_heights(self : Scene) -> Unit {
  match self.cold {
    Some(cold) if !cold.var_vl_indexed_heights.is_empty() => {
      let dead : Array[UInt64] = []
      cold.var_vl_indexed_heights.each(fn(pk, _) {
        let idx = (pk & 0xFFFF_FFFFUL).to_uint().reinterpret_as_int()
        let gen = (pk >> 32).to_uint()
        let keep = idx >= 0 &&
          idx < self.alive.length() &&
          self.alive[idx] &&
          self.slot_gen[idx] == gen &&
          (self.control_flags[idx] & ctrl_virtual_list) != 0U &&
          self.vl_row_h[idx] == 0.0
        if !keep {
          dead.push(pk)
        }
      })
      for pk in dead {
        cold.var_vl_indexed_heights.remove(pk)
      }
    }
    _ => ()
  }
}

///|
/// Return laid-out `(StableId, height_pt)` of every mounted child row of a variable-height VL
/// in exact DOM sibling order.
pub fn Scene::var_vl_child_heights(
  self : Scene,
  id : StableId,
) -> Array[(StableId, Float)] {
  let out : Array[(StableId, Float)] = []
  if !self.is_valid(id) {
    return out
  }
  let slot = id.idx
  let mut c = self.first_child[slot]
  while c >= 0 {
    if self.alive[c] {
      let cid : StableId = { idx: c, gen: self.slot_gen[c], }
      out.push((cid, self.rects[c].h))
    }
    c = self.next_sibling[c]
  }
  out
}

///|
/// Read-only variable-height VirtualList state `(total_rows, first_row, origin_d, total_h_d, mounted_count)`.
pub fn Scene::var_vl_state(
  self : Scene,
  id : StableId,
) -> (Int32, Int32, Double, Double, Int32)? {
  if !self.is_valid(id) {
    return None
  }
  let slot = id.idx
  if (self.control_flags[slot] & ctrl_virtual_list) == 0U ||
    self.vl_row_h[slot] > 0.0 {
    return None
  }
  let mut mounted = 0
  let mut c = self.first_child[slot]
  while c >= 0 {
    mounted = mounted + 1
    c = self.next_sibling[c]
  }
  Some(
    (
      self.vl_total_rows[slot],
      self.vl_first_row[slot],
      self.vl_origin_d[slot],
      self.vl_total_h_d[slot],
      mounted,
    ),
  )
}

///|
/// True iff `id` is a live variable-height VirtualList ready for PersistSlice anchor restore.
pub fn Scene::var_vl_restore_ready(self : Scene, id : StableId) -> Bool {
  if !self.is_valid(id) {
    return false
  }
  let slot = id.idx
  (self.control_flags[slot] & ctrl_virtual_list) != 0U &&
  self.vl_row_h[slot] == 0.0 &&
  self.vl_total_rows[slot] > 0 &&
  self.rects[slot].h > 0.0
}

///|
/// Collect all live variable-height VirtualList `StableId`s (`ctrl_virtual_list != 0 && vl_row_h == 0.0`).
pub fn Scene::collect_var_vl_ids(self : Scene) -> Array[StableId] {
  let out : Array[StableId] = []
  for i = 0; i < self.alive.length(); i = i + 1 {
    if self.alive[i] &&
      (self.control_flags[i] & ctrl_virtual_list) != 0U &&
      self.vl_row_h[i] == 0.0 {
      out.push({ idx: i, gen: self.slot_gen[i], })
    }
  }
  out
}

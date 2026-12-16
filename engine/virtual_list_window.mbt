///|
/// Engine-owned VirtualList window commit, diagnostics and reveal geometry (ADR-4, D2 + D11).
///
/// Before this, a frontend had to set `vl_meta` on the container and mount the matching row
/// children as two independent steps: landing one frame apart silently misplaced every row by
/// a whole bucket. `set_virtual_list_window` validates the whole window first and commits the
/// metadata and the row children together or not at all, and `reveal_virtual_list_row` makes
/// the engine the single source of the minimal-scroll formula that keyboard navigation needs.

///|
/// One fixed-row-height VirtualList window: the row geometry, the total row count, and which
/// slice of it is currently mounted.
#derive(Eq, Debug)
pub(all) struct VirtualListWindowSpec {
  row_h_pt : Double
  total_rows : Int32
  first_row : Int32
  bucket_h_pt : Double
  rendered_bucket : Int32
}

///|
/// Structured VirtualList contract violation. A frontend never gets a silently misplaced
/// window: it gets one of these back instead.
#derive(Eq, Debug)
pub(all) enum VirtualListDefect {
  /// `list_id` is dead, or a row id is dead, duplicated, an ancestor of the list, or
  /// already attached to a different parent.
  InvalidListNode
  NonPositiveRowHeight(Double)
  NonPositiveBucketHeight(Double)
  NegativeFirstRow(Int32)
  /// `(first_row, total_rows)` — the window starts past the end of the data.
  FirstRowPastTotal(Int32, Int32)
  /// `(mounted_children, total_rows - first_row)` — more rows mounted than remain.
  MountedExceedsRemaining(Int32, Int32)
  /// `(mounted_children)` — rows are wrapped in a container instead of being direct
  /// children, so the engine's `first_child` row walk sees one node where it needs many.
  NonDirectRowWrapperSuspected(Int32)
  /// `(rendered_bucket, first_row)` — the bucket the frontend claims to have rendered does
  /// not overlap the mounted row window.
  BucketWindowMismatch(Int32, Int32)
}

///|
fn vl_bad_double(v : Double) -> Bool {
  v.is_nan() || v.is_inf() || v <= 0.0
}

///|
/// Half-open data-row interval `[first, end)` covered by `rendered_bucket`, clamped into
/// `[0, total_rows]`.
///
/// A bucket is normally several rows tall, so the mounted window is a legal subrange of it
/// rather than a range starting exactly where the bucket does. Overscan windows start mid
/// bucket by design, which is why the window check intersects this interval instead of
/// asking whether the bucket's first row is the window's first row.
fn vl_bucket_row_span(spec : VirtualListWindowSpec) -> (Int32, Int32) {
  let total = if spec.total_rows > 0 { spec.total_rows } else { 0 }
  let total_d = total.to_double()
  let rows_per_bucket = spec.bucket_h_pt / spec.row_h_pt
  let bucket = spec.rendered_bucket.to_double()
  // Clamped in `Double` so a bucket index large enough to overflow `Int32` still lands on
  // `total` instead of wrapping into the window.
  let first_d = (bucket * rows_per_bucket).floor()
  let end_d = ((bucket + 1.0) * rows_per_bucket).ceil()
  let first = if first_d <= 0.0 {
    0
  } else if first_d >= total_d {
    total
  } else {
    first_d.to_int()
  }
  let mut end = if end_d <= 0.0 {
    0
  } else if end_d >= total_d {
    total
  } else {
    end_d.to_int()
  }
  if end < first + 1 {
    end = first + 1
  }
  (first, end)
}

///|
/// Shared window arithmetic checks for both the atomic commit and the read-only audit.
/// `mounted` is the number of direct row children the window claims.
fn vl_check_spec(
  spec : VirtualListWindowSpec,
  mounted : Int32,
  out : Array[VirtualListDefect],
) -> Unit {
  if vl_bad_double(spec.row_h_pt) {
    out.push(NonPositiveRowHeight(spec.row_h_pt))
  }
  if vl_bad_double(spec.bucket_h_pt) {
    out.push(NonPositiveBucketHeight(spec.bucket_h_pt))
  }
  if spec.first_row < 0 {
    out.push(NegativeFirstRow(spec.first_row))
  }
  let total = if spec.total_rows > 0 { spec.total_rows } else { 0 }
  if spec.first_row > total {
    out.push(FirstRowPastTotal(spec.first_row, total))
  }
  if spec.first_row >= 0 && spec.first_row <= total {
    let remaining = total - spec.first_row
    if mounted > remaining {
      out.push(MountedExceedsRemaining(mounted, remaining))
    }
  }
  if spec.rendered_bucket < 0 {
    out.push(BucketWindowMismatch(spec.rendered_bucket, spec.first_row))
  } else if total > 0 &&
    mounted > 0 &&
    !vl_bad_double(spec.row_h_pt) &&
    !vl_bad_double(spec.bucket_h_pt) &&
    spec.first_row >= 0 {
    let (bfirst, bend) = vl_bucket_row_span(spec)
    // Only a genuinely disjoint pair of intervals is a contract violation.
    if bfirst >= spec.first_row + mounted || bend <= spec.first_row {
      out.push(BucketWindowMismatch(spec.rendered_bucket, spec.first_row))
    }
  }
}

///|
/// D2: atomically install `spec` and `row_ids` as `list_id`'s window.
///
/// Every check runs BEFORE the first write, so a rejected window leaves the scene byte-for-byte
/// unchanged. On success the container's `vl_*` columns, its `ctrl_virtual_list` flag and its
/// direct children are committed together, and rows dropped from the previous window are freed
/// exactly as `reconcile` would free them.
pub fn Scene::set_virtual_list_window(
  self : Scene,
  list_id : StableId,
  spec : VirtualListWindowSpec,
  row_ids : Array[StableId],
) -> Result[Unit, VirtualListDefect] {
  guard self.is_valid(list_id) else { return Err(InvalidListNode) }
  let list_slot = list_id.idx
  // A `Text` node has no children to mount rows into, so accepting one would commit a window
  // whose rows can never be walked.
  guard self.kinds[list_slot] is Box else { return Err(InvalidListNode) }
  let defects : Array[VirtualListDefect] = []
  vl_check_spec(spec, row_ids.length(), defects)
  if !defects.is_empty() {
    return Err(defects[0])
  }
  // Rows must be a duplicate-free set of live nodes this list can legally own as DIRECT
  // children; a wrapper or a foreign parent is rejected rather than silently flattened.
  for i = 0; i < row_ids.length(); i = i + 1 {
    let r = row_ids[i]
    guard self.is_valid(r) && r.idx != list_slot else {
      return Err(InvalidListNode)
    }
    guard !self.slot_has_ancestor(list_slot, r.idx) else {
      return Err(InvalidListNode)
    }
    let rp = self.parents[r.idx]
    guard rp < 0 || rp == list_slot else { return Err(InvalidListNode) }
    guard self.root != r else { return Err(InvalidListNode) }
    for j = 0; j < i; j = j + 1 {
      guard row_ids[j].idx != r.idx else { return Err(InvalidListNode) }
    }
  }
  let total = if spec.total_rows > 0 { spec.total_rows } else { 0 }
  self.apply_slot_vl(
    list_slot,
    spec.row_h_pt,
    total,
    spec.first_row,
    spec.bucket_h_pt,
    spec.rendered_bucket,
  )
  self.control_flags[list_slot] = self.control_flags[list_slot] |
    ctrl_virtual_list
  // `replace_children` cannot fail here: the same guards already passed above.
  let _ = self.replace_children(list_id, row_ids)
  self.mark_slot_hit_dirty(list_slot)
  Ok(())
}

///|
/// D2: audit a live VirtualList against the direct-row-child contract, in detection order.
/// An empty result means the window is internally consistent.
pub fn Scene::validate_virtual_list(
  self : Scene,
  list_id : StableId,
) -> Array[VirtualListDefect] {
  let out : Array[VirtualListDefect] = []
  guard self.is_valid(list_id) else {
    out.push(InvalidListNode)
    return out
  }
  let slot = list_id.idx
  if !(self.kinds[slot] is Box) ||
    (self.control_flags[slot] & ctrl_virtual_list) == 0U {
    out.push(InvalidListNode)
    return out
  }
  let mut mounted = 0
  let first = self.first_child[slot]
  let mut c = first
  while c >= 0 {
    mounted = mounted + 1
    c = self.next_sibling[c]
  }
  let spec : VirtualListWindowSpec = {
    row_h_pt: self.vl_row_h[slot],
    total_rows: self.vl_total_rows[slot],
    first_row: self.vl_first_row[slot],
    bucket_h_pt: self.vl_bucket_h[slot],
    rendered_bucket: self.vl_rendered_bucket[slot],
  }
  vl_check_spec(spec, mounted, out)
  // A single mounted node that itself has children, standing in for many rows, is the
  // classic transparent-wrapper mistake.
  if spec.total_rows > 1 &&
    mounted == 1 &&
    first >= 0 &&
    self.first_child[first] >= 0 {
    out.push(NonDirectRowWrapperSuspected(mounted))
  }
  out
}

///|
/// D11: scroll `list_id` by the minimum amount that brings `row_index` fully into view.
///
/// Single source of truth for the keyboard-navigation reveal formula, shared by
/// `element::Runtime`'s `RevealActive` and any fine-grained frontend. Returns `false` when
/// the row is already visible (zero scroll) or the list cannot scroll at all.
pub fn Scene::reveal_virtual_list_row(
  self : Scene,
  list_id : StableId,
  row_index : Int32,
) -> Bool {
  guard self.is_valid(list_id) else { return false }
  let slot = list_id.idx
  let row_h = self.vl_row_h[slot]
  let total = self.vl_total_rows[slot]
  guard row_h > 0.0 && total > 0 else { return false }
  let vh = self.rects[slot].h.to_double()
  guard vh > 0.0 else { return false }
  let row = row_index.clamp(min=0, max=total - 1)
  let row_top = row.to_double() * row_h
  let row_bot = row_top + row_h
  let sy = self.scroll_y[slot]
  let target_sy = if row_top < sy {
    row_top
  } else if row_bot > sy + vh {
    row_bot - vh
  } else {
    return false
  }
  // `apply_scroll_request` owns the clamp, the inertia/settle cancel and the
  // `dirty_scroll | dirty_paint | dirty_hit` marking for every scroll write in the engine.
  self.apply_scroll_request(list_id, self.scroll_x[slot], target_sy)
}

///|
/// First-class fixed-row-height `VirtualList` binding on top of the engine's
/// D2 atomic window commit and D11 reveal geometry.
///
/// The window arithmetic is duplicated here rather than imported from
/// `element/`: this package may only reach the root package and `engine/`, and
/// the formula is four lines of clamped integer maths.
///
/// Mounted rows are DIRECT children of the list node and the metadata lands
/// with them in one `Scene::set_virtual_list_window` call, so the frontend has
/// no way to leave `vl_first_row` and the mounted slice one frame — a whole
/// bucket, 80 pt at a 20 pt pitch — apart from each other.

///|
/// Half-open data-row interval `[first_row, end_row)` covering bucket `bucket`
/// of `stride` rows, the rows the viewport shows, and `overscan` rows on both
/// sides, clamped into `[0, total_rows]`.
pub fn virtual_list_window(
  bucket : Int32,
  total_rows : Int32,
  row_h_pt : Double,
  viewport_h_pt : Double,
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
) -> (Int32, Int32) {
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  if safe_total == 0 {
    return (0, 0)
  }
  let safe_stride = if stride > 0 { stride } else { 1 }
  let safe_overscan = if overscan >= 0 { overscan } else { 0 }
  let safe_bucket = if bucket > 0 { bucket } else { 0 }
  let vis_rows = if row_h_pt > 0.0 && viewport_h_pt > 0.0 {
    (viewport_h_pt / row_h_pt).ceil().to_int()
  } else {
    0
  }
  let base = safe_bucket * safe_stride
  let raw_first = base - safe_overscan
  let first = if raw_first < 0 {
    0
  } else if raw_first > safe_total {
    safe_total
  } else {
    raw_first
  }
  let raw_end = base + safe_stride + vis_rows + safe_overscan
  let end = if raw_end < first {
    first
  } else if raw_end > safe_total {
    safe_total
  } else {
    raw_end
  }
  (first, end)
}

///|
/// Deterministic non-zero key for row `row_idx` of list `list_key`, namespaced
/// so two `VirtualList`s on one `Scene` cannot collide.
pub fn virtual_list_row_key(list_key : UInt64, row_idx : Int32) -> UInt64 {
  let mut h = (list_key ^ 0x9E3779B97F4A7C15UL) +
    (row_idx.reinterpret_as_uint().to_uint64() + 1UL) * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 27)) * 0x94D049BB133111EBUL
  h = h ^ (h >> 31)
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
/// A mounted `VirtualList`: the list node, the rows currently in the window and
/// the geometry the window is derived from.
pub struct VirtualListHandle {
  priv scene : @engine.Scene
  priv owner : Scope
  priv list : NodeHandle
  priv list_key : UInt64
  priv row_h : Double
  priv stride : Int32
  priv overscan : Int32
  priv render_row : (Scope, NodeHandle, Int32) -> Unit
  priv rows : Map[Int32, (Scope, @engine.StableId)]
  priv mut viewport_h : Double
  priv mut total_rows : Int32
  /// Exactly what the engine last accepted, or `None` before the first commit.
  ///
  /// One field, not four: the earlier split into `first_row` / `end_row` /
  /// `bucket` / `committed_total` let a change in any part the no-op test did
  /// not mention — the row count, which `vl_total_h` and so `max_scroll` come
  /// from — drift away from what the engine actually holds.
  priv mut committed : @engine.VirtualListWindowSpec?
  priv committed_rows : Array[@engine.StableId]
  priv mut commits : Int32
  priv mut last_defect : @engine.VirtualListDefect?
}

///|
/// The exact container contract the engine's row walk depends on: a `Column`
/// that starts at the top, clips, and has no padding, border or gap, with its
/// height pinned so `max_scroll` comes from `vl_total_h` and not from content.
fn virtual_list_container_layout(viewport_h_pt : Double) -> @engine.LayoutStyle {
  let vh = Float::from_double(viewport_h_pt)
  {
    ..@engine.LayoutStyle::default()
    .with_h(Pt(vh))
    .with_min_h(Pt(vh))
    .with_max_h(Pt(vh)),
    direction: Column,
    align_items: Stretch,
    justify_content: Start,
    overflow: Clip,
    flex_grow: 0.0,
    flex_shrink: 0.0,
    gap: 0.0,
    pad_l: 0.0,
    pad_r: 0.0,
    pad_t: 0.0,
    pad_b: 0.0,
    border_width: 0.0,
  }
}

///|
/// The exact row contract: an absolutely pinned pitch that cannot shrink and
/// cannot carry margins, so `floor((scroll_y + y - list_top) / row_h)` is the
/// row under a point by construction.
fn virtual_list_row_layout(row_h_pt : Double) -> @engine.LayoutStyle {
  let rh = Float::from_double(row_h_pt)
  {
    ..@engine.LayoutStyle::default()
    .with_h(Pt(rh))
    .with_min_h(Pt(rh))
    .with_max_h(Pt(rh)),
    direction: Column,
    align_items: Stretch,
    justify_content: Start,
    flex_grow: 0.0,
    flex_shrink: 0.0,
    margin_l: 0.0,
    margin_r: 0.0,
    margin_t: 0.0,
    margin_b: 0.0,
  }
}

///|
/// Mounts a `VirtualList` in `parent`'s next child region.
///
/// `total_rows` is read inside the owning effect, so growing or shrinking the
/// data recommits the window; `render_row` fills a row box whose pitch this
/// package has already pinned.
pub fn mount_virtual_list(
  owner : Scope,
  parent : NodeHandle,
  key : UInt64,
  row_h~ : Double,
  viewport_h~ : Double,
  total_rows : () -> Int32,
  render_row : (Scope, NodeHandle, Int32) -> Unit,
  stride~ : Int32 = 4,
  overscan~ : Int32 = 8,
) -> VirtualListHandle {
  let scene = parent.scene()
  let list = NodeHandle::box(
    owner,
    scene,
    key,
    layout=virtual_list_container_layout(viewport_h),
  )
  parent.append(list) |> ignore
  // Focusable so keyboard navigation can own the list; `ctrl_virtual_list` is
  // added by `set_virtual_list_window` itself on every commit.
  scene.set_control_flags(list.id(), @engine.ctrl_focusable) |> ignore
  // From here on the container's children and its height belong to this handle:
  // an outside `append`, `show_in` or `write_layout` would hand
  // `replace_children` a child list the engine's row walk cannot explain.
  list.lock_virtual_list()
  let h : VirtualListHandle = {
    scene,
    owner,
    list,
    list_key: key,
    row_h,
    viewport_h,
    stride: if stride > 0 {
      stride
    } else {
      1
    },
    overscan: if overscan >= 0 {
      overscan
    } else {
      0
    },
    render_row,
    rows: Map([]),
    total_rows: 0,
    committed: None,
    committed_rows: [],
    commits: 0,
    last_defect: None,
  }
  let graph = owner.graph()
  owner.effect(() => {
    let total = total_rows()
    graph.untrack(() => {
      h.total_rows = if total > 0 { total } else { 0 }
      h.apply_bucket(h.rendered_bucket()) |> ignore
    })
  })
  h
}

///|
pub fn VirtualListHandle::id(self : VirtualListHandle) -> @engine.StableId {
  self.list.id()
}

///|
pub fn VirtualListHandle::node(self : VirtualListHandle) -> NodeHandle {
  self.list
}

///|
/// The scope that owns this list and its mounted rows.
pub fn VirtualListHandle::owner(self : VirtualListHandle) -> Scope {
  self.owner
}

///|
/// Rows currently mounted. The peak of this over a scroll run is the slot
/// budget a `VirtualList` actually costs.
pub fn VirtualListHandle::mounted_rows(self : VirtualListHandle) -> Int32 {
  self.rows.length()
}

///|
/// The committed half-open row interval, straight off the accepted spec.
pub fn VirtualListHandle::window(self : VirtualListHandle) -> (Int32, Int32) {
  match self.committed {
    Some(spec) =>
      (spec.first_row, spec.first_row + self.committed_rows.length())
    None => (0, 0)
  }
}

///|
/// The row count the window was last derived from.
pub fn VirtualListHandle::total_rows(self : VirtualListHandle) -> Int32 {
  self.total_rows
}

///|
pub fn VirtualListHandle::rendered_bucket(self : VirtualListHandle) -> Int32 {
  match self.committed {
    Some(spec) => spec.rendered_bucket
    None => 0
  }
}

///|
/// Re-pins the container's height and recommits the window around it.
///
/// The handle is the only writer of a `VirtualList`'s height — `write_layout`
/// refuses on the container — because the height and the mounted row window
/// have to stay one decision.
pub fn VirtualListHandle::set_viewport_h(
  self : VirtualListHandle,
  viewport_h : Double,
) -> Bool {
  guard !self.owner.graph().is_write_gate_closed() else { return false }
  guard self.scene.is_valid(self.list.id()) else { return false }
  guard viewport_h > 0.0 && not_nan_inf(viewport_h) else { return false }
  self.viewport_h = viewport_h
  self.scene.set_layout(
    self.list.id(),
    virtual_list_container_layout(viewport_h),
  )
  |> ignore
  self.apply_bucket(self.rendered_bucket()) |> ignore
  true
}

///|
fn not_nan_inf(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
/// Atomic window commits performed, so a test can prove a converged frame
/// settled in one pass.
pub fn VirtualListHandle::commits(self : VirtualListHandle) -> Int32 {
  self.commits
}

///|
/// The defect the engine returned for the last rejected commit, if any.
pub fn VirtualListHandle::last_defect(
  self : VirtualListHandle,
) -> @engine.VirtualListDefect? {
  self.last_defect
}

///|
/// The id mounted for data row `row_index`, or `None` when it is outside the
/// window.
pub fn VirtualListHandle::row_id(
  self : VirtualListHandle,
  row_index : Int32,
) -> @engine.StableId? {
  match self.rows.get(row_index) {
    Some((_, id)) => Some(id)
    None => None
  }
}

///|
/// Commits the window for `bucket` and reports whether anything moved.
///
/// Rows are built detached, the whole slice lands in one
/// `Scene::set_virtual_list_window`, and only a commit the engine accepted is
/// allowed to dispose the rows that left — a rejected window leaves the scene
/// and this handle exactly as they were.
fn VirtualListHandle::apply_bucket(
  self : VirtualListHandle,
  bucket : Int32,
) -> Bool {
  guard self.scene.is_valid(self.list.id()) else { return false }
  // Normalize the bucket against the CURRENT row count first.
  //
  // `vl_check_spec` rejects a window whose bucket row span does not overlap the
  // mounted slice. A bucket left over from a longer list points past the end of
  // a shorter one, so the shrink that caused it would be refused and the engine
  // would keep the old row count for good. Clamping to `(total - 1) / stride`
  // makes `rendered_bucket * stride < total_rows` true by construction.
  let safe_bucket = if self.total_rows <= 0 {
    0
  } else {
    let max_bucket = (self.total_rows - 1) / self.stride
    bucket.clamp(min=0, max=max_bucket)
  }
  // The container pins `h`, `min_h` and `max_h` to this value with no grow or
  // shrink, so the configured height is also the measured one: `set_viewport_h`
  // is the only thing that moves either.
  let viewport_h = self.viewport_h
  let (first, end) = virtual_list_window(
    safe_bucket,
    self.total_rows,
    self.row_h,
    viewport_h,
    overscan=self.overscan,
    stride=self.stride,
  )
  let spec : @engine.VirtualListWindowSpec = {
    row_h_pt: self.row_h,
    total_rows: self.total_rows,
    first_row: first,
    bucket_h_pt: self.stride.to_double() * self.row_h,
    rendered_bucket: safe_bucket,
  }
  // Compare the WHOLE spec against what the engine accepted, not a hand-picked
  // subset of it.
  if self.committed is Some(prev) &&
    prev == spec &&
    self.committed_rows.length() == end - first {
    return false
  }
  let graph = self.owner.graph()
  // Rows built for this attempt, held aside until the engine accepts them. A
  // refused commit must not leave a half-mounted window behind.
  let created : Array[(Int32, Scope, @engine.StableId)] = []
  let row_ids : Array[@engine.StableId] = []
  for row = first; row < end; row = row + 1 {
    match self.rows.get(row) {
      Some((_, id)) => row_ids.push(id)
      None => {
        let sc = self.owner.child()
        let node = graph.untrack(() => {
          let n = NodeHandle::box(
            sc,
            self.scene,
            virtual_list_row_key(self.list_key, row),
            layout=virtual_list_row_layout(self.row_h),
          )
          // A row is never its own tab stop: the list owns the focus.
          self.scene.set_control_flags(n.id(), @engine.ctrl_none) |> ignore
          (self.render_row)(sc, n, row)
          n
        })
        created.push((row, sc, node.id()))
        row_ids.push(node.id())
      }
    }
  }
  match self.scene.set_virtual_list_window(self.list.id(), spec, row_ids) {
    Err(defect) => {
      self.last_defect = Some(defect)
      // Roll the attempt back whole: dispose every scope this call opened, so
      // a rejected window costs no subscriptions, no scopes and no orphan nodes.
      for entry in created {
        entry.1.dispose()
      }
      false
    }
    Ok(_) => {
      self.last_defect = None
      for entry in created {
        self.rows[entry.0] = (entry.1, entry.2)
      }
      let leaving : Array[Scope] = []
      let dropped : Array[Int32] = []
      for row, entry in self.rows {
        if row < first || row >= end {
          dropped.push(row)
          leaving.push(entry.0)
        }
      }
      for row in dropped {
        self.rows.remove(row)
      }
      for sc in leaving {
        sc.dispose()
      }
      self.committed = Some(spec)
      self.committed_rows.clear()
      for id in row_ids {
        self.committed_rows.push(id)
      }
      self.commits = self.commits + 1
      true
    }
  }
}

///|
/// Pulls the window up to the current `scroll_y` in the same frame.
///
/// `Scene::virtual_list_needs_bucket` is level triggered: it reports a target
/// bucket both when the scroll crossed a bucket and when the mounted slice
/// stopped covering the viewport, which is why this loops instead of applying
/// one bucket. It is bounded, and stops as soon as a commit changes nothing.
pub fn VirtualListHandle::converge(self : VirtualListHandle) -> Int32 {
  if self.owner.graph().is_write_gate_closed() {
    return 0
  }
  let mut passes = 0
  while passes < 4 {
    guard self.scene.virtual_list_needs_bucket(self.list.id()) is Some(target) else {
      break
    }
    if !self.apply_bucket(target) {
      break
    }
    passes = passes + 1
  }
  passes
}

///|
/// D11: scrolls `row_index` into view by the minimum amount and pulls the
/// window along with it, in that order.
///
/// The engine owns the reveal formula, so the scroll offset keyboard navigation
/// produces and the offset the window is derived from are the same number.
pub fn VirtualListHandle::reveal_row(
  self : VirtualListHandle,
  row_index : Int32,
) -> Bool {
  // Scrolling a submitted tree would move rows the host has already encoded.
  guard !self.owner.graph().is_write_gate_closed() else { return false }
  let moved = self.scene.reveal_virtual_list_row(self.list.id(), row_index)
  self.converge() |> ignore
  moved
}

///|
/// The engine's own audit of this list against the direct-row-child contract.
pub fn VirtualListHandle::validate(
  self : VirtualListHandle,
) -> Array[@engine.VirtualListDefect] {
  self.scene.validate_virtual_list(self.list.id())
}

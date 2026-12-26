///|
/// Variable-height `VirtualList`: rows measure themselves, a
/// `VarHeightIndex` keeps their heights (estimated until measured), and the
/// mounted window follows the scroll offset by pixel overscan.
///
/// The list runs as an `ExtPart` of a `WorkbenchExt`, in the frame order of
/// the Elm runtime (`element/runtime.mbt` §3.5):
/// 1. Before layout, the edit log is applied to the index and the scroll
///    anchor remapped through it, so a prepend never moves what is shown.
/// 2. After layout, a pending restore or explicit scroll is applied, then
///    mounted rows are measured, the offset compensated for rows above the
///    viewport that changed height, and the window remounted; a remount asks
///    for one more layout, at most twice a frame.
/// 3. After the last of those layouts, rows it mounted are measured, the
///    offset compensated and the indexed heights published once more,
///    without remounting.
/// 4. Focus and IME follow in the driver.
/// A window still short of the viewport after that asks for another frame.

///|
/// Where the viewport is held while heights and edits move under it.
priv enum VarAnchor {
  /// Row and offset into it.
  Row(Int32, Double)
  /// An absolute offset: a keyless gap in the log, or an explicit scroll.
  Pixel(Double)
  /// A revealed row pinned to the top (`true`) or the bottom.
  Reveal(Int32, Bool)
  /// A restored row and offset; outranks the bottom pin.
  Restore(Int32, Double)
}

///|
/// A scroll asked for between frames, applied after the next layout.
priv enum VarScroll {
  ToRow(Int32, Double)
  ToOffset(Double)
}

///|
/// A mounted variable-height list.
struct VarListHandle {
  scene : @engine.Scene
  owner : Scope
  list : NodeHandle
  list_key : UInt64
  render_row : (Scope, NodeHandle, Int32) -> Unit
  row_key : ((Int32) -> UInt64)?
  anchor_mode : @engine.VarListAnchorMode
  overscan_pt : Double
  index : @engine.VarHeightIndex
  mut hold : (() -> Int32)?
  rows : Map[Int32, (Scope, @engine.StableId)]
  mut viewport_h : Double
  mut total : Int32
  mut log : @engine.VarListEditLog
  mut applied_rev : UInt32
  mut first : Int32
  mut end : Int32
  mut pinned_bottom : Bool
  mut anchor : VarAnchor?
  mut unconverged : Bool
  mut settled_sy : Double
  mut last_row : Int32
  mut last_off : Double
  mut last_content_key : UInt64
  mut pending_scroll : VarScroll?
  mut active_row : Int32
  mut remounts : Int32
  /// The last `after_layout` remounted: its rows are measured by
  /// `finish_layout`.
  mut remounted_pass : Bool
}

///|
fn var_row_layout() -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default()
    .with_w(Pct(100.0))
    .with_h(Auto)
    .with_min_h(Auto)
    .with_max_h(Auto),
    direction: Column,
    align_items: Stretch,
    flex_grow: 0.0,
    flex_shrink: 0.0,
    margin_l: 0.0,
    margin_r: 0.0,
    margin_t: 0.0,
    margin_b: 0.0,
    pad_l: 0.0,
    pad_r: 0.0,
    pad_t: 0.0,
    pad_b: 0.0,
    border_width: 0.0,
  }
}

///|
fn var_list_layout(viewport_h : Double) -> @engine.LayoutStyle {
  let vh = Float::from_double(viewport_h)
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
/// A key for a row wrapper: the row's content key namespaced by the list, so
/// a row keeps its node across inserts above it, else its index.
fn var_row_node_key(list_key : UInt64, content_key : UInt64) -> UInt64 {
  let mut h = (list_key ^ 0x9E3779B97F4A7C15UL) +
    (content_key ^ 0xBF58476D1CE4E5B9UL) * 0x94D049BB133111EBUL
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
fn sane_pt(v : Double, fallback : Double) -> Double {
  if v.is_nan() || v.is_inf() || v < 0.0 {
    fallback
  } else {
    v
  }
}

///|
/// Mounts a variable-height list in `parent` and attaches it to `ext`.
///
/// `total_rows` and `edit_log` are read in the owning effect: a new log
/// revision is replayed against the index before the next layout. Without a
/// matching log entry a change of row count resets the index. `render_row`
/// fills a row wrapper whose height its content decides; `row_key`, when
/// given, keeps a row's node and anchor across structural edits.
pub fn mount_var_list(
  ext : WorkbenchExt,
  owner : Scope,
  parent : NodeHandle,
  key : UInt64,
  viewport_h~ : Double,
  total_rows : () -> Int32,
  render_row : (Scope, NodeHandle, Int32) -> Unit,
  edit_log? : () -> @engine.VarListEditLog,
  initial_est_pt~ : Double = 40.0,
  overscan_pt~ : Double = 240.0,
  anchor_mode~ : @engine.VarListAnchorMode = TopAnchor,
  row_key? : (Int32) -> UInt64,
) -> VarListHandle {
  let scene = parent.scene()
  let vh = sane_pt(viewport_h, 0.0)
  let list = NodeHandle::box(owner, scene, key, layout=var_list_layout(vh))
  parent.append(list) |> ignore
  scene.set_control_flags(
    list.id(),
    @engine.ctrl_focusable | @engine.ctrl_virtual_list,
  )
  |> ignore
  list.lock_virtual_list()
  let h : VarListHandle = {
    scene,
    owner,
    list,
    list_key: key,
    render_row,
    row_key,
    anchor_mode,
    overscan_pt: sane_pt(overscan_pt, 0.0),
    index: @engine.VarHeightIndex::new(0, initial_est_pt~),
    hold: None,
    rows: Map([]),
    viewport_h: vh,
    total: 0,
    log: @engine.VarListEditLog::empty(),
    applied_rev: 0U,
    first: 0,
    end: 0,
    pinned_bottom: anchor_mode is BottomAnchor,
    anchor: None,
    unconverged: false,
    settled_sy: 0.0,
    last_row: 0,
    last_off: 0.0,
    last_content_key: 0UL,
    pending_scroll: None,
    active_row: -1,
    remounts: 0,
    remounted_pass: false,
  }
  let graph = owner.graph()
  let mut first_read = true
  owner.effect(() => {
    let n = total_rows()
    let log = match edit_log {
      Some(f) => f()
      None => @engine.VarListEditLog::empty()
    }
    graph.untrack(() => {
      h.total = if n > 0 { n } else { 0 }
      h.log = log
      if first_read {
        // The log before mount is history: the index starts at its row count.
        first_read = false
        h.applied_rev = log.rev
        h.index.reset(h.total)
      }
      scene.mark_dirty(@engine.dirty_layout)
    })
  })
  ext.attach(
    ExtPart::new(
      before_layout=_ => h.before_layout(),
      after_layout=_ => h.after_layout(),
      finish_layout=_ => h.finish_layout(),
      needs_frame=() => h.unconverged && h.is_live(),
      teardown=() => h.unconverged = false,
    ),
    owner~,
  )
  h
}

///|
fn VarListHandle::is_live(self : VarListHandle) -> Bool {
  self.scene.is_valid(self.list.id())
}

///|
pub fn VarListHandle::id(self : VarListHandle) -> @engine.StableId {
  self.list.id()
}

///|
pub fn VarListHandle::node(self : VarListHandle) -> NodeHandle {
  self.list
}

///|
/// The mounted half-open row interval.
pub fn VarListHandle::window(self : VarListHandle) -> (Int32, Int32) {
  (self.first, self.end)
}

///|
pub fn VarListHandle::total_rows(self : VarListHandle) -> Int32 {
  self.index.len()
}

///|
pub fn VarListHandle::mounted_rows(self : VarListHandle) -> Int32 {
  self.rows.length()
}

///|
/// How many times the mounted window changed.
pub fn VarListHandle::remounts(self : VarListHandle) -> Int32 {
  self.remounts
}

///|
/// The current per-row estimate for unmeasured rows.
pub fn VarListHandle::est_pt(self : VarListHandle) -> Double {
  self.index.est_pt()
}

///|
pub fn VarListHandle::measured_count(self : VarListHandle) -> Int32 {
  self.index.measured_count()
}

///|
/// Top of row `row` in content space, measured rows exact.
pub fn VarListHandle::row_top(self : VarListHandle, row : Int32) -> Double {
  self.index.prefix_pt(row.clamp(min=0, max=self.index.len()))
}

///|
pub fn VarListHandle::row_height(self : VarListHandle, row : Int32) -> Double {
  self.index.row_h_pt(row)
}

///|
pub fn VarListHandle::scroll_y(self : VarListHandle) -> Double {
  match self.scene.scroll_offset_d(self.list.id()) {
    Some((_, sy)) => sy
    None => 0.0
  }
}

///|
/// Whether the list keeps up with growth at the bottom (`BottomAnchor`).
pub fn VarListHandle::pinned_bottom(self : VarListHandle) -> Bool {
  self.pinned_bottom
}

///|
/// Whether the window still falls short of the viewport and the list asks
/// for another frame.
pub fn VarListHandle::is_unconverged(self : VarListHandle) -> Bool {
  self.unconverged
}

///|
/// The id of the wrapper mounted for row `row`, `None` outside the window.
pub fn VarListHandle::row_id(
  self : VarListHandle,
  row : Int32,
) -> @engine.StableId? {
  self.rows.get(row).map(e => e.1)
}

///|
/// The row and offset into it at the top of the viewport, the anchor a
/// persisted list restores to (`engine::encode_vl_anchor_var`).
pub fn VarListHandle::anchor(self : VarListHandle) -> (Int32, Double) {
  if self.index.len() == 0 {
    return (0, 0.0)
  }
  @engine.encode_vl_anchor_var(self.scroll_y(), self.index)
}

///|
/// The content key of the anchor row (`row_key`), `0` without one.
pub fn VarListHandle::anchor_content_key(self : VarListHandle) -> UInt64 {
  match self.row_key {
    Some(f) if self.index.len() > 0 => f(self.anchor().0)
    _ => 0UL
  }
}

///|
/// Scrolls so row `row` starts `offset` above the viewport top, after the
/// next layout. Outranks the bottom pin until the list settles.
pub fn VarListHandle::restore_anchor(
  self : VarListHandle,
  row : Int32,
  offset : Double,
) -> Unit {
  self.pending_scroll = Some(ToRow(row, sane_pt(offset, 0.0)))
  self.scene.mark_dirty(@engine.dirty_scroll)
}

///|
/// Scrolls to an absolute offset after the next layout.
pub fn VarListHandle::scroll_to(self : VarListHandle, offset : Double) -> Unit {
  self.pending_scroll = Some(ToOffset(sane_pt(offset, 0.0)))
  self.scene.mark_dirty(@engine.dirty_scroll)
}

///|
/// Sets the viewport height. A list that is pinned to its bottom stays there.
pub fn VarListHandle::set_viewport_h(
  self : VarListHandle,
  viewport_h : Double,
) -> Bool {
  guard self.is_live() else { return false }
  guard viewport_h > 0.0 && not_nan_inf(viewport_h) else { return false }
  // Asked before the bottom moves away from the offset, which would read as the user's scroll.
  let at_bottom = self.anchor_mode is BottomAnchor &&
    (if self.unconverged {
      self.pinned_bottom
    } else {
      self.scroll_y() >= self.max_sy() - 4.0
    })
  if at_bottom && viewport_h != self.viewport_h && self.pending_scroll is None {
    self.scroll_to(1.0e12)
  }
  self.viewport_h = viewport_h
  self.scene.set_layout(self.list.id(), var_list_layout(viewport_h)) |> ignore
  true
}

///|
/// The active row, `-1` for none.
pub fn VarListHandle::active_row(self : VarListHandle) -> Int32 {
  self.active_row
}

///|
/// Makes `row` the active row and scrolls it into view by the minimum amount:
/// to the top when it starts above the viewport, to the bottom when it ends
/// below. Rows not yet measured are revealed again once they are.
pub fn VarListHandle::set_active_row(self : VarListHandle, row : Int32) -> Bool {
  let n = self.index.len()
  guard n > 0 else { return false }
  let r = row.clamp(min=0, max=n - 1)
  self.active_row = r
  let sy = self.scroll_y()
  let top = self.index.prefix_pt(r)
  let bot = top + self.index.row_h_pt(r)
  let vh = self.viewport_h
  if top < sy {
    self.anchor = Some(Reveal(r, true))
    self.scene.apply_scroll_request(self.list.id(), 0.0, top) |> ignore
  } else if vh > 0.0 && bot > sy + vh {
    self.anchor = Some(Reveal(r, false))
    let y = bot - vh
    self.scene.apply_scroll_request(
      self.list.id(),
      0.0,
      if y > 0.0 {
        y
      } else {
        0.0
      },
    )
    |> ignore
  }
  self.scene.mark_dirty(@engine.dirty_scroll)
  true
}

///|
/// The row a page up (`direction < 0`) or down from the active row lands on:
/// one viewport height away by measured geometry.
pub fn VarListHandle::page_target(
  self : VarListHandle,
  direction : Int32,
) -> Int32 {
  let n = self.index.len()
  guard n > 0 else { return -1 }
  let cur = if self.active_row < 0 {
    0
  } else {
    self.active_row.clamp(min=0, max=n - 1)
  }
  let vh = self.viewport_h
  let y = self.index.prefix_pt(cur)
  let target = if direction < 0 {
    self.index.row_at_y(if y > vh { y - vh } else { 0.0 })
  } else {
    self.index.row_at_y(y + vh)
  }
  // A page always moves at least one row.
  if target == cur {
    (cur + (if direction < 0 { -1 } else { 1 })).clamp(min=0, max=n - 1)
  } else {
    target
  }
}

///|
/// Keyboard navigation of the active row: arrows by one, page keys by a
/// viewport, Home and End to the ends. `true` when the key was a navigation
/// key for a non-empty list.
pub fn VarListHandle::handle_key(self : VarListHandle, ev : KeyInput) -> Bool {
  let n = self.index.len()
  guard n > 0 else { return false }
  let cur = self.active_row
  let target = if ev.key_code == @engine.vk_down {
    if cur < 0 {
      0
    } else {
      cur + 1
    }
  } else if ev.key_code == @engine.vk_up {
    if cur < 0 {
      0
    } else {
      cur - 1
    }
  } else if ev.key_code == @engine.vk_page_down {
    self.page_target(1)
  } else if ev.key_code == @engine.vk_page_up {
    self.page_target(-1)
  } else if ev.key_code == @engine.vk_home {
    0
  } else if ev.key_code == @engine.vk_end {
    n - 1
  } else {
    return false
  }
  self.set_active_row(target)
}

///|
fn VarListHandle::max_sy(self : VarListHandle) -> Double {
  let total_h = self.index.total_h_pt()
  if total_h > self.viewport_h {
    total_h - self.viewport_h
  } else {
    0.0
  }
}

///|
fn clamp_anchor_off(off : Double, rh : Double) -> Double {
  if off.is_nan() || off.is_inf() || off <= 0.0 || rh <= 0.0 {
    return 0.0
  }
  if off >= rh {
    if rh > 0.015625 {
      rh - 0.015625
    } else {
      0.0
    }
  } else {
    off
  }
}

///|
/// The offset the current anchor holds the viewport at.
fn VarListHandle::target_sy(self : VarListHandle, cur_sy : Double) -> Double {
  let n = self.index.len()
  let bottom = self.anchor_mode is BottomAnchor && self.pinned_bottom
  match self.anchor {
    Some(Restore(rr, ro)) if n > 0 => {
      let r = rr.clamp(min=0, max=n - 1)
      self.index.prefix_pt(r) + clamp_anchor_off(ro, self.index.row_h_pt(r))
    }
    Some(Reveal(rr, top)) if n > 0 => {
      let r = rr.clamp(min=0, max=n - 1)
      let rtop = self.index.prefix_pt(r)
      let rbot = rtop + self.index.row_h_pt(r)
      if top {
        rtop
      } else if rbot > self.viewport_h {
        rbot - self.viewport_h
      } else {
        0.0
      }
    }
    _ if bottom => self.max_sy()
    Some(Pixel(px)) => px
    Some(Row(ar, ao)) if n > 0 => {
      let r = ar.clamp(min=0, max=n - 1)
      self.index.prefix_pt(r) + clamp_anchor_off(ao, self.index.row_h_pt(r))
    }
    _ => cur_sy
  }
}

///|
fn VarListHandle::publish_metrics(self : VarListHandle) -> Unit {
  let first = self.first.clamp(min=0, max=self.index.len())
  self.scene.set_var_vl_metrics(
    self.list.id(),
    self.index.len(),
    first,
    self.index.prefix_pt(first),
    self.index.total_h_pt(),
  )
}

///|
/// Step 1: replays the edit log into the index and remaps the anchor through
/// it.
fn VarListHandle::before_layout(self : VarListHandle) -> Unit {
  self.remounted_pass = false
  guard self.is_live() else { return }
  let sy = self.scroll_y()
  if !self.unconverged {
    self.anchor = None
  } else if (sy - self.settled_sy).abs() > 0.0001 {
    // The user scrolled while the list was still converging.
    self.anchor = None
    self.unconverged = false
  }
  let pre_max = self.max_sy()
  if self.anchor_mode is BottomAnchor {
    if !self.unconverged {
      if self.pinned_bottom {
        if sy < pre_max - 4.0 {
          self.pinned_bottom = false
        }
      } else if sy >= pre_max - 4.0 {
        self.pinned_bottom = true
      }
    }
  } else {
    self.pinned_bottom = false
  }
  let (cur_row, cur_off) = if self.index.len() > 0 {
    let r = self.index.row_at_y(sy)
    let p = self.index.prefix_pt(r)
    (r, if sy > p { sy - p } else { 0.0 })
  } else {
    (0, 0.0)
  }
  let log = self.log
  let mut remapped : VarAnchor? = None
  // Mounted rows follow their records through splices; a reset drops them.
  let mut drop_rows = false
  let mut shifted = false
  if log.rev != self.applied_rev {
    let missed = log.rev - self.applied_rev
    let kept = log.edits.length()
    if missed > 0U && missed <= kept.reinterpret_as_uint() {
      let mut a_row = cur_row
      let mut a_off = cur_off
      let mut valid = self.index.len() > 0
      for i = kept - missed.reinterpret_as_int(); i < kept; i = i + 1 {
        match log.edits[i] {
          Append(cnt) => self.index.push(cnt)
          Splice(pos, del, ins) => {
            let old_n = self.index.len()
            let p = pos.clamp(min=0, max=old_n)
            let d = del.clamp(min=0, max=old_n - p)
            let k = if ins > 0 { ins } else { 0 }
            if valid && a_row >= p {
              if a_row >= p + d {
                a_row = a_row - d + k
              } else {
                let next_n = old_n - d + k
                a_row = if next_n > 0 {
                  p.clamp(min=0, max=next_n - 1)
                } else {
                  0
                }
                a_off = 0.0
              }
            }
            self.index.splice(p, d, k)
            if d > 0 || k > 0 {
              self.shift_rows(p, d, k)
              shifted = true
            }
          }
          Reset(tot) => {
            self.index.reset(tot)
            valid = false
            drop_rows = true
          }
        }
      }
      self.applied_rev = log.rev
      if self.index.len() != self.total {
        self.index.reset(self.total)
        valid = false
        drop_rows = true
      }
      remapped = if valid && self.index.len() > 0 {
        Some(Row(a_row.clamp(min=0, max=self.index.len() - 1), a_off))
      } else {
        Some(Pixel(sy))
      }
    } else {
      // Edits fell out of the kept history: rebuild, and find the anchor row
      // again by its content key when there is one.
      self.index.reset(self.total)
      self.applied_rev = log.rev
      drop_rows = true
      remapped = Some(Pixel(sy))
      if self.row_key is Some(rk) &&
        self.last_content_key != 0UL &&
        self.total > 0 {
        let ck = self.last_content_key
        let lo = (self.last_row - 2048).clamp(min=0, max=self.total - 1)
        let hi = (self.last_row + 2048).clamp(min=0, max=self.total - 1)
        let mut found = -1
        for r = lo; r <= hi; r = r + 1 {
          if rk(r) == ck {
            found = r
            break
          }
        }
        if found < 0 {
          for r = 0; r < self.total; r = r + 1 {
            if rk(r) == ck {
              found = r
              break
            }
          }
        }
        if found >= 0 {
          remapped = Some(Row(found, self.last_off))
        }
      }
    }
  } else if self.index.len() != self.total {
    self.index.reset(self.total)
    drop_rows = true
    remapped = Some(Pixel(sy))
  }
  if drop_rows {
    self.remap_rows()
  } else if shifted {
    // Kept rows are re-laid in order by the mount below.
    self.first = 0
    self.end = 0
  }
  let n = self.index.len()
  self.active_row = if n == 0 || self.active_row < 0 {
    -1
  } else if self.active_row >= n {
    n - 1
  } else {
    self.active_row
  }
  self.publish_metrics()
  guard remapped is Some(anc) else { return }
  self.unconverged = false
  if self.anchor_mode is BottomAnchor && self.pinned_bottom {
    self.anchor = None
    self.scene.set_scroll_offset_d(self.list.id(), 0.0, self.max_sy())
  } else {
    self.anchor = Some(anc)
    self.scene.set_scroll_offset_d(self.list.id(), 0.0, self.target_sy(sy))
  }
  // The window has to follow the edited index before layout measures it.
  let (s, e) = self.wanted_window(self.scroll_y(), 1.0)
  self.mount_window(s, e) |> ignore
}

///|
/// A splice of `d` rows at `p` replaced by `k`: mounted rows above it stay,
/// rows below follow their records when keyed by content (an index-keyed
/// node would carry another row's key, so it is remounted), deleted rows
/// go. The active row moves with its record, or to the splice point when
/// deleted.
fn VarListHandle::shift_rows(
  self : VarListHandle,
  p : Int32,
  d : Int32,
  k : Int32,
) -> Unit {
  let a = self.active_row
  if a >= p {
    self.active_row = if a >= p + d { a - d + k } else { p }
  }
  guard !self.rows.is_empty() else { return }
  let kept : Array[(Int32, (Scope, @engine.StableId))] = []
  let leaving : Array[Scope] = []
  for row, e in self.rows {
    if row < p {
      kept.push((row, e))
    } else if row >= p + d && self.row_key is Some(_) {
      kept.push((row - d + k, e))
    } else {
      leaving.push(e.0)
    }
  }
  kept.sort_by_key(pair => pair.0)
  self.rows.clear()
  let ids : Array[@engine.StableId] = []
  for pair in kept {
    self.rows[pair.0] = pair.1
    ids.push(pair.1.1)
  }
  self.scene.replace_children(self.list.id(), ids) |> ignore
  for sc in leaving {
    sc.dispose()
  }
}

///|
/// After a reset the row numbers of mounted rows no longer name the same
/// records: drop them all so the next mount rebuilds the window (rows keyed
/// by content keep their node keys).
fn VarListHandle::remap_rows(self : VarListHandle) -> Unit {
  if self.rows.is_empty() {
    return
  }
  let leaving : Array[Scope] = []
  for _, e in self.rows {
    leaving.push(e.0)
  }
  self.rows.clear()
  self.scene.replace_children(self.list.id(), []) |> ignore
  for sc in leaving {
    sc.dispose()
  }
  self.first = 0
  self.end = 0
}

///|
fn VarListHandle::wanted_window(
  self : VarListHandle,
  sy : Double,
  scale : Double,
) -> (Int32, Int32) {
  self.index.visible_window(
    sy,
    self.viewport_h,
    overscan_pt=self.overscan_pt * scale,
  )
}

///|
/// Mounts rows `[s, e)`, keeping the ones already there. `false` when the
/// window did not change.
fn VarListHandle::mount_window(
  self : VarListHandle,
  s : Int32,
  e : Int32,
) -> Bool {
  let n = self.index.len()
  let s = s.clamp(min=0, max=n)
  let e = e.clamp(min=s, max=n)
  if s == self.first && e == self.end && self.rows.length() == e - s {
    return false
  }
  let graph = self.owner.graph()
  // A flush asked for by `render_row` could change the rows this window is about.
  graph.enter()
  defer graph.leave()
  let ids : Array[@engine.StableId] = []
  for row = s; row < e; row = row + 1 {
    match self.rows.get(row) {
      Some((_, id)) => ids.push(id)
      None => {
        let sc = self.owner.child()
        let key = match self.row_key {
          Some(rk) if rk(row) != 0UL => var_row_node_key(self.list_key, rk(row))
          _ => virtual_list_row_key(self.list_key, row)
        }
        let node = graph.untrack(() => {
          let w = NodeHandle::box(sc, self.scene, key, layout=var_row_layout())
          self.scene.set_control_flags(w.id(), @engine.ctrl_none) |> ignore
          (self.render_row)(sc, w, row)
          w
        })
        self.rows[row] = (sc, node.id())
        ids.push(node.id())
      }
    }
  }
  let leaving : Array[Scope] = []
  let dropped : Array[Int32] = []
  let keep = parked(self.hold.map_or(-1, f => f()), s, e, n)
  if keep >= 0 {
    ids.push(self.rows[keep].1)
  }
  for row, entry in self.rows {
    if row != keep && (row < s || row >= e) {
      dropped.push(row)
      leaving.push(entry.0)
    }
  }
  for row in dropped {
    self.rows.remove(row)
  }
  self.scene.replace_children(self.list.id(), ids) |> ignore
  for sc in leaving {
    sc.dispose()
  }
  self.first = s
  self.end = e
  self.remounts = self.remounts + 1
  self.publish_metrics()
  true
}

///|
/// Folds the laid-out heights of mounted rows into the index. Whether any
/// changed.
fn VarListHandle::measure(self : VarListHandle) -> Bool {
  let n = self.index.len()
  let hs = self.scene.var_vl_child_heights(self.list.id())
  let mut changed = false
  for i = 0; i < hs.length() && self.first + i < self.end; i = i + 1 {
    let row = self.first + i
    if row < n && self.index.set_measured(row, hs[i].1.to_double()) {
      changed = true
    }
  }
  self.publish_metrics()
  changed
}

///|
/// Steps 2: restore and explicit scroll, then measurement, compensation and
/// the window. `true` when the window moved and layout has to run again.
fn VarListHandle::after_layout(self : VarListHandle) -> Bool {
  guard self.is_live() else { return false }
  let id = self.list.id()
  match self.pending_scroll {
    Some(ToRow(r, off)) => {
      self.pending_scroll = None
      self.anchor = Some(Restore(r, off))
    }
    Some(ToOffset(px)) => {
      self.pending_scroll = None
      self.scene.apply_scroll_request(id, 0.0, px) |> ignore
      self.anchor = Some(Pixel(self.scroll_y()))
      self.pinned_bottom = self.anchor_mode is BottomAnchor &&
        self.scroll_y() >= self.max_sy() - 4.0
    }
    None => ()
  }
  let sy0 = self.scroll_y()
  if self.anchor is None && self.index.len() > 0 {
    if self.anchor_mode is BottomAnchor {
      self.pinned_bottom = sy0 >= self.max_sy() - 4.0
    }
    let r = self.index.row_at_y(sy0)
    let p = self.index.prefix_pt(r)
    self.anchor = Some(Row(r, if sy0 > p { sy0 - p } else { 0.0 }))
  }
  let changed = self.measure()
  let explicit = self.anchor is Some(Reveal(_, _)) ||
    self.anchor is Some(Restore(_, _)) ||
    self.anchor is Some(Pixel(_))
  if changed || explicit {
    self.scene.set_scroll_offset_d(id, 0.0, self.target_sy(self.scroll_y()))
  }
  let (needs, want_s, want_e) = self.window_due()
  let moved = needs && self.mount_window(want_s, want_e)
  self.remounted_pass = moved
  self.settle(moved)
  moved
}

///|
/// Whether the mounted window has to move for the current offset, and to
/// which rows.
fn VarListHandle::window_due(self : VarListHandle) -> (Bool, Int32, Int32) {
  let sy = self.scroll_y()
  let n = self.index.len()
  let (want_s, want_e) = self.wanted_window(sy, 1.0)
  let (in_s, in_e) = self.wanted_window(sy, 0.5)
  let (out_s, out_e) = self.wanted_window(sy, 1.5)
  let cs = self.first
  let ce = self.end
  let needs = (cs != want_s || ce != want_e) &&
    (
      cs > in_s ||
      ce < in_e ||
      cs < out_s ||
      ce > out_e ||
      ce > n ||
      (cs == ce && want_s < want_e)
    )
  (needs, want_s, want_e)
}

///|
/// Step 3: the read-only pass after the last layout of a frame whose last
/// `after_layout` remounted. A window still short asks for another frame.
fn VarListHandle::finish_layout(self : VarListHandle) -> Unit {
  guard self.remounted_pass && self.is_live() else { return }
  self.remounted_pass = false
  if self.measure() {
    self.scene.set_scroll_offset_d(
      self.list.id(),
      0.0,
      self.target_sy(self.scroll_y()),
    )
  }
  let (needs, _, _) = self.window_due()
  self.settle(needs)
}

///|
/// The end of a measurement pass: indexed heights for the audit, whether the
/// window still falls short, the bottom pin and the anchor for the next frame.
fn VarListHandle::settle(self : VarListHandle, remounted : Bool) -> Unit {
  let id = self.list.id()
  let n = self.index.len()
  let hs : Array[Float] = Array(capacity=self.end - self.first)
  for row = self.first; row < self.end; row = row + 1 {
    hs.push(Float::from_double(self.index.row_h_pt(row)))
  }
  if self.rows.length() > hs.length() && self.hold is Some(current) {
    let i = current()
    if i >= 0 {
      hs.push(Float::from_double(self.index.row_h_pt(i)))
    }
  }
  self.scene.set_var_vl_indexed_heights(id, hs)
  self.scene.prune_var_vl_indexed_heights()
  let sy = self.scroll_y()
  self.settled_sy = sy
  // A window that just moved is measured on the next pass; one that wanted
  // to move and could not is clamped by the data and owes nothing.
  self.unconverged = remounted
  if !self.unconverged {
    self.anchor = None
    self.pinned_bottom = self.anchor_mode is BottomAnchor &&
      sy >= self.max_sy() - 4.0
  }
  if n > 0 {
    let r = self.index.row_at_y(sy)
    let p = self.index.prefix_pt(r)
    self.last_row = r
    self.last_off = if sy > p { sy - p } else { 0.0 }
    self.last_content_key = match self.row_key {
      Some(rk) => rk(r)
      None => 0UL
    }
  } else {
    self.last_row = 0
    self.last_off = 0.0
    self.last_content_key = 0UL
  }
}

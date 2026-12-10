///|
/// Single reusable non-generic SoA frame arena populated by `element::lower`.
/// Satisfies R1 (no fn/trait-object fields), R2 (zero user generics), R3 (integer links).
pub struct FrameArena {
  priv keys : Array[UInt64]
  priv kinds : Array[NodeKindTag]
  priv parents : Array[Int32]
  priv first_child : Array[Int32]
  priv last_child : Array[Int32]
  priv next_sibling : Array[Int32]
  priv layouts : Array[LayoutStyle]
  priv paint_idx : Array[Int32]
  priv paints : Array[PaintStyle]
  priv text_idx : Array[Int32]
  priv texts : Array[String]
  priv text_styles : Array[TextStyle]
  priv action_scope : Array[Int32]
  priv action_slot : Array[Int32]
  priv control_flags : Array[UInt32]
  priv delta_idx : Array[Int32]
  priv deltas_pool : Array[Array[StateDelta]]
  priv text_target_idx : Array[Int32]
  // P2.3: Zero-spacer Double virtual scroll columns (zero closures, R1/R2/R3)
  priv vl_row_h : Array[Double]
  priv vl_total_rows : Array[Int32]
  priv vl_first_row : Array[Int32]
  priv vl_bucket_h : Array[Double]
  priv vl_rendered_bucket : Array[Int32]
  // P2.7: Pure-integer focus scope / roving group / keymap sparse columns (R1/R2/R3)
  priv focus_scope_flags : Array[UInt32]
  priv focus_group_mode : Array[UInt32]
  priv keymap_start : Array[Int32]
  priv keymap_len : Array[Int32]
  priv keymap_chords : Array[UInt32]
  priv keymap_cmds : Array[UInt32]
  priv mut root : Int32
}

///|
pub fn FrameArena::new() -> FrameArena {
  {
    keys: [],
    kinds: [],
    parents: [],
    first_child: [],
    last_child: [],
    next_sibling: [],
    layouts: [],
    paint_idx: [],
    paints: [],
    text_idx: [],
    texts: [],
    text_styles: [],
    action_scope: [],
    action_slot: [],
    control_flags: [],
    delta_idx: [],
    deltas_pool: [],
    text_target_idx: [],
    vl_row_h: [],
    vl_total_rows: [],
    vl_first_row: [],
    vl_bucket_h: [],
    vl_rendered_bucket: [],
    focus_scope_flags: [],
    focus_group_mode: [],
    keymap_start: [],
    keymap_len: [],
    keymap_chords: [],
    keymap_cmds: [],
    root: -1,
  }
}

///|
pub fn FrameArena::clear(self : FrameArena) -> Unit {
  self.keys.clear()
  self.kinds.clear()
  self.parents.clear()
  self.first_child.clear()
  self.last_child.clear()
  self.next_sibling.clear()
  self.layouts.clear()
  self.paint_idx.clear()
  self.paints.clear()
  self.text_idx.clear()
  self.texts.clear()
  self.text_styles.clear()
  self.action_scope.clear()
  self.action_slot.clear()
  self.control_flags.clear()
  self.delta_idx.clear()
  self.deltas_pool.clear()
  self.text_target_idx.clear()
  self.vl_row_h.clear()
  self.vl_total_rows.clear()
  self.vl_first_row.clear()
  self.vl_bucket_h.clear()
  self.vl_rendered_bucket.clear()
  self.focus_scope_flags.clear()
  self.focus_group_mode.clear()
  self.keymap_start.clear()
  self.keymap_len.clear()
  self.keymap_chords.clear()
  self.keymap_cmds.clear()
  self.root = -1
}

///|
/// Explicitly associate an outer `ctrl_text_input` box with its inner `Text` child index.
pub fn FrameArena::set_text_target(
  self : FrameArena,
  box_idx : Int32,
  text_idx : Int32,
) -> Unit {
  if box_idx >= 0 && box_idx < self.text_target_idx.length() {
    self.text_target_idx[box_idx] = text_idx
  }
}

///|
/// Attach pure-scalar fixed-row-height VirtualList metadata onto a Box node (`docs/phase2-spec.md` §3.1).
pub fn FrameArena::set_virtual_list(
  self : FrameArena,
  box_idx : Int32,
  row_h : Double,
  total_rows : Int32,
  first_row : Int32,
  bucket_h : Double,
  rendered_bucket : Int32,
) -> Unit {
  if box_idx >= 0 && box_idx < self.vl_row_h.length() {
    let safe_row_h = if row_h.is_nan() || row_h.is_inf() || row_h <= 0.0 {
      0.0
    } else {
      row_h
    }
    self.vl_row_h[box_idx] = safe_row_h
    self.vl_total_rows[box_idx] = if total_rows > 0 { total_rows } else { 0 }
    self.vl_first_row[box_idx] = if first_row > 0 { first_row } else { 0 }
    self.vl_bucket_h[box_idx] = if safe_row_h > 0.0 {
      if bucket_h.is_nan() || bucket_h.is_inf() || bucket_h <= 0.0 {
        safe_row_h
      } else {
        bucket_h
      }
    } else {
      0.0
    }
    self.vl_rendered_bucket[box_idx] = if rendered_bucket > 0 {
      rendered_bucket
    } else {
      0
    }
  }
}

///|
pub fn FrameArena::node_count(self : FrameArena) -> Int32 {
  self.kinds.length()
}

///|
pub fn FrameArena::root_idx(self : FrameArena) -> Int32 {
  self.root
}

///|
pub fn FrameArena::set_root(self : FrameArena, idx : Int32) -> Unit {
  self.root = idx
}

///|
pub fn FrameArena::push_box(
  self : FrameArena,
  parent : Int32,
  key : UInt64,
  layout : LayoutStyle,
  paint : PaintStyle?,
  action_scope : Int32,
  action_slot : Int32,
  control_flags~ : UInt32 = 0U,
  state_deltas~ : Array[StateDelta] = [],
) -> Int32 {
  let idx = self.kinds.length()
  self.keys.push(key)
  self.kinds.push(Box)
  self.parents.push(parent)
  self.first_child.push(-1)
  self.last_child.push(-1)
  self.next_sibling.push(-1)
  self.layouts.push(layout)
  match paint {
    Some(p) => {
      let pidx = self.paints.length()
      self.paints.push(p)
      self.paint_idx.push(pidx)
    }
    None => self.paint_idx.push(-1)
  }
  self.text_idx.push(-1)
  self.action_scope.push(action_scope)
  self.action_slot.push(action_slot)
  self.control_flags.push(control_flags)
  if state_deltas.length() > 0 {
    let didx = self.deltas_pool.length()
    self.deltas_pool.push(state_deltas)
    self.delta_idx.push(didx)
  } else {
    self.delta_idx.push(-1)
  }
  self.text_target_idx.push(-1)
  self.vl_row_h.push(0.0)
  self.vl_total_rows.push(0)
  self.vl_first_row.push(0)
  self.vl_bucket_h.push(0.0)
  self.vl_rendered_bucket.push(0)
  self.focus_scope_flags.push(0U)
  self.focus_group_mode.push(0U)
  self.keymap_start.push(-1)
  self.keymap_len.push(0)
  if parent >= 0 {
    self.link_child(parent, idx)
  }
  idx
}

///|
pub fn FrameArena::push_text(
  self : FrameArena,
  parent : Int32,
  key : UInt64,
  layout : LayoutStyle,
  paint : PaintStyle?,
  text : String,
  style : TextStyle,
  action_scope : Int32,
  action_slot : Int32,
  control_flags~ : UInt32 = 0U,
  state_deltas~ : Array[StateDelta] = [],
) -> Int32 {
  let idx = self.kinds.length()
  self.keys.push(key)
  self.kinds.push(Text)
  self.parents.push(parent)
  self.first_child.push(-1)
  self.last_child.push(-1)
  self.next_sibling.push(-1)
  self.layouts.push(layout)
  match paint {
    Some(p) => {
      let pidx = self.paints.length()
      self.paints.push(p)
      self.paint_idx.push(pidx)
    }
    None => self.paint_idx.push(-1)
  }
  let tidx = self.texts.length()
  self.texts.push(text)
  self.text_styles.push(style)
  self.text_idx.push(tidx)
  self.action_scope.push(action_scope)
  self.action_slot.push(action_slot)
  self.control_flags.push(control_flags)
  if state_deltas.length() > 0 {
    let didx = self.deltas_pool.length()
    self.deltas_pool.push(state_deltas)
    self.delta_idx.push(didx)
  } else {
    self.delta_idx.push(-1)
  }
  self.text_target_idx.push(-1)
  self.vl_row_h.push(0.0)
  self.vl_total_rows.push(0)
  self.vl_first_row.push(0)
  self.vl_bucket_h.push(0.0)
  self.vl_rendered_bucket.push(0)
  self.focus_scope_flags.push(0U)
  self.focus_group_mode.push(0U)
  self.keymap_start.push(-1)
  self.keymap_len.push(0)
  if parent >= 0 {
    self.link_child(parent, idx)
  }
  idx
}

///|
fn FrameArena::link_child(
  self : FrameArena,
  parent : Int32,
  child : Int32,
) -> Unit {
  let last = self.last_child[parent]
  if last < 0 {
    self.first_child[parent] = child
  } else {
    self.next_sibling[last] = child
  }
  self.last_child[parent] = child
}

///|
priv struct MeasureCache2 {
  valid0 : Bool
  wq0 : Int32
  hq0 : Int32
  pwq0 : Int32
  phq0 : Int32
  fwq0 : Int32
  out_w0 : Float
  out_h0 : Float
  valid1 : Bool
  wq1 : Int32
  hq1 : Int32
  pwq1 : Int32
  phq1 : Int32
  fwq1 : Int32
  out_w1 : Float
  out_h1 : Float
  next_evict : Int32
}

///|
fn MeasureCache2::empty() -> MeasureCache2 {
  {
    valid0: false,
    wq0: 0,
    hq0: 0,
    pwq0: 0,
    phq0: 0,
    fwq0: -1,
    out_w0: 0.0,
    out_h0: 0.0,
    valid1: false,
    wq1: 0,
    hq1: 0,
    pwq1: 0,
    phq1: 0,
    fwq1: -1,
    out_w1: 0.0,
    out_h1: 0.0,
    next_evict: 0,
  }
}

///|
/// Self-contained frozen paint-order hit entry published ONLY on `SubmitResult::Accepted`.
/// Prevents `hit_test` from ever reading mutated live tree links, `overflow`, `content_*`,
/// or unpresented `action_slot`s after a `Retry`.
#derive(Eq, Debug)
pub(all) struct AcceptedHitEntry {
  id : StableId
  rect : @nb.Rect
  clip : @nb.Rect
  has_action : Bool
  action_scope : Int32
  action_slot : Int32
  scrollable : Bool
  control_flags : UInt32
  has_style_deltas : Bool
  // Frozen text-origin & content clip for `ctrl_text_input` drag-selection (C4)
  text_origin_x : Float
  text_origin_y : Float
  inner_clip : @nb.Rect
}

///|
/// Single retained `Scene` indexed by generational `StableId(idx, gen)`.
/// Satisfies R1, R2, R3 strictly (zero closures, zero generics, integer IDs only).
pub struct Scene {
  priv slot_gen : Array[UInt32]
  priv alive : Array[Bool]
  priv free_slots : Array[Int32]
  priv keys : Array[UInt64]
  priv kinds : Array[NodeKindTag]
  priv parents : Array[Int32]
  priv first_child : Array[Int32]
  priv next_sibling : Array[Int32]
  priv layouts : Array[LayoutStyle]
  priv paints : Array[PaintStyle?]
  priv texts : Array[String]
  priv text_styles : Array[TextStyle]
  priv rects : Array[LayoutRect]
  priv scroll_x : Array[Double]
  priv scroll_y : Array[Double]
  priv action_scope : Array[Int32]
  priv action_slot : Array[Int32]
  // M1.2 interaction state columns & refcounted structural StyleTable
  priv control_flags : Array[UInt32]
  priv style_ids : Array[Int32]
  priv state_masks : Array[UInt32]
  priv resolved_paints : Array[PaintProps]
  priv scroll_pending_settle : Array[Bool]
  priv scroll_pending_scope : Array[Int32]
  priv scroll_pending_slot : Array[Int32]
  // P2.2: Outer ctrl_text_input -> inner Text slot link & sparse pure-data TextOverlay map
  priv text_slot : Array[Int32]
  priv text_overlays : Map[Int32, TextOverlay]
  // P2.3: Zero-spacer Double virtual scroll columns (cleared on both free_subtree & alloc_slot)
  priv vl_row_h : Array[Double]
  priv vl_total_rows : Array[Int32]
  priv vl_first_row : Array[Int32]
  priv vl_bucket_h : Array[Double]
  priv vl_rendered_bucket : Array[Int32]
  // P2.7: Pure-integer focus scope / roving group / keymap sparse columns & accepted snapshot
  priv focus_scope_flags : Array[UInt32]
  priv focus_group_mode : Array[UInt32]
  priv focus_group_last : Array[StableId]
  priv scope_restore_target : Array[StableId]
  priv keymap_start : Array[Int32]
  priv keymap_len : Array[Int32]
  priv keymap_chords : Array[UInt32]
  priv keymap_cmds : Array[UInt32]
  priv mut reconcile_prev_focus : StableId
  priv pending_autofocus_scopes : Array[StableId]
  priv pending_restore_targets : Array[StableId]
  priv mut accepted_keymap : AcceptedKeymapSnapshot?
  priv style_table : StyleTable
  // 2-slot quantized (1/64 pt) measurement cache per slot
  priv measure_cache : Array[MeasureCache2]
  priv mut measure_hits : Int32
  priv mut measure_misses : Int32
  // Cached whole-paragraph shaping per text slot
  priv shaped : Array[ShapedParagraph?]
  priv shaped_text : Array[String]
  priv shaped_size_q : Array[Int32]
  priv shaped_max_wq : Array[Int32]
  priv shaped_wrapped : Array[Bool]
  priv stale_shape_ids : Array[UInt32]
  // Frozen last-Accepted flat hit-test snapshot (published ONLY on SubmitResult::Accepted)
  priv accepted_hits : Array[AcceptedHitEntry]
  priv mut accepted_frame_id : UInt32
  priv mut accepted_viewport_w_pt : Float
  priv mut accepted_viewport_h_pt : Float
  priv mut mutated_since_accept : Bool
  // Viewport, font epoch, pointer capture, hover/focus & scroll inertia state
  priv mut root : StableId
  priv mut frame_id : UInt32
  priv mut font_epoch : UInt32
  priv mut dirty : UInt32
  priv mut hovered_node : StableId
  priv mut hovered_chain : Array[StableId]
  priv mut focused_node : StableId
  priv mut focus_visible : Bool
  priv mut last_pointer_x : Float
  priv mut last_pointer_y : Float
  priv mut has_pointer_pos : Bool
  priv mut pointer_in_captured : Bool
  priv mut captured_pointer : StableId
  priv mut captured_seq_id : UInt32
  priv mut captured_rect : @nb.Rect
  priv mut captured_clip : @nb.Rect
  priv mut captured_action_scope : Int32
  priv mut captured_action_slot : Int32
  priv mut captured_control_flags : UInt32
  priv mut captured_text_origin_x : Float
  priv mut captured_text_origin_y : Float
  priv mut captured_inner_clip : @nb.Rect
  priv mut inertia_target : StableId
  priv mut inertia_vx : Float
  priv mut inertia_vy : Float
  priv mut inertia_last_ns : UInt64
  priv mut os_momentum_active : Bool
  priv mut last_scrolled_slot : Int32
  priv mut precise_settle_slot : Int32
  priv mut precise_settle_deadline_ns : UInt64
  priv settled_scrolls : Array[(StableId, Int32, Int32, Float, Float)]
}

///|
pub fn Scene::new() -> Scene {
  {
    slot_gen: [],
    alive: [],
    free_slots: [],
    keys: [],
    kinds: [],
    parents: [],
    first_child: [],
    next_sibling: [],
    layouts: [],
    paints: [],
    texts: [],
    text_styles: [],
    rects: [],
    scroll_x: [],
    scroll_y: [],
    action_scope: [],
    action_slot: [],
    control_flags: [],
    style_ids: [],
    state_masks: [],
    resolved_paints: [],
    scroll_pending_settle: [],
    scroll_pending_scope: [],
    scroll_pending_slot: [],
    text_slot: [],
    text_overlays: Map([]),
    vl_row_h: [],
    vl_total_rows: [],
    vl_first_row: [],
    vl_bucket_h: [],
    vl_rendered_bucket: [],
    focus_scope_flags: [],
    focus_group_mode: [],
    focus_group_last: [],
    scope_restore_target: [],
    keymap_start: [],
    keymap_len: [],
    keymap_chords: [],
    keymap_cmds: [],
    reconcile_prev_focus: StableId::invalid(),
    pending_autofocus_scopes: [],
    pending_restore_targets: [],
    accepted_keymap: None,
    style_table: StyleTable::new(),
    measure_cache: [],
    measure_hits: 0,
    measure_misses: 0,
    shaped: [],
    shaped_text: [],
    shaped_size_q: [],
    shaped_max_wq: [],
    shaped_wrapped: [],
    stale_shape_ids: [],
    accepted_hits: [],
    accepted_frame_id: 0U,
    accepted_viewport_w_pt: 0.0,
    accepted_viewport_h_pt: 0.0,
    mutated_since_accept: true,
    root: StableId::invalid(),
    frame_id: 0U,
    font_epoch: 1U,
    dirty: dirty_view | dirty_layout | dirty_paint,
    hovered_node: StableId::invalid(),
    hovered_chain: [],
    focused_node: StableId::invalid(),
    focus_visible: false,
    last_pointer_x: 0.0,
    last_pointer_y: 0.0,
    has_pointer_pos: false,
    pointer_in_captured: false,
    captured_pointer: StableId::invalid(),
    captured_seq_id: 0U,
    captured_rect: @nb.Rect::zero(),
    captured_clip: @nb.Rect::zero(),
    captured_action_scope: -1,
    captured_action_slot: -1,
    captured_control_flags: 0U,
    captured_text_origin_x: 0.0,
    captured_text_origin_y: 0.0,
    captured_inner_clip: @nb.Rect::zero(),
    inertia_target: StableId::invalid(),
    inertia_vx: 0.0,
    inertia_vy: 0.0,
    inertia_last_ns: 0UL,
    os_momentum_active: false,
    last_scrolled_slot: -1,
    precise_settle_slot: -1,
    precise_settle_deadline_ns: 0UL,
    settled_scrolls: [],
  }
}

///|
pub fn Scene::root_id(self : Scene) -> StableId {
  self.root
}

///|
pub fn Scene::frame_id(self : Scene) -> UInt32 {
  self.frame_id
}

///|
pub fn Scene::next_frame_id(self : Scene) -> UInt32 {
  self.frame_id = self.frame_id + 1U
  self.frame_id
}

///|
pub fn Scene::is_stale_since_accept(self : Scene) -> Bool {
  self.accepted_frame_id == 0U || self.mutated_since_accept
}

///|
pub fn Scene::dirty_flags(self : Scene) -> UInt32 {
  self.dirty
}

///|
pub fn Scene::mark_dirty(self : Scene, flags : UInt32) -> Unit {
  if (flags & dirty_view) != 0U {
    self.dirty = self.dirty | flags | dirty_layout | dirty_paint
  } else {
    self.dirty = self.dirty | flags
  }
}

///|
pub fn Scene::clear_dirty(self : Scene, flags : UInt32) -> Unit {
  self.dirty = self.dirty & flags.lnot()
}

///|
pub fn Scene::is_valid(self : Scene, id : StableId) -> Bool {
  id.idx >= 0 &&
  id.idx < self.slot_gen.length() &&
  self.alive[id.idx] &&
  self.slot_gen[id.idx] == id.gen
}

///|
pub fn Scene::captured_pointer(self : Scene) -> StableId {
  if self.is_valid(self.captured_pointer) {
    self.captured_pointer
  } else {
    StableId::invalid()
  }
}

///|
pub fn Scene::set_captured_pointer(self : Scene, id : StableId) -> Unit {
  self.captured_pointer = id
}

///|
/// Write sanitized layout geometry (NaN / Inf filtered to `0.0` per spec §1.5).
pub fn Scene::set_layout_rect(
  self : Scene,
  id : StableId,
  rect : LayoutRect,
) -> Unit {
  if self.is_valid(id) {
    let next = rect.sanitize()
    if self.rects[id.idx] != next {
      self.rects[id.idx] = next
      self.mutated_since_accept = true
    }
  }
}

///|
pub fn Scene::layout_rect(self : Scene, id : StableId) -> LayoutRect? {
  if self.is_valid(id) {
    Some(self.rects[id.idx])
  } else {
    None
  }
}

///|
fn sanitize_double(v : Double) -> Double {
  if v.is_nan() || v.is_inf() {
    0.0
  } else {
    v
  }
}

///|
pub fn Scene::set_scroll_offset(
  self : Scene,
  id : StableId,
  sx : Float,
  sy : Float,
) -> Unit {
  self.set_scroll_offset_d(
    id,
    @nb.sanitize_float(sx).to_double(),
    @nb.sanitize_float(sy).to_double(),
  )
}

///|
pub fn Scene::set_scroll_offset_d(
  self : Scene,
  id : StableId,
  sx : Double,
  sy : Double,
) -> Unit {
  if self.is_valid(id) {
    let slot = id.idx
    let mut nx = sanitize_double(sx)
    let mut ny = sanitize_double(sy)
    let r = self.rects[slot]
    if self.vl_row_h[slot] > 0.0 || r.w > 0.0 || r.h > 0.0 {
      let (max_sx, max_sy) = self.max_scroll_d(slot)
      nx = nx.clamp(min=0.0, max=max_sx)
      ny = ny.clamp(min=0.0, max=max_sy)
    }
    if nx != self.scroll_x[slot] || ny != self.scroll_y[slot] {
      self.scroll_x[slot] = nx
      self.scroll_y[slot] = ny
      self.dirty = self.dirty | dirty_scroll | dirty_paint
      self.mutated_since_accept = true
    }
  }
}

///|
pub fn Scene::scroll_offset(self : Scene, id : StableId) -> (Float, Float)? {
  if self.is_valid(id) {
    Some(
      (
        Float::from_double(self.scroll_x[id.idx]),
        Float::from_double(self.scroll_y[id.idx]),
      ),
    )
  } else {
    None
  }
}

///|
pub fn Scene::scroll_offset_d(self : Scene, id : StableId) -> (Double, Double)? {
  if self.is_valid(id) {
    Some((self.scroll_x[id.idx], self.scroll_y[id.idx]))
  } else {
    None
  }
}

///|
pub fn Scene::action_ref(self : Scene, id : StableId) -> (Int32, Int32)? {
  if self.is_valid(id) && self.action_slot[id.idx] >= 0 {
    Some((self.action_scope[id.idx], self.action_slot[id.idx]))
  } else {
    None
  }
}

///|
/// Effective scroll offset for `slot`: `Overflow::Visible` ALWAYS yields `(0.0, 0.0)`
/// so rendering, hit-testing, and `abs_rect` share a single source of truth.
fn Scene::effective_scroll(self : Scene, slot : Int32) -> (Double, Double) {
  if self.layouts[slot].overflow is Clip {
    (self.scroll_x[slot], self.scroll_y[slot])
  } else {
    (0.0, 0.0)
  }
}

///|
/// Single source of truth for Double scroll upper bounds across all 5 clamp sites and
/// `scrollable` hit-snapshot checks (`docs/phase2-spec.md` §3.1).
/// For VirtualList containers (`vl_row_h > 0`), computes `max(0, total_rows * row_h - rect.h)`
/// purely in Double without touching `LayoutRect.content_h` (and forces horizontal scroll = 0).
fn Scene::max_scroll_d(self : Scene, slot : Int32) -> (Double, Double) {
  if !(self.layouts[slot].overflow is Clip) {
    return (0.0, 0.0)
  }
  let r = self.rects[slot]
  if self.vl_row_h[slot] > 0.0 {
    let total_h = self.vl_total_rows[slot].to_double() * self.vl_row_h[slot]
    let max_sy = max_d(0.0, total_h - r.h.to_double())
    (0.0, max_sy)
  } else {
    let max_sx = max_f(0.0, r.content_w - r.w).to_double()
    let max_sy = max_f(0.0, r.content_h - r.h).to_double()
    (max_sx, max_sy)
  }
}

///|
/// Single source of truth for parent -> child coordinate origin transform in Double precision
/// across all 6 accumulation sites (`encode_node`, `abs_rect`, `publish_node_snapshot`,
/// `collect_focusable_slots`, `text_viewport_origin_and_clip`).
fn Scene::child_origin_d(
  self : Scene,
  slot : Int32,
  abs_x_d : Double,
  abs_y_d : Double,
) -> (Double, Double) {
  let (sx, sy) = self.effective_scroll(slot)
  let vy = if self.vl_row_h[slot] > 0.0 {
    self.vl_first_row[slot].to_double() * self.vl_row_h[slot]
  } else {
    0.0
  }
  (abs_x_d - sx, abs_y_d + vy - sy)
}

///|
/// Read-only VirtualList state `(row_h, total_rows, first_row, bucket_h, rendered_bucket, mounted_count)`.
pub fn Scene::virtual_list_state(
  self : Scene,
  id : StableId,
) -> (Double, Int32, Int32, Double, Int32, Int32)? {
  guard self.is_valid(id) else { return None }
  let slot = id.idx
  guard self.vl_row_h[slot] > 0.0 else { return None }
  let mut mounted = 0
  let mut c = self.first_child[slot]
  while c >= 0 {
    mounted = mounted + 1
    c = self.next_sibling[c]
  }
  Some(
    (
      self.vl_row_h[slot],
      self.vl_total_rows[slot],
      self.vl_first_row[slot],
      self.vl_bucket_h[slot],
      self.vl_rendered_bucket[slot],
      mounted,
    ),
  )
}

///|
/// Collect all live VirtualList container `StableId`s in deterministic ascending slot order.
pub fn Scene::collect_virtual_list_ids(self : Scene) -> Array[StableId] {
  let out : Array[StableId] = []
  for i = 0; i < self.alive.length(); i = i + 1 {
    if self.alive[i] && self.vl_row_h[i] > 0.0 {
      out.push({ idx: i, gen: self.slot_gen[i], })
    }
  }
  out
}

///|
/// Level-triggered VirtualList window convergence check (`docs/phase2-spec.md` §3.2):
/// returns `Some(target_bucket)` iff `floor(scroll_y / bucket_h) != vl_rendered_bucket` OR
/// any currently visible row in `[0, total_rows)` is uncovered by `[vl_first_row, vl_first_row + mounted)`.
pub fn Scene::virtual_list_needs_bucket(self : Scene, id : StableId) -> Int32? {
  guard self.is_valid(id) else { return None }
  let slot = id.idx
  let row_h = self.vl_row_h[slot]
  let bucket_h = self.vl_bucket_h[slot]
  if row_h <= 0.0 || bucket_h <= 0.0 {
    return None
  }
  let total = self.vl_total_rows[slot]
  let sy = self.scroll_y[slot]
  let target_bucket_raw = (sy / bucket_h).floor().to_int()
  let target_bucket = if target_bucket_raw > 0 { target_bucket_raw } else { 0 }
  let mut mounted = 0
  let mut c = self.first_child[slot]
  while c >= 0 {
    mounted = mounted + 1
    c = self.next_sibling[c]
  }
  let first_row = self.vl_first_row[slot]
  let vh = self.rects[slot].h.to_double()
  let vis_first_raw = (sy / row_h).floor().to_int()
  let vis_first = vis_first_raw.clamp(min=0, max=total)
  let vis_end_raw = ((sy + vh) / row_h).ceil().to_int()
  let vis_end = vis_end_raw.clamp(min=0, max=total)
  let uncovered = if total == 0 {
    mounted > 0
  } else if vis_end > vis_first {
    vis_first < first_row || vis_end > first_row + mounted
  } else {
    false
  }
  if target_bucket != self.vl_rendered_bucket[slot] || uncovered {
    Some(target_bucket)
  } else {
    None
  }
}

///|
/// Computes absolute coordinates on demand in `Double` precision across ancestors,
/// narrowing to `Float` only after applying `child_origin_d` (virtual origin + scroll).
pub fn Scene::abs_rect(self : Scene, id : StableId) -> @nb.Rect? {
  guard self.is_valid(id) else { return None }
  let r = self.rects[id.idx]
  let mut ax = r.x.to_double()
  let mut ay = r.y.to_double()
  let mut cur = self.parents[id.idx]
  while cur >= 0 {
    let pr = self.rects[cur]
    let (cox, coy) = self.child_origin_d(
      cur,
      pr.x.to_double(),
      pr.y.to_double(),
    )
    ax = ax + cox
    ay = ay + coy
    cur = self.parents[cur]
  }
  Some(@nb.Rect::new(Float::from_double(ax), Float::from_double(ay), r.w, r.h))
}

///|
fn Scene::alloc_slot(self : Scene) -> StableId {
  match self.free_slots.pop() {
    Some(idx) => {
      let next_gen = self.slot_gen[idx] + 1U
      let gen = if next_gen == 0U { 1U } else { next_gen }
      self.slot_gen[idx] = gen
      self.alive[idx] = true
      self.rects[idx] = LayoutRect::zero()
      self.scroll_x[idx] = 0.0
      self.scroll_y[idx] = 0.0
      self.control_flags[idx] = 0U
      self.style_ids[idx] = -1
      self.state_masks[idx] = 0U
      self.resolved_paints[idx] = PaintProps::default()
      self.scroll_pending_settle[idx] = false
      self.scroll_pending_scope[idx] = -1
      self.scroll_pending_slot[idx] = -1
      self.text_slot[idx] = -1
      self.text_overlays.remove(idx)
      self.vl_row_h[idx] = 0.0
      self.vl_total_rows[idx] = 0
      self.vl_first_row[idx] = 0
      self.vl_bucket_h[idx] = 0.0
      self.vl_rendered_bucket[idx] = 0
      self.focus_scope_flags[idx] = 0U
      self.focus_group_mode[idx] = 0U
      self.focus_group_last[idx] = StableId::invalid()
      self.scope_restore_target[idx] = StableId::invalid()
      self.keymap_start[idx] = -1
      self.keymap_len[idx] = 0
      self.measure_cache[idx] = MeasureCache2::empty()
      self.shaped[idx] = None
      self.shaped_text[idx] = ""
      self.shaped_size_q[idx] = 0
      self.shaped_max_wq[idx] = -1
      self.shaped_wrapped[idx] = false
      { idx, gen, }
    }
    None => {
      let idx = self.slot_gen.length()
      self.slot_gen.push(1U)
      self.alive.push(true)
      self.keys.push(0UL)
      self.kinds.push(Box)
      self.parents.push(-1)
      self.first_child.push(-1)
      self.next_sibling.push(-1)
      self.layouts.push(LayoutStyle::default())
      self.paints.push(None)
      self.texts.push("")
      self.text_styles.push(TextStyle::default())
      self.rects.push(LayoutRect::zero())
      self.scroll_x.push(0.0)
      self.scroll_y.push(0.0)
      self.action_scope.push(-1)
      self.action_slot.push(-1)
      self.control_flags.push(0U)
      self.style_ids.push(-1)
      self.state_masks.push(0U)
      self.resolved_paints.push(PaintProps::default())
      self.scroll_pending_settle.push(false)
      self.scroll_pending_scope.push(-1)
      self.scroll_pending_slot.push(-1)
      self.text_slot.push(-1)
      self.vl_row_h.push(0.0)
      self.vl_total_rows.push(0)
      self.vl_first_row.push(0)
      self.vl_bucket_h.push(0.0)
      self.vl_rendered_bucket.push(0)
      self.focus_scope_flags.push(0U)
      self.focus_group_mode.push(0U)
      self.focus_group_last.push(StableId::invalid())
      self.scope_restore_target.push(StableId::invalid())
      self.keymap_start.push(-1)
      self.keymap_len.push(0)
      self.measure_cache.push(MeasureCache2::empty())
      self.shaped.push(None)
      self.shaped_text.push("")
      self.shaped_size_q.push(0)
      self.shaped_max_wq.push(-1)
      self.shaped_wrapped.push(false)
      { idx, gen: 1U, }
    }
  }
}

///|
fn Scene::free_subtree(self : Scene, slot : Int32) -> Unit {
  if slot < 0 || !self.alive[slot] {
    return
  }
  let mut child = self.first_child[slot]
  while child >= 0 {
    let next = self.next_sibling[child]
    self.free_subtree(child)
    child = next
  }
  match self.shaped[slot] {
    Some(sp) => {
      if sp.font_epoch == self.font_epoch {
        self.stale_shape_ids.push(sp.shape_id)
      }
      self.shaped[slot] = None
      self.shaped_wrapped[slot] = false
    }
    None => ()
  }
  self.style_table.release(self.style_ids[slot])
  self.style_ids[slot] = -1
  self.control_flags[slot] = 0U
  self.state_masks[slot] = 0U
  self.resolved_paints[slot] = PaintProps::default()
  self.scroll_pending_settle[slot] = false
  self.scroll_pending_scope[slot] = -1
  self.scroll_pending_slot[slot] = -1
  self.text_slot[slot] = -1
  self.text_overlays.remove(slot)
  if self.hovered_node.idx == slot {
    self.hovered_node = StableId::invalid()
  }
  if !self.hovered_chain.is_empty() {
    let kept : Array[StableId] = []
    for i = 0; i < self.hovered_chain.length(); i = i + 1 {
      if self.hovered_chain[i].idx != slot {
        kept.push(self.hovered_chain[i])
      }
    }
    self.hovered_chain = kept
  }
  if self.focused_node.idx == slot {
    self.focused_node = StableId::invalid()
    self.focus_visible = false
  }
  if self.last_scrolled_slot == slot {
    self.last_scrolled_slot = -1
  }
  if self.precise_settle_slot == slot {
    self.precise_settle_slot = -1
    self.precise_settle_deadline_ns = 0UL
  }
  self.alive[slot] = false
  self.parents[slot] = -1
  self.first_child[slot] = -1
  self.next_sibling[slot] = -1
  self.paints[slot] = None
  self.texts[slot] = ""
  self.action_scope[slot] = -1
  self.action_slot[slot] = -1
  self.vl_row_h[slot] = 0.0
  self.vl_total_rows[slot] = 0
  self.vl_first_row[slot] = 0
  self.vl_bucket_h[slot] = 0.0
  self.vl_rendered_bucket[slot] = 0
  if (self.focus_scope_flags[slot] & scope_restore) != 0U &&
    self.scope_restore_target[slot].is_present() {
    self.pending_restore_targets.push(self.scope_restore_target[slot])
  }
  self.focus_scope_flags[slot] = 0U
  self.focus_group_mode[slot] = 0U
  self.focus_group_last[slot] = StableId::invalid()
  self.scope_restore_target[slot] = StableId::invalid()
  self.keymap_start[slot] = -1
  self.keymap_len[slot] = 0
  self.measure_cache[slot] = MeasureCache2::empty()
  self.free_slots.push(slot)
}

///|
/// Reconcile a freshly lowered `FrameArena` into the retained `Scene`,
/// preserving `StableId` across frames by key (when non-zero) or unkeyed ordinal.
pub fn Scene::reconcile(self : Scene, arena : FrameArena) -> Unit {
  self.mutated_since_accept = true
  self.reconcile_prev_focus = self.focused_node
  if !self.keymap_chords.is_empty() {
    self.keymap_chords.clear()
    self.keymap_cmds.clear()
  }
  for i = 0; i < arena.keymap_chords.length(); i = i + 1 {
    self.keymap_chords.push(arena.keymap_chords[i])
    self.keymap_cmds.push(arena.keymap_cmds[i])
  }
  if arena.root < 0 {
    if self.is_valid(self.root) {
      self.free_subtree(self.root.idx)
    }
    self.root = StableId::invalid()
    return
  }
  let old_root = if self.is_valid(self.root) { self.root.idx } else { -1 }
  let (root_slot, _) = self.reconcile_node(arena, arena.root, old_root, -1)
  self.root = { idx: root_slot, gen: self.slot_gen[root_slot], }
}

///|
fn Scene::write_node_fields(
  self : Scene,
  arena : FrameArena,
  arena_idx : Int32,
  slot : Int32,
  parent_slot : Int32,
  reused : Bool,
) -> Bool {
  let new_layout = arena.layouts[arena_idx]
  let tidx = arena.text_idx[arena_idx]
  let new_text = if tidx >= 0 { arena.texts[tidx] } else { "" }
  let new_style = if tidx >= 0 {
    arena.text_styles[tidx]
  } else {
    TextStyle::default()
  }
  let new_flags = arena.control_flags[arena_idx]
  let editable_changed = (self.control_flags[slot] & ctrl_editable_text) !=
    (new_flags & ctrl_editable_text)
  let new_vl_row_h = arena.vl_row_h[arena_idx]
  let new_vl_total_rows = arena.vl_total_rows[arena_idx]
  let new_vl_first_row = arena.vl_first_row[arena_idx]
  let new_vl_bucket_h = arena.vl_bucket_h[arena_idx]
  let new_vl_rendered_bucket = arena.vl_rendered_bucket[arena_idx]
  let vl_changed = self.vl_row_h[slot] != new_vl_row_h ||
    self.vl_total_rows[slot] != new_vl_total_rows ||
    self.vl_first_row[slot] != new_vl_first_row ||
    self.vl_bucket_h[slot] != new_vl_bucket_h ||
    self.vl_rendered_bucket[slot] != new_vl_rendered_bucket
  let layout_changed = !reused ||
    editable_changed ||
    vl_changed ||
    self.layouts[slot] != new_layout ||
    self.texts[slot] != new_text ||
    (tidx >= 0 && self.text_styles[slot] != new_style)
  if layout_changed {
    self.measure_cache[slot] = MeasureCache2::empty()
  }
  self.vl_row_h[slot] = new_vl_row_h
  self.vl_total_rows[slot] = new_vl_total_rows
  self.vl_first_row[slot] = new_vl_first_row
  self.vl_bucket_h[slot] = new_vl_bucket_h
  self.vl_rendered_bucket[slot] = new_vl_rendered_bucket
  self.keys[slot] = arena.keys[arena_idx]
  self.kinds[slot] = arena.kinds[arena_idx]
  self.parents[slot] = parent_slot
  self.layouts[slot] = new_layout
  let pidx = arena.paint_idx[arena_idx]
  self.paints[slot] = if pidx >= 0 { Some(arena.paints[pidx]) } else { None }
  self.texts[slot] = new_text
  if tidx >= 0 {
    self.text_styles[slot] = new_style
  }
  self.action_scope[slot] = arena.action_scope[arena_idx]
  self.action_slot[slot] = arena.action_slot[arena_idx]
  self.control_flags[slot] = new_flags
  let prev_scope_flags = if reused { self.focus_scope_flags[slot] } else { 0U }
  let new_scope_flags = arena.focus_scope_flags[arena_idx]
  self.focus_scope_flags[slot] = new_scope_flags
  self.focus_group_mode[slot] = arena.focus_group_mode[arena_idx]
  self.keymap_start[slot] = arena.keymap_start[arena_idx]
  self.keymap_len[slot] = arena.keymap_len[arena_idx]
  let cur_id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  if (!reused || (prev_scope_flags & scope_autofocus) == 0U) &&
    (new_scope_flags & scope_autofocus) != 0U {
    self.pending_autofocus_scopes.push(cur_id)
  }
  if (!reused || (prev_scope_flags & scope_restore) == 0U) &&
    (new_scope_flags & scope_restore) != 0U {
    self.scope_restore_target[slot] = self.reconcile_prev_focus
  }
  // Intern new style deltas BEFORE releasing old style_id so unchanged styles avoid bucket churn.
  let didx = arena.delta_idx[arena_idx]
  let new_style_id = if didx >= 0 {
    self.style_table.intern(arena.deltas_pool[didx])
  } else {
    -1
  }
  let old_style_id = self.style_ids[slot]
  self.style_ids[slot] = new_style_id
  self.style_table.release(old_style_id)
  if (new_flags & ctrl_disabled) != 0U {
    if self.hovered_node == cur_id {
      let _ = self.set_hovered(StableId::invalid())
    }
    if self.focused_node == cur_id {
      self.focused_node = StableId::invalid()
      self.focus_visible = false
    }
    if self.captured_pointer == cur_id {
      self.pointer_in_captured = false
    }
  } else if (new_flags & ctrl_focusable) == 0U && self.focused_node == cur_id {
    self.focused_node = StableId::invalid()
    self.focus_visible = false
  }
  let _ = self.sync_slot_state_and_resolve(slot)
  layout_changed
}

///|
fn Scene::reconcile_node(
  self : Scene,
  arena : FrameArena,
  arena_idx : Int32,
  existing_slot : Int32,
  parent_slot : Int32,
) -> (Int32, Bool) {
  let can_reuse = existing_slot >= 0 &&
    self.alive[existing_slot] &&
    self.kinds[existing_slot] == arena.kinds[arena_idx] &&
    self.keys[existing_slot] == arena.keys[arena_idx]
  let slot = if can_reuse {
    existing_slot
  } else {
    if existing_slot >= 0 {
      self.free_subtree(existing_slot)
    }
    self.alloc_slot().idx
  }
  // Leaf fast-path: skip temporary Map / Array allocations when neither old nor new has children.
  let has_old_children = can_reuse && self.first_child[slot] >= 0
  let has_new_children = arena.first_child[arena_idx] >= 0
  if !has_old_children && !has_new_children {
    let layout_changed = self.write_node_fields(
      arena, arena_idx, slot, parent_slot, can_reuse,
    )
    self.text_slot[slot] = -1
    self.first_child[slot] = -1
    self.next_sibling[slot] = -1
    return (slot, !can_reuse || layout_changed)
  }
  let old_children : Array[Int32] = []
  let keyed_buckets : Map[UInt64, Array[Int32]] = Map([])
  let keyed_cursor : Map[UInt64, Int32] = Map([])
  if can_reuse {
    let mut oc = self.first_child[slot]
    while oc >= 0 {
      let pos = old_children.length()
      old_children.push(oc)
      let k = self.keys[oc]
      if k != 0UL {
        match keyed_buckets.get(k) {
          Some(arr) => arr.push(pos)
          None => keyed_buckets[k] = [pos]
        }
      }
      oc = self.next_sibling[oc]
    }
  }
  let used = FixedArray::make(old_children.length(), false)
  let self_layout_changed = self.write_node_fields(
    arena, arena_idx, slot, parent_slot, can_reuse,
  )
  self.first_child[slot] = -1
  self.next_sibling[slot] = -1

  let arena_children : Array[Int32] = []
  let matched_slots : Array[Int32] = []
  let mut unkeyed_cursor = 0
  let mut ac = arena.first_child[arena_idx]
  while ac >= 0 {
    let akey = arena.keys[ac]
    let mut matched = -1
    if akey != 0UL {
      match keyed_buckets.get(akey) {
        Some(bucket) => {
          let start = match keyed_cursor.get(akey) {
            Some(c) => c
            None => 0
          }
          if start < bucket.length() {
            let pos = bucket[start]
            used[pos] = true
            matched = old_children[pos]
            keyed_cursor[akey] = start + 1
          }
        }
        None => ()
      }
    } else {
      while unkeyed_cursor < old_children.length() {
        let i = unkeyed_cursor
        unkeyed_cursor = unkeyed_cursor + 1
        if !used[i] && self.keys[old_children[i]] == 0UL {
          used[i] = true
          matched = old_children[i]
          break
        }
      }
    }
    arena_children.push(ac)
    matched_slots.push(matched)
    ac = arena.next_sibling[ac]
  }
  for i = 0; i < old_children.length(); i = i + 1 {
    if !used[i] {
      self.free_subtree(old_children[i])
    }
  }
  let mut subtree_changed = !can_reuse ||
    self_layout_changed ||
    old_children.length() != arena_children.length()
  let target_arena_idx = arena.text_target_idx[arena_idx]
  self.text_slot[slot] = -1
  let mut prev_child_slot = -1
  for i = 0; i < arena_children.length(); i = i + 1 {
    let (child_slot, child_changed) = self.reconcile_node(
      arena,
      arena_children[i],
      matched_slots[i],
      slot,
    )
    if target_arena_idx >= 0 && arena_children[i] == target_arena_idx {
      self.text_slot[slot] = child_slot
    }
    if child_changed ||
      (i < old_children.length() && child_slot != old_children[i]) {
      subtree_changed = true
    }
    if prev_child_slot < 0 {
      self.first_child[slot] = child_slot
    } else {
      self.next_sibling[prev_child_slot] = child_slot
    }
    prev_child_slot = child_slot
  }
  if subtree_changed {
    self.measure_cache[slot] = MeasureCache2::empty()
  }
  (slot, subtree_changed)
}

///|
pub fn Scene::children_ids(self : Scene, id : StableId) -> Array[StableId] {
  let out : Array[StableId] = []
  guard self.is_valid(id) else { return out }
  let mut c = self.first_child[id.idx]
  while c >= 0 {
    out.push({ idx: c, gen: self.slot_gen[c], })
    c = self.next_sibling[c]
  }
  out
}

///|
/// Pure deterministic semantic tree dump (Tier 0 headless verification).
/// Escapes control characters and quotes so every node stays on a single line.
pub fn Scene::dump_tree(self : Scene) -> String {
  if !self.is_valid(self.root) {
    return "<empty>\n"
  }
  let buf = StringBuilder()
  self.dump_node(self.root.idx, 0, buf)
  buf.to_string()
}

///|
fn write_escaped_text(s : String, buf : StringBuilder) -> Unit {
  for ch in s {
    match ch {
      '\\' => buf.write_string("\\\\")
      '"' => buf.write_string("\\\"")
      '\n' => buf.write_string("\\n")
      '\r' => buf.write_string("\\r")
      '\t' => buf.write_string("\\t")
      _ => buf.write_char(ch)
    }
  }
}

///|
fn Scene::dump_node(
  self : Scene,
  slot : Int32,
  depth : Int32,
  buf : StringBuilder,
) -> Unit {
  for i = 0; i < depth; i = i + 1 {
    buf.write_string("  ")
  }
  let kind_name = match self.kinds[slot] {
    Box => "Box"
    Text => "Text"
  }
  let r = self.rects[slot]
  buf.write_string(
    "\{kind_name}#\{slot}@\{self.slot_gen[slot]} key=\{self.keys[slot]} rect=(\{r.x},\{r.y},\{r.w},\{r.h})",
  )
  if self.kinds[slot] is Text {
    buf.write_string(" text=\"")
    write_escaped_text(self.texts[slot], buf)
    buf.write_char('"')
  }
  if self.action_slot[slot] >= 0 {
    buf.write_string(
      " action=(\{self.action_scope[slot]},\{self.action_slot[slot]})",
    )
  }
  buf.write_char('\n')
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.dump_node(c, depth + 1, buf)
    c = self.next_sibling[c]
  }
}

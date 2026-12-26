///|
/// Single reusable non-generic SoA frame arena populated by `element::lower`.
/// Satisfies R1 (no fn/trait-object fields), R2 (zero user generics), R3 (integer links).
struct FrameArena {
  keys : Array[UInt64]
  kinds : Array[NodeKindTag]
  parents : Array[Int32]
  first_child : Array[Int32]
  last_child : Array[Int32]
  next_sibling : Array[Int32]
  layouts : Array[LayoutStyle]
  paints : Array[PaintStyle?]
  text_idx : Array[Int32]
  texts : Array[String]
  text_styles : Array[TextStyle]
  action_scope : Array[Int32]
  action_slot : Array[Int32]
  control_flags : Array[UInt32]
  delta_idx : Array[Int32]
  /// The first `deltas_count` are in use (`deltas_with_room`).
  mut deltas_pool : FixedArray[Array[StateDelta]]
  mut deltas_count : Int32
  text_target_idx : Array[Int32]
  // P2.3: Zero-spacer Double virtual scroll columns (zero closures, R1/R2/R3)
  vl_row_h : Array[Double]
  vl_total_rows : Array[Int32]
  vl_first_row : Array[Int32]
  vl_bucket_h : Array[Double]
  vl_rendered_bucket : Array[Int32]
  // P2.7/P2.8: Lazy cold metadata side-table (focus scopes, keymaps, overlay layers).
  // Kept strictly out of hot push_box/push_text/reconcile paths so web_preview.wasm stays <100KB.
  mut cold : ArenaColdData?
  mut root : Int32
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
    paints: [],
    text_idx: [],
    texts: [],
    text_styles: [],
    action_scope: [],
    action_slot: [],
    control_flags: [],
    delta_idx: [],
    deltas_pool: [],
    deltas_count: 0,
    text_target_idx: [],
    vl_row_h: [],
    vl_total_rows: [],
    vl_first_row: [],
    vl_bucket_h: [],
    vl_rendered_bucket: [],
    cold: None,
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
  self.paints.clear()
  self.text_idx.clear()
  self.texts.clear()
  self.text_styles.clear()
  self.action_scope.clear()
  self.action_slot.clear()
  self.control_flags.clear()
  self.delta_idx.clear()
  self.deltas_count = 0
  self.text_target_idx.clear()
  self.vl_row_h.clear()
  self.vl_total_rows.clear()
  self.vl_first_row.clear()
  self.vl_bucket_h.clear()
  self.vl_rendered_bucket.clear()
  self.cold = None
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
    if safe_row_h > 0.0 {
      self.control_flags[box_idx] = self.control_flags[box_idx] |
        ctrl_virtual_list
    } else {
      self.control_flags[box_idx] = self.control_flags[box_idx] &
        ctrl_virtual_list.lnot()
    }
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
  self.paints.push(paint)
  self.text_idx.push(-1)
  self.action_scope.push(action_scope)
  self.action_slot.push(action_slot)
  self.control_flags.push(control_flags)
  self.push_deltas(state_deltas)
  self.text_target_idx.push(-1)
  self.vl_row_h.push(0.0)
  self.vl_total_rows.push(0)
  self.vl_first_row.push(0)
  self.vl_bucket_h.push(0.0)
  self.vl_rendered_bucket.push(0)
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
  self.paints.push(paint)
  let tidx = self.texts.length()
  self.texts.push(text)
  self.text_styles.push(style)
  self.text_idx.push(tidx)
  self.action_scope.push(action_scope)
  self.action_slot.push(action_slot)
  self.control_flags.push(control_flags)
  self.push_deltas(state_deltas)
  self.text_target_idx.push(-1)
  self.vl_row_h.push(0.0)
  self.vl_total_rows.push(0)
  self.vl_first_row.push(0)
  self.vl_bucket_h.push(0.0)
  self.vl_rendered_bucket.push(0)
  if parent >= 0 {
    self.link_child(parent, idx)
  }
  idx
}

///|
fn FrameArena::push_deltas(
  self : FrameArena,
  deltas : Array[StateDelta],
) -> Unit {
  let at = self.deltas_count
  guard deltas.length() > 0 else {
    self.delta_idx.push(-1)
    return
  }
  self.deltas_pool = deltas_with_room(self.deltas_pool, at)
  self.deltas_pool[at] = deltas
  self.deltas_count = at + 1
  self.delta_idx.push(at)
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
  // Nonzero only after placing a complete container. Measuring a new
  // constraint can replace descendant text shapes even at the same final size.
  mut order : Array[Int32]?
  mut rtl : Bool
  mut floating : Absolute?
  mut placed_nodes : UInt64
  mut placed_pct_w : Float
  mut placed_pct_h : Float
  mut valid0 : Bool
  mut wq0 : Int32
  mut hq0 : Int32
  mut pwq0 : Int32
  mut phq0 : Int32
  mut fwq0 : Int32
  mut out_w0 : Float
  mut out_h0 : Float
  mut valid1 : Bool
  mut wq1 : Int32
  mut hq1 : Int32
  mut pwq1 : Int32
  mut phq1 : Int32
  mut fwq1 : Int32
  mut out_w1 : Float
  mut out_h1 : Float
  mut next_evict : Int32
}

///|
fn MeasureCache2::empty() -> MeasureCache2 {
  {
    order: None,
    rtl: false,
    floating: None,
    placed_nodes: 0UL,
    placed_pct_w: 0.0,
    placed_pct_h: 0.0,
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
pub struct AcceptedHitEntry {
  priv parent : Int32
  priv press : PressInsets?
  id : StableId
  /// Those of a `ShownNode`, held here because every scan reads them.
  priv rect : @nb.Rect
  priv clip : @nb.Rect
  priv finer : FrameRounds?
  layout_rect : @nb.Rect
  map : NodeMap
  has_action : Bool
  action_scope : Int32
  action_slot : Int32
  scrollable : Bool
  control_flags : UInt32
  has_style_deltas : Bool
  /// `Scene::accepted_text`, for `ctrl_text_input`.
  text : NodeMap?
}

///|
/// Per-node change bits stored in `Scene::node_dirty` (one `Byte` per slot).
pub let node_dirty_none : Byte = 0x00

///|
/// This node's own layout inputs (box dimensions or text metrics) changed.
pub let node_dirty_self_layout : Byte = 0x01

///|
/// A descendant carries an uncleared layout change; invalidation stopped here.
pub let node_dirty_subtree_layout : Byte = 0x02

///|
/// This node's own paint inputs (paint, state deltas, glyph colours) changed.
pub let node_dirty_self_paint : Byte = 0x04

///|
/// A descendant carries an uncleared paint change (reserved for Phase 2 layer caching).
pub let node_dirty_subtree_paint : Byte = 0x08

///|
/// This node contributed a change to a field frozen in `AcceptedHitEntry`.
pub let node_dirty_hit : Byte = 0x10

///|
/// This node is currently enqueued for in-place Relayout Boundary re-placement. Tracked
/// separately from `node_dirty_self_layout`, which only records that a change happened.
pub let node_dirty_queued : Byte = 0x20

///|
/// Single retained `Scene` indexed by generational `StableId(idx, gen)`.
/// Satisfies R1, R2, R3 strictly (zero closures, zero generics, integer IDs only).
struct Scene {
  slot_gen : Array[UInt32]
  alive : Array[Bool]
  free_slots : Array[Int32]
  keys : Array[UInt64]
  kinds : Array[NodeKindTag]
  parents : Array[Int32]
  first_child : Array[Int32]
  next_sibling : Array[Int32]
  child_marks : Array[Byte]
  layouts : Array[LayoutStyle]
  paints : Array[PaintStyle?]
  texts : Array[String]
  text_styles : Array[TextStyle]
  rects : Array[LayoutRect]
  scroll_x : Array[Double]
  scroll_y : Array[Double]
  action_scope : Array[Int32]
  action_slot : Array[Int32]
  // M1.2 interaction state columns & refcounted structural StyleTable
  control_flags : Array[UInt32]
  disabled_here : Array[Bool]
  style_ids : Array[Int32]
  state_masks : Array[UInt32]
  resolved_paints : Array[PaintProps]
  scroll_pending_settle : Array[Bool]
  scroll_pending_scope : Array[Int32]
  scroll_pending_slot : Array[Int32]
  // P2.2: Outer ctrl_text_input -> inner Text slot link & sparse pure-data TextOverlay map
  text_slot : Array[Int32]
  text_overlays : Map[Int32, TextOverlay]
  // P2.3: Zero-spacer Double virtual scroll columns (cleared on both free_subtree & alloc_slot)
  vl_row_h : Array[Double]
  vl_total_rows : Array[Int32]
  vl_first_row : Array[Int32]
  vl_bucket_h : Array[Double]
  vl_rendered_bucket : Array[Int32]
  vl_origin_d : Array[Double]
  vl_total_h_d : Array[Double]
  // P2.7/P2.8: Lazy cold state (focus scopes, keymaps, overlay stack, key index).
  // Never touched by hot Scene::new/alloc_slot/free_subtree/reconcile/write_node_fields so
  // examples/web_preview.wasm stays strictly <100KB via wasm-gc DCE.
  mut cold : SceneColdState?
  style_table : StyleTable
  // Per-node incremental change bits (one byte per slot, grown by `alloc_slot`,
  // zeroed by `free_subtree`). Drives Relayout Boundary pruning without a tree walk.
  node_dirty : Array[Byte]
  // Slots marked `node_dirty_self_layout` by an incremental primitive that are provable
  // Relayout Boundaries, so `Scene::layout` can re-place them in place instead of
  // re-running flex over their siblings.
  relayout_leaves : Array[Int32]
  // 2-slot quantized (1/64 pt) measurement cache per slot
  measure_cache : Array[MeasureCache2]
  mut layout_computed : UInt64
  mut layout_reused : UInt64
  mut layout_passes : Int32
  mut measure_hits : Int32
  mut measure_misses : Int32
  // Cached whole-paragraph shaping per text slot. The `shaped_*` keys describe the shape held here
  // and mean nothing without one.
  shaped : Array[ShapedParagraph?]
  shaped_text : Array[String]
  shaped_max_wq : Array[Int32]
  shaped_wrapped : Array[Bool]
  // The effective style each held shape was made from.
  shaped_style : Array[TextStyle]
  stale_shape_ids : Array[UInt32]
  /// Shapes of `fresh_epoch`, newer than `font_epoch`, that a pass let go of: the host moved
  /// the epoch mid-pass. Only `discard_if_font_epoch_moved` releases them.
  fresh_shape_ids : Array[UInt32]
  mut fresh_epoch : UInt32
  // ADR-3: set by `layout_box`'s placement loop when it placed this container's children at
  // non-decreasing `y` with no vertical overlap. It rides on exactly the invalidation of
  // that loop -- any structural change already has to re-place the children, or layout
  // itself would be wrong -- and `set_layout_rect` clears it because that writes rects
  // behind layout's back. False is always the safe answer.
  children_y_sorted : Array[Bool]
  // ADR-3 viewport culling: the largest distance, in logical pt, that any live node's own
  // paint is known to reach outside its layout rect -- shadow spread, focus outline, the
  // padding/border a text anchor sits at, and glyph ink measured from that anchor. Grown at
  // the single write point of each of those inputs and NEVER reset, so a stale value can
  // only ever be too large, which culls less rather than culling something visible.
  mut cull_reach_pt : Float
  // Cleared for good the first time a negative margin, padding or gap is installed.
  //
  // ADR-3 sibling break rule: `encode_node` may stop at the first child starting below the
  // clip only while every remaining subtree is TOP-CONTAINED -- no descendant paints above
  // its own subtree root's top. Four things uphold that, and each is checked rather than
  // assumed:
  //   1. this flag, so every placement offset inside a container's box is non-negative;
  //   2. `layout_box` clamping both free spaces with `max_f(0.0, ...)`, so `justify_content`
  //      and `align_items` overflow downward and never upward;
  //   3. `max_scroll_d` returning `(0.0, 0.0)` for non-`Clip`, so the only containers whose
  //      `child_origin_d` lifts children above their own top also clip them away;
  //   4. `cull_xforms_idle`, which answers for settled transforms too, and
  //      `invalidate_placement`, which retires `children_y_sorted` along the whole ancestor
  //      chain whenever a rect is written behind `layout_box`'s back.
  // Reach is orthogonal: `stop_below` already carries `cull_reach_pt`.
  mut cull_layout_ordered : Bool
  // Whether a paint ever had a `BoxFill` or a blur: without one, counting extended nodes reads
  // no paint.
  mut had_fill : Bool
  // The live nodes whose paint asks for a blur, in view or not.
  mut blur_count : Int32
  // Frozen last-Accepted flat hit-test snapshot (published ONLY on SubmitResult::Accepted)
  mut accepted_hits : Array[AcceptedHitEntry]
  // Cumulative `accepted_hits` rebuilds, so tests can pin the `dirty_hit` skip behaviour.
  mut accepted_hits_rebuilds : UInt32
  // The nodes whose hit entries were made, and the walks over the tree for an active focus trap or
  // for what can take focus. Counted where they run, so a frame that says it reused can be checked.
  mut hit_nodes_made : UInt64
  mut focus_walks : UInt32
  // Set whenever anything `publish_keymap_dfs` bakes into `AcceptedKeymapSnapshot` changes:
  // bindings, scope flags, `action_*`, `ctrl_disabled`, structure or the layer set. Lives on
  // `Scene` rather than in the cold tables so `reconcile` can raise it without pulling
  // `SceneColdState` into `examples/web_preview`'s call graph.
  mut keymap_dirty : Bool
  // Cumulative `accepted_keymap` flattens, so the `keymap_dirty` gate is observable the same
  // way `accepted_hits_rebuilds` makes the `dirty_hit` gate observable.
  mut accepted_keymap_rebuilds : UInt32
  // False while the cold key index may name slots `reconcile` has since reused for another
  // key. Every cold key entry point rebuilds the index from the live tree before answering,
  // which is what lets `find_unique_by_key` be exact without a `sync_cold_after_reconcile`.
  // A plain scalar for the same reason as `keymap_dirty`: `reconcile` must be able to clear
  // it without naming `SceneColdState`.
  mut cold_index_valid : Bool
  mut accepted_frame_id : UInt32
  mut accepted_viewport_w_pt : Float
  mut accepted_viewport_h_pt : Float
  mut mutated_since_accept : Bool
  // While `changes_in` runs: the scene had changed before it.
  mut mutated_before : Bool
  // Viewport, font epoch, pointer capture, hover/focus & scroll inertia state
  mut root : StableId
  mut frame_id : UInt32
  mut font_epoch : UInt32
  mut dirty : UInt32
  mut hovered_node : StableId
  mut hovered_chain : Array[StableId]
  mut focused_node : StableId
  mut focus_visible : Bool
  mut last_pointer_x : Float
  mut last_pointer_y : Float
  mut has_pointer_pos : Bool
  mut pointer_in_captured : Bool
  mut captured_pointer : StableId
  mut captured_seq_id : UInt32
  /// `captured_pointer` in the frame the press was in, with no action when it has only a look for one.
  mut captured_hit : AcceptedHitEntry?
  // Invalid while nothing coasts, whatever the speeds below say.
  mut inertia_target : StableId
  mut inertia_vx : Float
  mut inertia_vy : Float
  mut inertia_last_ns : UInt64
  mut os_momentum_active : Bool
  mut last_scrolled_slot : Int32
  mut precise_settle_slot : Int32
  mut precise_settle_deadline_ns : UInt64
  mut settled_scrolls : SettledScroll?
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
    child_marks: [],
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
    disabled_here: [],
    style_ids: [],
    state_masks: [],
    resolved_paints: [],
    scroll_pending_settle: [],
    scroll_pending_scope: [],
    scroll_pending_slot: [],
    text_slot: [],
    text_overlays: Default::default(),
    vl_row_h: [],
    vl_total_rows: [],
    vl_first_row: [],
    vl_bucket_h: [],
    vl_rendered_bucket: [],
    vl_origin_d: [],
    vl_total_h_d: [],
    cold: None,
    style_table: StyleTable::new(),
    node_dirty: [],
    relayout_leaves: [],
    measure_cache: [],
    layout_computed: 0UL,
    layout_reused: 0UL,
    layout_passes: 0,
    measure_hits: 0,
    measure_misses: 0,
    shaped: [],
    shaped_text: [],
    shaped_max_wq: [],
    shaped_wrapped: [],
    shaped_style: [],
    stale_shape_ids: [],
    fresh_shape_ids: [],
    fresh_epoch: 0U,
    children_y_sorted: [],
    cull_reach_pt: 0.0,
    cull_layout_ordered: true,
    had_fill: false,
    blur_count: 0,
    accepted_hits: [],
    accepted_hits_rebuilds: 0U,
    hit_nodes_made: 0UL,
    focus_walks: 0U,
    keymap_dirty: true,
    accepted_keymap_rebuilds: 0U,
    cold_index_valid: true,
    accepted_frame_id: 0U,
    accepted_viewport_w_pt: 0.0,
    accepted_viewport_h_pt: 0.0,
    mutated_since_accept: true,
    mutated_before: false,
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
    captured_hit: None,
    inertia_target: StableId::invalid(),
    inertia_vx: 0.0,
    inertia_vy: 0.0,
    inertia_last_ns: 0UL,
    os_momentum_active: false,
    last_scrolled_slot: -1,
    precise_settle_slot: -1,
    precise_settle_deadline_ns: 0UL,
    settled_scrolls: None,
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
  self.accepted_frame_id == 0U || self.is_mutated_since_accept()
}

///|
pub fn Scene::dirty_flags(self : Scene) -> UInt32 {
  self.dirty
}

///|
pub fn Scene::mark_dirty(self : Scene, flags : UInt32) -> Unit {
  if (flags & dirty_view) != 0U {
    // Only cascade dirty_paint here; Scene::reconcile promotes dirty_layout strictly when
    // subtree geometry/structure/text metrics actually change (enabling zero-layout Theme swaps).
    self.dirty = self.dirty | flags | dirty_paint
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
/// Cumulative placement work (computed nodes, reused nodes) across passes.
/// A reused subtree counts its root and descendants exactly once.
pub fn Scene::layout_work(self : Scene) -> (UInt64, UInt64) {
  (self.layout_computed, self.layout_reused)
}

///|
/// Geometry writes outside reconciliation bypass its bottom-up invalidation.
fn Scene::invalidate_placement(self : Scene, slot : Int32) -> Unit {
  let mut i = slot
  while i >= 0 {
    self.measure_cache[i].placed_nodes = 0UL
    i = self.parents[i]
  }
  self.retire_child_order(slot)
}

///|
/// ADR-3: the one way the sibling stop rule is retired. `layout_box` records how it ordered
/// a container's children in `children_y_sorted`, and that record stops describing the tree
/// the moment a rect is written from anywhere else -- `set_layout_rect`, or an overlay layer
/// anchored after the placement loop already ran. Every such writer calls this, so the rule
/// has one record point and one retire point instead of a case per writer.
fn Scene::retire_child_order(self : Scene, slot : Int32) -> Unit {
  let mut i = slot
  while i >= 0 {
    self.children_y_sorted[i] = false
    i = self.parents[i]
  }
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
      self.invalidate_placement(id.idx)
      self.rects[id.idx] = next
      self.dirty = self.dirty | dirty_hit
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
    if (self.control_flags[slot] & ctrl_virtual_list) != 0U ||
      r.w > 0.0 ||
      r.h > 0.0 {
      let (max_sx, max_sy) = self.max_scroll_d(slot)
      nx = nx.clamp(min=0.0, max=max_sx)
      ny = ny.clamp(min=0.0, max=max_sy)
    }
    if nx != self.scroll_x[slot] || ny != self.scroll_y[slot] {
      // A pending offset on an unsized node still needs its first clamp.
      if r.w <= 0.0 && r.h <= 0.0 {
        self.invalidate_placement(slot)
      }
      self.scroll_x[slot] = nx
      self.scroll_y[slot] = ny
      self.dirty = self.dirty | dirty_scroll | dirty_paint | dirty_hit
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
/// Unlike the mounted window, virtual content may be shorter than the viewport.
pub fn Scene::scroll_content(self : Scene, id : StableId) -> (Double, Double) {
  guard self.is_valid(id) else { return (0.0, 0.0) }
  let r = self.rects[id.idx]
  if (self.control_flags[id.idx] & ctrl_virtual_list) != 0U {
    (r.w.to_double(), self.vl_total_h_d[id.idx])
  } else {
    (r.content_w.to_double(), r.content_h.to_double())
  }
}

///|
pub fn Scene::scroll_limits(self : Scene, id : StableId) -> (Double, Double) {
  if self.is_valid(id) {
    self.max_scroll_d(id.idx)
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
  if (self.control_flags[slot] & ctrl_virtual_list) != 0U {
    let max_sy = max_d(0.0, self.vl_total_h_d[slot] - r.h.to_double())
    (0.0, max_sy)
  } else {
    let max_sx = max_f(0.0, r.content_w - r.w).to_double()
    let max_sy = max_f(0.0, r.content_h - r.h).to_double()
    (max_sx, max_sy)
  }
}

///|
/// Grow the ADR-3 reach so it still bounds every node's own paint. Called from the single
/// write point of each input; never shrinks, because a reach that is too large only costs
/// culling while a reach that is too small would drop a visible primitive.
fn Scene::grow_cull_reach(self : Scene, pt : Float) -> Unit {
  let clean = @nb.sanitize_float(pt)
  if clean > self.cull_reach_pt {
    self.cull_reach_pt = clean
  }
}

///|
/// How far inside its own rect a text node's glyph anchor sits: `padding + border`, which is
/// where `encode_node` puts the paragraph origin. Everything anchored there -- glyph ink and
/// the `TextOverlay` rects -- reaches that much further past the rect than past the anchor.
fn Scene::text_anchor_inset_pt(self : Scene, slot : Int32) -> Float {
  let st = self.layouts[slot]
  max_f(0.0, @nb.sanitize_float(st.border_width)) +
  max_f(
    max_f(0.0, @nb.sanitize_float(st.pad_l)),
    max_f(0.0, @nb.sanitize_float(st.pad_t)),
  )
}

///|
/// How far `p`'s own shadow spread or focus outline reaches outside the layout rect, in pt.
/// Mirrors the `ceil(3 * sigma) + 1` shadow pad in `quad_paint_extents_px_d` and the
/// `outline_offset + outline_width` expansion in `encode_node`, both before pixel snapping.
fn paint_reach_pt(p : PaintProps) -> Float {
  let mut reach : Float = 0.0
  for i = 0; i < 4 && i < p.shadows.length(); i = i + 1 {
    let sh = p.shadows[i]
    if !sh.inset && sh.color.a() > 0 {
      reach = max_f(
        reach,
        sh.blur_pt * 3.0 +
        1.0 +
        max_f(0.0, sh.spread_pt) +
        max_f(sh.offset_x_pt.abs(), sh.offset_y_pt.abs()),
      )
    }
  }
  let ow = max_f(0.0, @nb.sanitize_float(p.outline_width_pt))
  if ow > 0.0 && p.outline_color.a() > 0 {
    reach = max_f(reach, @nb.sanitize_float(p.outline_offset_pt) + ow)
  }
  reach
}

///|
/// How far `r` reaches from the text anchor it is positioned against, in pt, in all four
/// directions. A rect anchored to the text origin can sit at a negative offset -- a line
/// whose `baseline_y_pt` is above its `ascent_pt` puts its selection and caret at a negative
/// `y` -- so measuring only the far edges would leave the reach short of what is drawn.
fn overlay_rect_reach_pt(r : @nb.Rect) -> Float {
  let x = @nb.sanitize_float(r.x)
  let y = @nb.sanitize_float(r.y)
  let w = @nb.sanitize_float(r.w)
  let h = @nb.sanitize_float(r.h)
  max_f(max_f(-x, x + w), max_f(-y, y + h))
}

///|
/// How far `ov`'s caret, selection and marked-underline rects reach from the text anchor.
fn text_overlay_reach_pt(ov : TextOverlay) -> Float {
  let mut reach : Float = 0.0
  match ov.caret_rect {
    Some(cr) => reach = max_f(reach, overlay_rect_reach_pt(cr))
    None => ()
  }
  for i = 0; i < ov.selection_rects.length(); i = i + 1 {
    reach = max_f(reach, overlay_rect_reach_pt(ov.selection_rects[i].rect))
  }
  for i = 0; i < ov.marked_underlines.length(); i = i + 1 {
    reach = max_f(reach, overlay_rect_reach_pt(ov.marked_underlines[i].rect))
  }
  reach
}

///|
/// ADR-3: re-grow the reach from everything a text slot currently holds.
///
/// `text_anchor_inset_pt` is part of the bound, so the reach a text slot needs changes when
/// its padding or border width grows -- with no reshape, and with no overlay rewrite. Both
/// writers that can change the inset call this, which makes growing `pad_t` on a node whose
/// shape cache still hits, or on a node that only carries an overlay, refresh the bound
/// instead of leaving it short.
fn Scene::refresh_slot_text_reach(self : Scene, slot : Int32) -> Unit {
  let inset = self.text_anchor_inset_pt(slot)
  match self.shaped[slot] {
    Some(sp) => self.grow_cull_reach(inset + shaped_ink_reach_pt(sp))
    None => ()
  }
  match self.text_overlays.get(slot) {
    Some(ov) => self.grow_cull_reach(inset + text_overlay_reach_pt(ov))
    None => ()
  }
}

///|
/// How far `sp`'s glyph ink reaches from the text anchor, in pt. Measured from the anchor
/// and not from the paragraph box, because `flex_shrink` can leave a node's rect shorter
/// than the paragraph it holds, so the ink then escapes the rect by the full paragraph size.
fn shaped_ink_reach_pt(sp : ShapedParagraph) -> Float {
  let mut reach = max_f(
    max_f(0.0, @nb.sanitize_float(sp.width_pt)),
    max_f(0.0, @nb.sanitize_float(sp.height_pt)),
  )
  for i = 0; i < sp.lines.length(); i = i + 1 {
    let ln = sp.lines[i]
    if ln.ink_right_pt <= ln.ink_left_pt || ln.ink_bottom_pt <= ln.ink_top_pt {
      continue
    }
    let base = @nb.sanitize_float(ln.baseline_y_pt)
    reach = max_f(
      reach,
      max_f(
        -(base + @nb.sanitize_float(ln.ink_top_pt)),
        base + @nb.sanitize_float(ln.ink_bottom_pt),
      ),
    )
    reach = max_f(
      reach,
      max_f(
        -@nb.sanitize_float(ln.ink_left_pt),
        @nb.sanitize_float(ln.ink_right_pt),
      ),
    )
  }
  reach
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
  let vy = if (self.control_flags[slot] & ctrl_virtual_list) != 0U {
    self.vl_origin_d[slot]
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
      // free_subtree already clears effective flags and state.
      self.style_ids[idx] = -1
      self.scroll_pending_settle[idx] = false
      self.scroll_pending_scope[idx] = -1
      self.scroll_pending_slot[idx] = -1
      self.text_slot[idx] = -1
      self.text_overlays.remove(idx)
      self.shaped[idx] = None
      self.children_y_sorted[idx] = false
      self.node_dirty[idx] = node_dirty_none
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
      self.child_marks.push(0)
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
      self.disabled_here.push(false)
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
      self.vl_origin_d.push(0.0)
      self.vl_total_h_d.push(0.0)
      self.measure_cache.push(MeasureCache2::empty())
      self.shaped.push(None)
      self.shaped_text.push("")
      self.shaped_max_wq.push(-1)
      self.shaped_wrapped.push(false)
      self.shaped_style.push(default_text_style)
      self.children_y_sorted.push(false)
      self.node_dirty.push(node_dirty_none)
      { idx, gen: 1U, }
    }
  }
}

///|
/// `sp` left the scene with an epoch other than `font_epoch`. Shapes the scene holds are synced
/// to `font_epoch` at the start of every layout, so it is newer: the host moved the epoch during
/// this pass. A still newer one drops the list, as the host already dropped its shapes.
fn Scene::let_go_fresh(self : Scene, sp : ShapedParagraph) -> Unit {
  // Epochs only grow: a shape older than the list is of a table already gone.
  if sp.shape_id == 0U || sp.font_epoch < self.fresh_epoch {
    return
  }
  if sp.font_epoch > self.fresh_epoch {
    self.fresh_shape_ids.clear()
    self.fresh_epoch = sp.font_epoch
  }
  self.fresh_shape_ids.push(sp.shape_id)
}

///|
fn Scene::retire_shape(self : Scene, slot : Int32) -> Unit {
  match self.shaped[slot] {
    Some(sp) => {
      if sp.font_epoch == self.font_epoch {
        self.stale_shape_ids.push(sp.shape_id)
      } else {
        self.let_go_fresh(sp)
      }
      self.shaped[slot] = None
    }
    None => ()
  }
}

///|
/// Is `id` a Text whose paragraph uses the fixed-width family?
pub fn Scene::is_code_text(self : Scene, id : StableId) -> Bool {
  self.is_valid(id) &&
  self.kinds[id.idx] is Text &&
  self.text_styles[id.idx].format.family() is Mono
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
  self.retire_shape(slot)
  self.style_table.release(self.style_ids[slot])
  self.style_ids[slot] = -1
  self.control_flags[slot] = 0U
  self.disabled_here[slot] = false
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
  self.apply_slot_paint(slot, None)
  self.texts[slot] = ""
  self.text_styles[slot] = default_text_style
  self.action_scope[slot] = -1
  self.action_slot[slot] = -1
  self.vl_row_h[slot] = 0.0
  self.vl_total_rows[slot] = 0
  self.vl_first_row[slot] = 0
  self.vl_bucket_h[slot] = 0.0
  self.vl_rendered_bucket[slot] = 0
  self.vl_origin_d[slot] = 0.0
  self.vl_total_h_d[slot] = 0.0
  self.measure_cache[slot] = MeasureCache2::empty()
  self.node_dirty[slot] = node_dirty_none
  self.free_slots.push(slot)
}

///|
/// Reconcile a freshly lowered `FrameArena` into the retained `Scene`,
/// preserving `StableId` across frames by key (when non-zero) or unkeyed ordinal.
pub fn Scene::reconcile(self : Scene, arena : FrameArena) -> Unit {
  self.mutated_since_accept = true
  // A whole-tree diff rewrites keys, links, actions, flags and style ids across the scene,
  // so both frozen snapshots are always republished on the next Accepted frame.
  self.dirty = self.dirty | dirty_hit
  self.keymap_dirty = true
  // Slot reuse can move a live slot from one key to another, so the cold key index no longer
  // describes the live tree until it is rebuilt or `sync_cold_after_reconcile` replaces it.
  self.cold_index_valid = false
  if arena.root < 0 {
    if self.is_valid(self.root) {
      self.free_subtree(self.root.idx)
      self.dirty = self.dirty | dirty_layout | dirty_paint
    }
    self.root = StableId::invalid()
    return
  }
  let old_root = if self.is_valid(self.root) { self.root.idx } else { -1 }
  let (root_slot, subtree_changed) = self.reconcile_node(
    arena,
    arena.root,
    old_root,
    -1,
  )
  self.root = { idx: root_slot, gen: self.slot_gen[root_slot], }
  if subtree_changed {
    self.dirty = self.dirty | dirty_layout | dirty_paint
  }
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
  let vl_flag_changed = (self.control_flags[slot] & ctrl_virtual_list) !=
    (new_flags & ctrl_virtual_list)
  let keep_var_vl = reused &&
    !vl_flag_changed &&
    (new_flags & ctrl_virtual_list) != 0U &&
    new_vl_row_h == 0.0 &&
    self.vl_row_h[slot] == 0.0
  let vl_changed = if keep_var_vl {
    false
  } else {
    vl_flag_changed ||
    self.vl_row_h[slot] != new_vl_row_h ||
    self.vl_total_rows[slot] != new_vl_total_rows ||
    self.vl_first_row[slot] != new_vl_first_row ||
    self.vl_bucket_h[slot] != new_vl_bucket_h ||
    self.vl_rendered_bucket[slot] != new_vl_rendered_bucket
  }
  let text_layout_changed = tidx >= 0 &&
    self.text_styles[slot].lays_out_unlike(new_style)
  let layout_changed = !reused ||
    editable_changed ||
    vl_changed ||
    !(self.layouts[slot] == new_layout) ||
    self.texts[slot] != new_text ||
    text_layout_changed
  if layout_changed {
    self.measure_cache[slot] = MeasureCache2::empty()
  }
  if !keep_var_vl {
    self.apply_slot_vl(
      slot, new_vl_row_h, new_vl_total_rows, new_vl_first_row, new_vl_bucket_h, new_vl_rendered_bucket,
    )
  }
  self.keys[slot] = arena.keys[arena_idx]
  self.kinds[slot] = arena.kinds[arena_idx]
  self.parents[slot] = parent_slot
  self.apply_slot_layout(slot, new_layout)
  self.apply_slot_paint(slot, arena.paints[arena_idx])
  self.apply_slot_text(slot, new_text)
  if tidx >= 0 {
    self.apply_slot_text_style(slot, new_style)
  }
  self.apply_slot_action(
    slot,
    arena.action_scope[arena_idx],
    arena.action_slot[arena_idx],
  )
  let didx = arena.delta_idx[arena_idx]
  self.apply_slot_style_deltas(
    slot,
    if didx >= 0 {
      Some(arena.deltas_pool[didx])
    } else {
      None
    },
  )
  // Runs AFTER the style intern so a `set_hovered` cleanup resolves against the new style.
  self.apply_slot_control_flags(slot, new_flags)
  let _ = self.sync_slot_state_and_resolve(slot)
  layout_changed
}

///|
/// Key zero is also a FIFO, matching unkeyed siblings by ordinal.
fn Scene::match_child_suffix(
  self : Scene,
  arena : FrameArena,
  first_old : Int32,
  first_new : Int32,
) -> Array[Int32] {
  let old : Array[Int32] = []
  let mut child = first_old
  while child >= 0 {
    old.push(child)
    child = self.next_sibling[child]
  }
  let heads : Map[UInt64, Int32] = Map([], capacity=old.length())
  let next = FixedArray::make(old.length(), -1)
  for i = old.length() - 1; i >= 0; i = i - 1 {
    let key = self.keys[old[i]]
    if heads.get(key) is Some(pos) {
      next[i] = pos
    }
    heads[key] = i
  }
  let matched : Array[Int32] = []
  let mut ac = first_new
  while ac >= 0 {
    let key = arena.keys[ac]
    if heads.get(key) is Some(pos) && pos >= 0 {
      matched.push(old[pos])
      old[pos] = -1
      heads[key] = next[pos]
    } else {
      matched.push(-1)
    }
    ac = arena.next_sibling[ac]
  }
  for slot in old {
    if slot >= 0 {
      self.free_subtree(slot)
    }
  }
  matched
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
  let self_layout_changed = self.write_node_fields(
    arena, arena_idx, slot, parent_slot, can_reuse,
  )
  let first_old = self.first_child[slot]
  let first_new = arena.first_child[arena_idx]
  self.first_child[slot] = -1
  self.next_sibling[slot] = -1
  self.text_slot[slot] = -1
  if first_old < 0 && first_new < 0 {
    return (slot, self_layout_changed)
  }

  // Equal keys in the common prefix consume the same FIFO entries as a full match.
  // Free unmatched siblings before descending to preserve slot reuse order.
  let mut old_tail = first_old
  let mut new_tail = first_new
  while old_tail >= 0 &&
        new_tail >= 0 &&
        self.keys[old_tail] == arena.keys[new_tail] {
    old_tail = self.next_sibling[old_tail]
    new_tail = arena.next_sibling[new_tail]
  }
  let mut subtree_changed = self_layout_changed ||
    old_tail >= 0 ||
    new_tail >= 0
  let matches = if old_tail >= 0 && new_tail >= 0 {
    Some(self.match_child_suffix(arena, old_tail, new_tail))
  } else {
    let mut drop = old_tail
    while drop >= 0 {
      let next = self.next_sibling[drop]
      self.free_subtree(drop)
      drop = next
    }
    None
  }

  let target_arena_idx = arena.text_target_idx[arena_idx]
  let mut old = first_old
  let mut ac = first_new
  let mut suffix_pos = 0
  let mut prev_child_slot = -1
  while ac >= 0 {
    let matched = if old != old_tail {
      let current = old
      old = self.next_sibling[old]
      current
    } else if matches is Some(slots) {
      let current = slots[suffix_pos]
      suffix_pos += 1
      current
    } else {
      -1
    }
    let (child_slot, child_changed) = self.reconcile_node(
      arena, ac, matched, slot,
    )
    if ac == target_arena_idx {
      self.text_slot[slot] = child_slot
    }
    if child_changed {
      subtree_changed = true
    }
    if prev_child_slot < 0 {
      self.first_child[slot] = child_slot
    } else {
      self.next_sibling[prev_child_slot] = child_slot
    }
    prev_child_slot = child_slot
    ac = arena.next_sibling[ac]
  }
  if subtree_changed && !self_layout_changed {
    self.measure_cache[slot] = MeasureCache2::empty()
  }
  if subtree_changed {
    // ADR-3: this loop just rebuilt `first_child`/`next_sibling`, so whatever order
    // `layout_box` recorded was for a different list.
    self.children_y_sorted[slot] = false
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

///|
/// Occupied retained slots, excluding the free list. Reading this does not build a snapshot.
pub fn Scene::live_node_count(self : Scene) -> Int32 {
  self.alive.length() - self.free_slots.length()
}

///|
/// Cumulative full-scene layout passes (including virtual-list convergence).
pub fn Scene::layout_count(self : Scene) -> Int32 {
  self.layout_passes
}

///|
/// Cumulative whole-tree work beyond layout: the nodes whose hit entries were made, refused frames
/// included, and the walks over the tree on behalf of focus.
pub fn Scene::tree_work(self : Scene) -> (UInt64, UInt32) {
  (self.hit_nodes_made, self.focus_walks)
}

///|
/// True for a live Clip container even when its current content needs no scrolling.
pub fn Scene::is_scroll_container(self : Scene, id : StableId) -> Bool {
  self.is_valid(id) && self.layouts[id.idx].overflow is Clip
}

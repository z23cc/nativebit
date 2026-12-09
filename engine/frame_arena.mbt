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
  self.root = -1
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
  priv scroll_x : Array[Float]
  priv scroll_y : Array[Float]
  priv action_scope : Array[Int32]
  priv action_slot : Array[Int32]
  priv mut root : StableId
  priv mut frame_id : UInt32
  priv mut dirty : UInt32
  priv mut captured_pointer : StableId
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
    root: StableId::invalid(),
    frame_id: 0U,
    dirty: dirty_view | dirty_layout | dirty_paint,
    captured_pointer: StableId::invalid(),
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
    self.rects[id.idx] = rect.sanitize()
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
pub fn Scene::set_scroll_offset(
  self : Scene,
  id : StableId,
  sx : Float,
  sy : Float,
) -> Unit {
  if self.is_valid(id) {
    self.scroll_x[id.idx] = @nb.sanitize_float(sx)
    self.scroll_y[id.idx] = @nb.sanitize_float(sy)
    self.dirty = self.dirty | dirty_scroll | dirty_paint
  }
}

///|
pub fn Scene::scroll_offset(self : Scene, id : StableId) -> (Float, Float)? {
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
/// Computes absolute coordinates on demand by walking ancestors and subtracting scroll offsets.
pub fn Scene::abs_rect(self : Scene, id : StableId) -> @nb.Rect? {
  guard self.is_valid(id) else { return None }
  let r = self.rects[id.idx]
  let mut ax = r.x
  let mut ay = r.y
  let mut cur = self.parents[id.idx]
  while cur >= 0 {
    let pr = self.rects[cur]
    ax = ax + pr.x - self.scroll_x[cur]
    ay = ay + pr.y - self.scroll_y[cur]
    cur = self.parents[cur]
  }
  Some(@nb.Rect::new(ax, ay, r.w, r.h))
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
  self.alive[slot] = false
  self.parents[slot] = -1
  self.first_child[slot] = -1
  self.next_sibling[slot] = -1
  self.paints[slot] = None
  self.texts[slot] = ""
  self.action_scope[slot] = -1
  self.action_slot[slot] = -1
  self.free_slots.push(slot)
}

///|
/// Reconcile a freshly lowered `FrameArena` into the retained `Scene`,
/// preserving `StableId` across frames by key (when non-zero) or unkeyed ordinal.
pub fn Scene::reconcile(self : Scene, arena : FrameArena) -> Unit {
  if arena.root < 0 {
    if self.is_valid(self.root) {
      self.free_subtree(self.root.idx)
    }
    self.root = StableId::invalid()
    return
  }
  let old_root = if self.is_valid(self.root) { self.root.idx } else { -1 }
  let root_slot = self.reconcile_node(arena, arena.root, old_root, -1)
  self.root = { idx: root_slot, gen: self.slot_gen[root_slot], }
}

///|
fn Scene::write_node_fields(
  self : Scene,
  arena : FrameArena,
  arena_idx : Int32,
  slot : Int32,
  parent_slot : Int32,
) -> Unit {
  self.keys[slot] = arena.keys[arena_idx]
  self.kinds[slot] = arena.kinds[arena_idx]
  self.parents[slot] = parent_slot
  self.layouts[slot] = arena.layouts[arena_idx]
  let pidx = arena.paint_idx[arena_idx]
  self.paints[slot] = if pidx >= 0 { Some(arena.paints[pidx]) } else { None }
  let tidx = arena.text_idx[arena_idx]
  if tidx >= 0 {
    self.texts[slot] = arena.texts[tidx]
    self.text_styles[slot] = arena.text_styles[tidx]
  } else {
    self.texts[slot] = ""
  }
  self.action_scope[slot] = arena.action_scope[arena_idx]
  self.action_slot[slot] = arena.action_slot[arena_idx]
}

///|
fn Scene::reconcile_node(
  self : Scene,
  arena : FrameArena,
  arena_idx : Int32,
  existing_slot : Int32,
  parent_slot : Int32,
) -> Int32 {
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
  self.write_node_fields(arena, arena_idx, slot, parent_slot)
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
  let mut prev_child_slot = -1
  for i = 0; i < arena_children.length(); i = i + 1 {
    let child_slot = self.reconcile_node(
      arena,
      arena_children[i],
      matched_slots[i],
      slot,
    )
    if prev_child_slot < 0 {
      self.first_child[slot] = child_slot
    } else {
      self.next_sibling[prev_child_slot] = child_slot
    }
    prev_child_slot = child_slot
  }
  slot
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

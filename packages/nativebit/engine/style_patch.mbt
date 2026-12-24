///|
/// Interaction state bitmask constants (`docs/phase1-spec.md` §2.3).
pub let state_none : UInt32 = 0U

///|
pub let state_hover : UInt32 = 1U

///|
pub let state_active : UInt32 = 2U

///|
pub let state_focus_visible : UInt32 = 4U

///|
pub let state_disabled : UInt32 = 8U

///|
/// Pure value wrapper for interaction `StateMask` bitsets.
#derive(Eq, Debug)
pub(all) struct StateMask(UInt32)

///|
pub fn StateMask::none() -> StateMask {
  StateMask(state_none)
}

///|
pub fn StateMask::hover() -> StateMask {
  StateMask(state_hover)
}

///|
pub fn StateMask::active() -> StateMask {
  StateMask(state_active)
}

///|
pub fn StateMask::focus_visible() -> StateMask {
  StateMask(state_focus_visible)
}

///|
pub fn StateMask::disabled() -> StateMask {
  StateMask(state_disabled)
}

///|
pub fn StateMask::or(self : StateMask, other : StateMask) -> StateMask {
  StateMask(self.0 | other.0)
}

///|
pub fn StateMask::contains(self : StateMask, other : StateMask) -> Bool {
  (self.0 & other.0) == other.0
}

///|
/// Control behavior flags stored as a sparse bitmask column on `Scene`.
/// `ctrl_disabled` is the sole M1.2 behavior gate suppressing Hover/Active/Focus/Click.
pub let ctrl_none : UInt32 = 0U

///|
pub let ctrl_focusable : UInt32 = 1U

///|
pub let ctrl_disabled : UInt32 = 2U

///|
pub let ctrl_scroll_only : UInt32 = 4U

///|
pub let ctrl_text_input : UInt32 = 8U

///|
pub let ctrl_editable_text : UInt32 = 16U

///|
pub let ctrl_virtual_list : UInt32 = 32U

///|
pub let ctrl_clip_rounded : UInt32 = 64U

///|
/// A roving member that activates on keyboard navigation.
pub let ctrl_roving_choice : UInt32 = 128U

///|
/// The controlled choice used when Tab enters a roving group.
pub let ctrl_roving_selected : UInt32 = 256U

///|
/// Stop pointer hit searches at this surface after testing its children.
/// Unlike ctrl_disabled, this does not affect the subtree or its AX state.
pub let ctrl_pointer_barrier : UInt32 = 512U

///|
/// Internal gutter text. The following sibling is the editable text it labels.
pub let ctrl_text_line_numbers : UInt32 = 1024U

///|
/// Which node in here takes input is a secret, as with the keys of a PIN pad: an input trace does
/// not name it. Covers the subtree and changes nothing else.
pub let ctrl_secret_input : UInt32 = 2048U

///|
/// Exclude a temporary obstacle from traversal without preventing focus restoration.
pub let ctrl_skip_tab : UInt32 = 4096U

///|
/// Native focus, including any active composition, belongs to the hosted control.
pub let ctrl_host_view : UInt32 = 8192U

///|
// Field presence bitmask constants for `PaintPatch` (pure scalar value, zero closures).
let patch_bg : UInt32 = 1U

///|
let patch_border_color : UInt32 = 2U

///|
let patch_shadow_color : UInt32 = 4U

///|
let patch_shadow_blur : UInt32 = 8U

///|
let patch_shadow_offset_x : UInt32 = 16U

///|
let patch_shadow_offset_y : UInt32 = 32U

///|
let patch_opacity : UInt32 = 64U

///|
let patch_outline_width : UInt32 = 128U

///|
let patch_outline_color : UInt32 = 256U

///|
let patch_outline_offset : UInt32 = 512U

///|
let patch_text_color : UInt32 = 1024U

///|
fn canonical_float(v : Float) -> Float {
  let clean = @nb.sanitize_float(v)
  // Normalize -0.0 to +0.0 so structural hash and Float equality never diverge.
  if clean == 0.0 {
    0.0
  } else {
    clean
  }
}

///|
/// Canonicalize all float fields (NaN/Inf/-0.0 -> +0.0) and zero unset fields so
/// hash, structural equality, interned StyleTable storage, and direct resolution agree bit-for-bit.
fn canonicalize_patch(p : PaintPatch) -> PaintPatch {
  let f = p.fields
  {
    fields: f,
    bg: if (f & patch_bg) != 0U {
      p.bg
    } else {
      @nb.Color::transparent()
    },
    border_color: if (f & patch_border_color) != 0U {
      p.border_color
    } else {
      @nb.Color::transparent()
    },
    shadow_color: if (f & patch_shadow_color) != 0U {
      p.shadow_color
    } else {
      @nb.Color::transparent()
    },
    shadow_blur_pt: if (f & patch_shadow_blur) != 0U {
      canonical_float(p.shadow_blur_pt)
    } else {
      0.0
    },
    shadow_offset_x_pt: if (f & patch_shadow_offset_x) != 0U {
      canonical_float(p.shadow_offset_x_pt)
    } else {
      0.0
    },
    shadow_offset_y_pt: if (f & patch_shadow_offset_y) != 0U {
      canonical_float(p.shadow_offset_y_pt)
    } else {
      0.0
    },
    opacity: if (f & patch_opacity) != 0U {
      canonical_float(p.opacity)
    } else {
      1.0
    },
    outline_width_pt: if (f & patch_outline_width) != 0U {
      canonical_float(p.outline_width_pt)
    } else {
      0.0
    },
    outline_color: if (f & patch_outline_color) != 0U {
      p.outline_color
    } else {
      @nb.Color::transparent()
    },
    outline_offset_pt: if (f & patch_outline_offset) != 0U {
      canonical_float(p.outline_offset_pt)
    } else {
      0.0
    },
    text_color: if (f & patch_text_color) != 0U {
      p.text_color
    } else {
      @nb.Color::transparent()
    },
  }
}

///|
fn canonicalize_deltas(deltas : Array[StateDelta]) -> Array[StateDelta] {
  deltas.map(d => { mask: d.mask, patch: canonicalize_patch(d.patch), })
}

///|
/// Pure-value visual override patch (`docs/phase1-spec.md` §2.3, 4B design).
/// Can be constructed fluently or stored as shared `Theme` constants with zero closure allocations.
/// Intentionally excludes `border_width` (layout-only single source of truth); focus rings use
/// non-layout `outline_*`.
#derive(Eq, Debug)
pub(all) struct PaintPatch {
  fields : UInt32
  bg : @nb.Color
  border_color : @nb.Color
  shadow_color : @nb.Color
  shadow_blur_pt : Float
  shadow_offset_x_pt : Float
  shadow_offset_y_pt : Float
  opacity : Float
  outline_width_pt : Float
  outline_color : @nb.Color
  outline_offset_pt : Float
  text_color : @nb.Color
}

///|
pub fn PaintPatch::new() -> PaintPatch {
  {
    fields: 0U,
    bg: @nb.Color::transparent(),
    border_color: @nb.Color::transparent(),
    shadow_color: @nb.Color::transparent(),
    shadow_blur_pt: 0.0,
    shadow_offset_x_pt: 0.0,
    shadow_offset_y_pt: 0.0,
    opacity: 1.0,
    outline_width_pt: 0.0,
    outline_color: @nb.Color::transparent(),
    outline_offset_pt: 0.0,
    text_color: @nb.Color::transparent(),
  }
}

///|
/// Ergonomic constructor alias matching spec `.state(mask, patch().bg(c))`.
pub fn patch() -> PaintPatch {
  PaintPatch::new()
}

///|
pub fn PaintPatch::bg(self : PaintPatch, color : @nb.Color) -> PaintPatch {
  { ..self, fields: self.fields | patch_bg, bg: color, }
}

///|
pub fn PaintPatch::border_color(
  self : PaintPatch,
  color : @nb.Color,
) -> PaintPatch {
  { ..self, fields: self.fields | patch_border_color, border_color: color, }
}

///|
pub fn PaintPatch::shadow(
  self : PaintPatch,
  color : @nb.Color,
  blur_pt : Float,
  offset_x_pt~ : Float = 0.0,
  offset_y_pt~ : Float = 0.0,
) -> PaintPatch {
  {
    ..self,
    fields: self.fields |
    patch_shadow_color |
    patch_shadow_blur |
    patch_shadow_offset_x |
    patch_shadow_offset_y,
    shadow_color: color,
    shadow_blur_pt: canonical_float(blur_pt),
    shadow_offset_x_pt: canonical_float(offset_x_pt),
    shadow_offset_y_pt: canonical_float(offset_y_pt),
  }
}

///|
pub fn PaintPatch::opacity(self : PaintPatch, v : Float) -> PaintPatch {
  { ..self, fields: self.fields | patch_opacity, opacity: canonical_float(v), }
}

///|
pub fn PaintPatch::outline(
  self : PaintPatch,
  width_pt : Float,
  color : @nb.Color,
  offset_pt~ : Float = 2.0,
) -> PaintPatch {
  {
    ..self,
    fields: self.fields |
    patch_outline_width |
    patch_outline_color |
    patch_outline_offset,
    outline_width_pt: canonical_float(width_pt),
    outline_color: color,
    outline_offset_pt: canonical_float(offset_pt),
  }
}

///|
pub fn PaintPatch::text_color(
  self : PaintPatch,
  color : @nb.Color,
) -> PaintPatch {
  { ..self, fields: self.fields | patch_text_color, text_color: color, }
}

///|
/// Declarative interaction rule pairing a required `StateMask` with a pure `PaintPatch`.
#derive(Eq, Debug)
pub(all) struct StateDelta {
  mask : StateMask
  patch : PaintPatch
}

///|
/// Resolved per-slot paint properties output by the single pure `resolve_paint_props()` function.
/// Contains base/overridden `PaintStyle` scalars plus non-layout `outline_*` and optional text color.
#derive(Eq, Debug)
pub(all) struct PaintProps {
  has_quad : Bool
  bg : @nb.Color
  border_color : @nb.Color
  radius : @nb.Corners
  shadow_color : @nb.Color
  shadow_blur_pt : Float
  shadow_offset_x_pt : Float
  shadow_offset_y_pt : Float
  opacity : Float
  outline_width_pt : Float
  outline_color : @nb.Color
  outline_offset_pt : Float
  has_text_color : Bool
  text_color : @nb.Color
}

///|
pub fn PaintProps::default() -> PaintProps {
  {
    has_quad: false,
    bg: @nb.Color::transparent(),
    border_color: @nb.Color::transparent(),
    radius: @nb.Corners::zero(),
    shadow_color: @nb.Color::transparent(),
    shadow_blur_pt: 0.0,
    shadow_offset_x_pt: 0.0,
    shadow_offset_y_pt: 0.0,
    opacity: 1.0,
    outline_width_pt: 0.0,
    outline_color: @nb.Color::transparent(),
    outline_offset_pt: 0.0,
    has_text_color: false,
    text_color: @nb.Color::transparent(),
  }
}

///|
/// Single pure property-channel resolution function (`docs/phase1-spec.md` §2.3).
/// For each `(StableId, Prop)` channel independently, the first matching `StateDelta` in
/// declaration order setting that property wins; unset properties fall back to `base`.
/// M1.2 evaluates instantaneously (`spec_idx = -1`); Phase 2 plugs analytic springs here.
pub fn resolve_paint_props(
  base : PaintStyle?,
  deltas : Array[StateDelta],
  state_mask : UInt32,
) -> PaintProps {
  let (has_base, bp) = match base {
    Some(p) => (true, p)
    None => (false, PaintStyle::default())
  }
  let mut has_quad = has_base
  let mut bg = bp.bg
  let mut border_color = bp.border_color
  let radius = bp.radius
  let mut shadow_color = bp.shadow_color
  let mut shadow_blur_pt = bp.shadow_blur_pt
  let mut shadow_offset_x_pt = bp.shadow_offset_x_pt
  let mut shadow_offset_y_pt = bp.shadow_offset_y_pt
  let mut opacity = bp.opacity
  let mut outline_width_pt : Float = 0.0
  let mut outline_color = @nb.Color::transparent()
  let mut outline_offset_pt : Float = 0.0
  let mut has_text_color = false
  let mut text_color = @nb.Color::transparent()

  if state_mask != 0U && deltas.length() > 0 {
    let mut resolved_bits : UInt32 = 0U
    for i = 0; i < deltas.length(); i = i + 1 {
      let d = deltas[i]
      if d.mask.0 == 0U || (state_mask & d.mask.0) != d.mask.0 {
        continue
      }
      let p = d.patch
      let avail = p.fields & resolved_bits.lnot()
      if avail == 0U {
        continue
      }
      if (avail & patch_bg) != 0U {
        bg = p.bg
        has_quad = true
      }
      if (avail & patch_border_color) != 0U {
        border_color = p.border_color
        has_quad = true
      }
      if (avail & patch_shadow_color) != 0U {
        shadow_color = p.shadow_color
        has_quad = true
      }
      if (avail & patch_shadow_blur) != 0U {
        shadow_blur_pt = canonical_float(p.shadow_blur_pt)
      }
      if (avail & patch_shadow_offset_x) != 0U {
        shadow_offset_x_pt = canonical_float(p.shadow_offset_x_pt)
      }
      if (avail & patch_shadow_offset_y) != 0U {
        shadow_offset_y_pt = canonical_float(p.shadow_offset_y_pt)
      }
      if (avail & patch_opacity) != 0U {
        opacity = canonical_float(p.opacity)
      }
      if (avail & patch_outline_width) != 0U {
        outline_width_pt = canonical_float(p.outline_width_pt)
      }
      if (avail & patch_outline_color) != 0U {
        outline_color = p.outline_color
      }
      if (avail & patch_outline_offset) != 0U {
        outline_offset_pt = canonical_float(p.outline_offset_pt)
      }
      if (avail & patch_text_color) != 0U {
        has_text_color = true
        text_color = p.text_color
      }
      resolved_bits = resolved_bits | avail
    }
  }

  {
    has_quad,
    bg,
    border_color,
    radius,
    shadow_color,
    shadow_blur_pt,
    shadow_offset_x_pt,
    shadow_offset_y_pt,
    opacity,
    outline_width_pt,
    outline_color,
    outline_offset_pt,
    has_text_color,
    text_color,
  }
}

///|
fn fnv_mix_u32(h : UInt64, v : UInt32) -> UInt64 {
  let prime : UInt64 = 0x100000001b3UL
  let x = v.to_uint64()
  let mut acc = (h ^ (x & 0xFFUL)) * prime
  acc = (acc ^ ((x >> 8) & 0xFFUL)) * prime
  acc = (acc ^ ((x >> 16) & 0xFFUL)) * prime
  (acc ^ ((x >> 24) & 0xFFUL)) * prime
}

///|
fn hash_state_deltas(deltas : Array[StateDelta]) -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fnv_mix_u32(h, deltas.length().reinterpret_as_uint())
  for i = 0; i < deltas.length(); i = i + 1 {
    let d = deltas[i]
    let p = d.patch
    h = fnv_mix_u32(h, d.mask.0)
    h = fnv_mix_u32(h, p.fields)
    if (p.fields & patch_bg) != 0U {
      h = fnv_mix_u32(h, p.bg.0)
    }
    if (p.fields & patch_border_color) != 0U {
      h = fnv_mix_u32(h, p.border_color.0)
    }
    if (p.fields & patch_shadow_color) != 0U {
      h = fnv_mix_u32(h, p.shadow_color.0)
    }
    if (p.fields & patch_shadow_blur) != 0U {
      h = fnv_mix_u32(
        h,
        canonical_float(p.shadow_blur_pt).reinterpret_as_uint(),
      )
    }
    if (p.fields & patch_shadow_offset_x) != 0U {
      h = fnv_mix_u32(
        h,
        canonical_float(p.shadow_offset_x_pt).reinterpret_as_uint(),
      )
    }
    if (p.fields & patch_shadow_offset_y) != 0U {
      h = fnv_mix_u32(
        h,
        canonical_float(p.shadow_offset_y_pt).reinterpret_as_uint(),
      )
    }
    if (p.fields & patch_opacity) != 0U {
      h = fnv_mix_u32(h, canonical_float(p.opacity).reinterpret_as_uint())
    }
    if (p.fields & patch_outline_width) != 0U {
      h = fnv_mix_u32(
        h,
        canonical_float(p.outline_width_pt).reinterpret_as_uint(),
      )
    }
    if (p.fields & patch_outline_color) != 0U {
      h = fnv_mix_u32(h, p.outline_color.0)
    }
    if (p.fields & patch_outline_offset) != 0U {
      h = fnv_mix_u32(
        h,
        canonical_float(p.outline_offset_pt).reinterpret_as_uint(),
      )
    }
    if (p.fields & patch_text_color) != 0U {
      h = fnv_mix_u32(h, p.text_color.0)
    }
  }
  h
}

///|
fn patch_equal_canonical(a : PaintPatch, b : PaintPatch) -> Bool {
  if a.fields != b.fields {
    return false
  }
  let f = a.fields
  if (f & patch_bg) != 0U && a.bg != b.bg {
    return false
  }
  if (f & patch_border_color) != 0U && a.border_color != b.border_color {
    return false
  }
  if (f & patch_shadow_color) != 0U && a.shadow_color != b.shadow_color {
    return false
  }
  if (f & patch_shadow_blur) != 0U &&
    canonical_float(a.shadow_blur_pt) != canonical_float(b.shadow_blur_pt) {
    return false
  }
  if (f & patch_shadow_offset_x) != 0U &&
    canonical_float(a.shadow_offset_x_pt) !=
    canonical_float(b.shadow_offset_x_pt) {
    return false
  }
  if (f & patch_shadow_offset_y) != 0U &&
    canonical_float(a.shadow_offset_y_pt) !=
    canonical_float(b.shadow_offset_y_pt) {
    return false
  }
  if (f & patch_opacity) != 0U &&
    canonical_float(a.opacity) != canonical_float(b.opacity) {
    return false
  }
  if (f & patch_outline_width) != 0U &&
    canonical_float(a.outline_width_pt) != canonical_float(b.outline_width_pt) {
    return false
  }
  if (f & patch_outline_color) != 0U && a.outline_color != b.outline_color {
    return false
  }
  if (f & patch_outline_offset) != 0U &&
    canonical_float(a.outline_offset_pt) != canonical_float(b.outline_offset_pt) {
    return false
  }
  if (f & patch_text_color) != 0U && a.text_color != b.text_color {
    return false
  }
  true
}

///|
fn deltas_equal(a : Array[StateDelta], b : Array[StateDelta]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i].mask != b[i].mask || !patch_equal_canonical(a[i].patch, b[i].patch) {
      return false
    }
  }
  true
}

///|
/// Pure structural hash table with Scene-slot reference counting (`docs/phase1-spec.md` §2.3).
/// Automatically reclaims unused styles across Theme changes without any `theme_epoch`.
/// Strictly satisfies R1/R2/R3 (zero closures, zero generics, integer IDs only).
priv struct StyleTable {
  /// As many as `refcounts` are in use (`deltas_with_room`).
  mut entries : FixedArray[Array[StateDelta]]
  hashes : Array[UInt64]
  refcounts : Array[Int32]
  next_in_bucket : Array[Int32]
  free_ids : Array[Int32]
  buckets : Map[UInt64, Int32]
  mut live_entries : Int32
}

///|
/// `pool` with room for one more after the `used` ones. Every element type of an `Array` that grows
/// costs the Web preview seven functions, and this one grows in two places only.
fn deltas_with_room(
  pool : FixedArray[Array[StateDelta]],
  used : Int32,
) -> FixedArray[Array[StateDelta]] {
  if used < pool.length() {
    return pool
  }
  let grown = FixedArray::make(used * 2 + 8, [])
  for i in 0..<used {
    grown[i] = pool[i]
  }
  grown
}

///|
fn StyleTable::new() -> StyleTable {
  {
    entries: [],
    hashes: [],
    refcounts: [],
    next_in_bucket: [],
    free_ids: [],
    buckets: Map([]),
    live_entries: 0,
  }
}

///|
fn StyleTable::intern(self : StyleTable, deltas : Array[StateDelta]) -> Int32 {
  if deltas.length() == 0 {
    return -1
  }
  // Canonicalize BEFORE hashing, comparing, and storing so raw struct literals with
  // NaN / +Inf / -0.0 can never poison a shared StyleTable entry.
  let canonical = canonicalize_deltas(deltas)
  let h = hash_state_deltas(canonical)
  let mut cur = match self.buckets.get(h) {
    Some(head) => head
    None => -1
  }
  while cur >= 0 {
    if self.refcounts[cur] > 0 && deltas_equal(self.entries[cur], canonical) {
      self.refcounts[cur] = self.refcounts[cur] + 1
      return cur
    }
    cur = self.next_in_bucket[cur]
  }
  let prev_head = match self.buckets.get(h) {
    Some(head) => head
    None => -1
  }
  let id = match self.free_ids.pop() {
    Some(reused) => {
      self.entries[reused] = canonical
      self.hashes[reused] = h
      self.refcounts[reused] = 1
      self.next_in_bucket[reused] = prev_head
      reused
    }
    None => {
      let idx = self.refcounts.length()
      self.entries = deltas_with_room(self.entries, idx)
      self.entries[idx] = canonical
      self.hashes.push(h)
      self.refcounts.push(1)
      self.next_in_bucket.push(prev_head)
      idx
    }
  }
  self.buckets[h] = id
  self.live_entries = self.live_entries + 1
  id
}

///|
fn StyleTable::release(self : StyleTable, id : Int32) -> Unit {
  if id < 0 || id >= self.refcounts.length() {
    return
  }
  let rc = self.refcounts[id]
  if rc <= 0 {
    return
  }
  if rc > 1 {
    self.refcounts[id] = rc - 1
    return
  }
  self.refcounts[id] = 0
  let h = self.hashes[id]
  if self.buckets.get(h) is Some(head) {
    if head == id {
      let nxt = self.next_in_bucket[id]
      if nxt < 0 {
        self.buckets.remove(h)
      } else {
        self.buckets[h] = nxt
      }
    } else {
      let mut prev = head
      while prev >= 0 {
        let nxt = self.next_in_bucket[prev]
        if nxt == id {
          self.next_in_bucket[prev] = self.next_in_bucket[id]
          break
        }
        prev = nxt
      }
    }
  }
  self.next_in_bucket[id] = -1
  self.entries[id] = []
  self.hashes[id] = 0UL
  self.free_ids.push(id)
  self.live_entries = self.live_entries - 1
}

///|
fn StyleTable::get(self : StyleTable, id : Int32) -> Array[StateDelta] {
  if id < 0 || id >= self.refcounts.length() || self.refcounts[id] <= 0 {
    []
  } else {
    self.entries[id]
  }
}

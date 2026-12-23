///|
/// Pure-value UI persistence slice (`docs/phase2-batch2-spec.md` §2.4).
/// Strictly zero `Msg`, zero closures, zero JSON dependency, zero `web_preview` bytes.
pub let ui_persist_slice_version : Int32 = 1

///|
/// Exact IEEE-754 bit-pattern scroll anchor for deterministic lossless serialization.
#derive(Eq, Debug)
pub(all) enum ScrollAnchor {
  PlainScroll(UInt64, UInt64, UInt64) // (key, sx_bits, sy_bits)
  VirtualListAnchor(UInt64, Int32, UInt64, UInt64) // (key, first_row, offset_in_row_bits, row_h_bits)
}

///|
/// Pure scalar UI snapshot exported from `Scene::export_ui_slice()`.
/// Never includes IME composition state, `LiveState`, hover, inertia, or window coordinates.
#derive(Eq, Debug)
pub(all) struct UiPersistSlice {
  version : Int32
  focused_key : UInt64
  scrolls : Array[ScrollAnchor]
}

///|
/// Sterbenz-exact encoding of a `VirtualList` scroll offset `sy` into `(first_row, offset_in_row)`.
/// Guarantees `first_row * row_h + offset_in_row` round-trips bit-for-bit identically to `sy`
/// when `row_h` is unchanged (including `sy = 1_999_000.1`, `row_h = 20.0`).
pub fn encode_vl_anchor(sy : Double, row_h : Double) -> (Int32, Double) {
  let sy_c = if sy.is_nan() || sy.is_inf() || sy <= 0.0 { 0.0 } else { sy }
  if row_h.is_nan() || row_h.is_inf() || row_h <= 0.0 {
    return (0, 0.0)
  }
  let mut n = (sy_c / row_h).floor().to_int()
  if n < 0 {
    n = 0
  }
  let mut p = n.to_double() * row_h
  if p > sy_c && n > 0 {
    n = n - 1
    p = n.to_double() * row_h
  }
  let mut off = sy_c - p
  if off < 0.0 {
    off = 0.0
  }
  (n, off)
}

///|
/// Decode a `VirtualListAnchor` back into a `Double` scroll offset:
/// - When `current_row_h` has the exact same IEEE-754 bit pattern as `saved_row_h_bits`,
///   returns `first_row * current_row_h + offset_in_row` (bitwise exact round-trip).
/// - When `current_row_h` changed (e.g. font-size switch), keeps `first_row` anchored and
///   proportionally scales `offset_in_row` clamped to `[0, current_row_h]`.
pub fn decode_vl_anchor(
  first_row : Int32,
  offset_bits : UInt64,
  saved_row_h_bits : UInt64,
  current_row_h : Double,
) -> Double {
  let cur_h = if current_row_h.is_nan() ||
    current_row_h.is_inf() ||
    current_row_h <= 0.0 {
    return 0.0
  } else {
    current_row_h
  }
  let safe_row = if first_row > 0 { first_row } else { 0 }
  let raw_off = offset_bits.reinterpret_as_double()
  let safe_off = if raw_off.is_nan() || raw_off.is_inf() || raw_off < 0.0 {
    0.0
  } else {
    raw_off
  }
  if cur_h.reinterpret_as_uint64() == saved_row_h_bits {
    safe_row.to_double() * cur_h + safe_off
  } else {
    let saved_h = saved_row_h_bits.reinterpret_as_double()
    let scaled_off = if !saved_h.is_nan() && !saved_h.is_inf() && saved_h > 0.0 {
      let s = safe_off * cur_h / saved_h
      if s < 0.0 {
        0.0
      } else if s > cur_h {
        cur_h
      } else {
        s
      }
    } else {
      0.0
    }
    safe_row.to_double() * cur_h + scaled_off
  }
}

///|
fn Scene::collect_key_counts_dfs(
  self : Scene,
  slot : Int32,
  counts : Map[UInt64, Int32],
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let k = self.keys[slot]
  if k != 0UL {
    match counts.get(k) {
      Some(n) => counts[k] = n + 1
      None => counts[k] = 1
    }
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.collect_key_counts_dfs(c, counts)
    c = self.next_sibling[c]
  }
}

///|
fn Scene::export_scrolls_dfs(
  self : Scene,
  slot : Int32,
  counts : Map[UInt64, Int32],
  out : Array[ScrollAnchor],
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let k = self.keys[slot]
  if k != 0UL && counts.get(k) == Some(1) {
    let flags = self.control_flags[slot]
    if (flags & ctrl_virtual_list) != 0U && self.vl_row_h[slot] > 0.0 {
      let rh = self.vl_row_h[slot]
      let (fr, off) = encode_vl_anchor(self.scroll_y[slot], rh)
      out.push(
        VirtualListAnchor(
          k,
          fr,
          off.reinterpret_as_uint64(),
          rh.reinterpret_as_uint64(),
        ),
      )
    } else if (flags & ctrl_virtual_list) == 0U &&
      self.layouts[slot].overflow is Clip {
      let (max_sx, max_sy) = self.max_scroll_d(slot)
      if max_sx > 0.0 ||
        max_sy > 0.0 ||
        self.scroll_x[slot] != 0.0 ||
        self.scroll_y[slot] != 0.0 {
        out.push(
          PlainScroll(
            k,
            self.scroll_x[slot].reinterpret_as_uint64(),
            self.scroll_y[slot].reinterpret_as_uint64(),
          ),
        )
      }
    }
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.export_scrolls_dfs(c, counts, out)
    c = self.next_sibling[c]
  }
}

///|
/// Export a pure-scalar `UiPersistSlice` from the retained `Scene`:
/// - Unkeyed (`key == 0UL`) or duplicated keys are skipped.
/// - `VirtualList` containers export exact `(first_row, offset_in_row, row_h)` anchors.
/// - Plain scrollable containers export exact IEEE-754 `Double` bit patterns `(sx, sy)`.
pub fn Scene::export_ui_slice(self : Scene) -> UiPersistSlice {
  let counts : Map[UInt64, Int32] = Map([])
  if self.is_valid(self.root) {
    self.collect_key_counts_dfs(self.root.idx, counts)
  }
  let focused_key = if self.is_valid(self.focused_node) {
    let fk = self.keys[self.focused_node.idx]
    if fk != 0UL && counts.get(fk) == Some(1) {
      fk
    } else {
      0UL
    }
  } else {
    0UL
  }
  let scrolls : Array[ScrollAnchor] = []
  if self.is_valid(self.root) {
    self.export_scrolls_dfs(self.root.idx, counts, scrolls)
  }
  { version: ui_persist_slice_version, focused_key, scrolls, }
}

///|
/// Return `Some(row_h)` iff `id` is a live `VirtualList` whose data & layout height are
/// ready (`total_rows > 0 && row_h > 0 && rect.h > 0`) for anchor scroll restoration.
pub fn Scene::virtual_list_restore_ready(
  self : Scene,
  id : StableId,
) -> Double? {
  if !self.is_valid(id) {
    return None
  }
  let slot = id.idx
  if (self.control_flags[slot] & ctrl_virtual_list) == 0U {
    return None
  }
  if self.vl_total_rows[slot] > 0 &&
    self.vl_row_h[slot] > 0.0 &&
    self.rects[slot].h > 0.0 {
    Some(self.vl_row_h[slot])
  } else {
    None
  }
}

///|
/// Attempt to restore keyboard focus onto `id` iff it is currently valid, focusable,
/// non-disabled, visible, and inside any active Trap / above `inert_floor` / non-`Exiting`.
pub fn Scene::try_restore_focus(
  self : Scene,
  id : StableId,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  reveal~ : Bool = true,
) -> Bool {
  if !self.is_valid(id) || !self.is_valid(self.root) {
    return false
  }
  let trap_slot = self.find_active_trap_slot()
  let sub_root = if trap_slot >= 0 { trap_slot } else { self.root.idx }
  let vis = self.collect_visible_focusables_in_subtree(
    sub_root, viewport_w_pt, viewport_h_pt,
  )
  if !contains_i32(vis, id.idx) {
    return false
  }
  if reveal {
    self.reveal_focus(id)
  }
  let _ = self.set_focused(id, true)
  self.record_roving_focus()
  true
}

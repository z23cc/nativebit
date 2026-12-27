///|
/// Quantize a logical `pt` dimension to 1/64 pt integer buckets for measurement caching.
/// Negative values represent unconstrained (`-1`).
fn quantize_pt(v : Float) -> Int32 {
  let clean = @nb.sanitize_float(v)
  if clean < 0.0 {
    -1
  } else {
    (clean * (64.0 : Float)).round().to_int()
  }
}

///|
#cfg(not(target="wasm-gc"))
fn max_f(a : Float, b : Float) -> Float {
  if a > b {
    a
  } else {
    b
  }
}

///|
/// Sharing this hot helper keeps the wasm-gc preview small.
#cfg(target="wasm-gc")
#inline(never)
fn max_f(a : Float, b : Float) -> Float {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn min_f(a : Float, b : Float) -> Float {
  if a < b {
    a
  } else {
    b
  }
}

///|
/// Keep the array bounds check in one place across the layout passes on wasm-gc.
fn Scene::layout_at(self : Scene, slot : Int32) -> LayoutStyle {
  self.layouts[slot]
}

///|
/// Compute border-box inner insets `(pl, pr, pt, pb, pad_h, pad_v)` identically for both
/// `measure_node` and `layout_box` so floating-point associativity matches bit-for-bit.
fn box_edges(st : LayoutStyle) -> (Float, Float, Float, Float, Float, Float) {
  let bw = max_f(0.0, @nb.sanitize_float(st.border_width))
  let pl = max_f(0.0, @nb.sanitize_float(st.pad_l)) + bw
  let pr = max_f(0.0, @nb.sanitize_float(st.pad_r)) + bw
  let pt = max_f(0.0, @nb.sanitize_float(st.pad_t)) + bw
  let pb = max_f(0.0, @nb.sanitize_float(st.pad_b)) + bw
  (pl, pr, pt, pb, pl + pr, pt + pb)
}

///|
fn resolve_dim(d : Dim, pct_basis : Float) -> Float? {
  match d {
    Auto => None
    Pt(v) => Some(max_f(0.0, @nb.sanitize_float(v)))
    Pct(p) =>
      if pct_basis >= 0.0 {
        Some(max_f(0.0, pct_basis * @nb.sanitize_float(p) / (100.0 : Float)))
      } else {
        None
      }
  }
}

///|
#inline(never)
fn LayoutStyle::limit(
  self : LayoutStyle,
  horizontal : Bool,
  value : Float,
  basis : Float,
) -> Float {
  clamp_min_max(
    value,
    if horizontal {
      self.min_w()
    } else {
      self.min_h()
    },
    if horizontal {
      self.max_w()
    } else {
      self.max_h()
    },
    basis,
  )
}

///|
fn clamp_min_max(
  v : Float,
  min_d : Dim,
  max_d : Dim,
  pct_basis : Float,
) -> Float {
  let mut out = max_f(0.0, v)
  match resolve_dim(max_d, pct_basis) {
    Some(mx) => out = min_f(out, mx)
    None => ()
  }
  match resolve_dim(min_d, pct_basis) {
    Some(mn) => out = max_f(out, mn)
    None => ()
  }
  out
}

///|
pub fn Scene::measure_cache_stats(self : Scene) -> (Int32, Int32) {
  (self.measure_hits, self.measure_misses)
}

///|
pub fn Scene::reset_measure_cache_stats(self : Scene) -> Unit {
  self.measure_hits = 0
  self.measure_misses = 0
}

///|
pub fn Scene::font_epoch(self : Scene) -> UInt32 {
  self.font_epoch
}

///|
pub fn Scene::shaped_paragraph(self : Scene, id : StableId) -> ShapedParagraph? {
  if self.is_valid(id) {
    self.shaped[id.idx]
  } else {
    None
  }
}

///|
fn[T : TextLayoutPort] Scene::sync_font_epoch(self : Scene, shaper : T) -> Unit {
  let host_epoch = shaper.font_epoch()
  if host_epoch != self.font_epoch {
    // Host is the single source of truth for font_epoch; never release old-epoch IDs.
    self.stale_shape_ids.clear()
    for i = 0; i < self.shaped.length(); i = i + 1 {
      match self.shaped[i] {
        Some(sp) => if sp.font_epoch != host_epoch { self.shaped[i] = None }
        None => ()
      }
      self.measure_cache[i] = MeasureCache2::empty()
    }
    self.font_epoch = host_epoch
  }
}

///|
fn[T : TextLayoutPort] Scene::flush_stale_shapes(
  self : Scene,
  shaper : T,
) -> Unit {
  for i = 0; i < self.stale_shape_ids.length(); i = i + 1 {
    shaper.release_shape(self.stale_shape_ids[i])
  }
  self.stale_shape_ids.clear()
}

///|
/// Release all pending `stale_shape_ids` and live `shaped[*]` handles belonging to `self`
/// without bumping the host's shared `font_epoch` (P3.1 shared-domain window teardown).
/// Only calls `shaper.release_shape` when `shaper.font_epoch() == self.font_epoch`;
/// unconditionally clears all shape caches and `measure_cache` afterwards.
/// Cold Runtime-only method (unreachable from `examples/web_preview.wasm` -> 0 B / 0 funcs).
pub fn[T : TextLayoutPort] Scene::release_all_shapes(
  self : Scene,
  shaper : T,
) -> Unit {
  let host_epoch = shaper.font_epoch()
  if host_epoch != 0U && host_epoch == self.font_epoch {
    for i = 0; i < self.stale_shape_ids.length(); i = i + 1 {
      let sid = self.stale_shape_ids[i]
      if sid != 0U {
        shaper.release_shape(sid)
      }
    }
  }
  self.stale_shape_ids.clear()
  for i = 0; i < self.shaped.length(); i = i + 1 {
    match self.shaped[i] {
      Some(sp) => {
        self.shaped[i] = None
        if host_epoch != 0U && sp.font_epoch == host_epoch && sp.shape_id != 0U {
          shaper.release_shape(sp.shape_id)
        }
      }
      None => ()
    }
    self.measure_cache[i] = MeasureCache2::empty()
  }
}

///|
/// Whether the host's font epoch moved away from `before`, the epoch a shaping pass started at.
/// The epoch is the host's and may be shared by several scenes, so it can move in the middle of
/// a pass; a pass that saw it move holds shapes of a font table that is gone. Then every shape
/// of the current epoch the scene holds or let go of during the pass is released exactly once,
/// shapes of earlier epochs are never released, and the scene forgets them all as on
/// `NeedReshape`, so the next layout shapes against the current table.
pub fn[T : TextLayoutPort] Scene::discard_if_font_epoch_moved(
  self : Scene,
  shaper : T,
  before : UInt32,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Bool {
  let now = shaper.font_epoch()
  guard now != before else { return false }
  if now != 0U {
    // Each id is in at most one place: a shape leaves `shaped` for
    // `stale_shape_ids` (synced epoch) or `fresh_shape_ids` (newer), or is released.
    if self.font_epoch != now {
      self.stale_shape_ids.clear()
    }
    if self.fresh_epoch == now {
      for id in self.fresh_shape_ids {
        self.stale_shape_ids.push(id)
      }
    }
    self.flush_stale_shapes(shaper)
    for shape in self.shaped {
      if shape is Some(sp) && sp.font_epoch == now && sp.shape_id != 0U {
        shaper.release_shape(sp.shape_id)
      }
    }
  }
  // Forgets every shape and cache without releasing anything more.
  self.on_submit_result(NeedReshape, viewport_w_pt, viewport_h_pt)
  true
}

///|

///|
/// Returns true iff every visual line in `sp` ended at a hard `'\n'` or end-of-string
/// AND contains no secondary Unicode line-break controls (`\r`, `\v`, `\f`, NEL, LS, PS)
/// whose break behavior could differ between `max_w=0` and `max_w>0` across shapers.
fn is_unwrapped_shape(text : String, sp : ShapedParagraph) -> Bool {
  let len = text.length()
  for i = 0; i < sp.lines.length(); i = i + 1 {
    let ln = sp.lines[i]
    let start_pos = ln.utf16_start
    let end_pos = start_pos + ln.utf16_len
    if end_pos < len && text.code_unit_at(end_pos).to_int() != 0x0A {
      return false
    }
    // Only text that does not wrap has the blanks at the end of a line in its width. Every
    // character that hangs is in here, and one that does not costs no more than a new shape.
    if end_pos > start_pos {
      let last = text.code_unit_at(end_pos - 1).to_int()
      if last <= 0x20 || (last >= 0x1680 && last <= 0x3000) {
        return false
      }
    }
    let mut k = start_pos
    while k < end_pos && k < len {
      let c = text.code_unit_at(k).to_int()
      if c == 0x0B ||
        c == 0x0C ||
        c == 0x0D ||
        c == 0x85 ||
        c == 0x2028 ||
        c == 0x2029 {
        return false
      }
      k = k + 1
    }
  }
  true
}

///|
fn[T : TextLayoutPort] Scene::ensure_text_shaped(
  self : Scene,
  slot : Int32,
  max_w_pt : Float,
  shaper : T,
) -> ShapedParagraph {
  let text = self.texts[slot]
  let source = self.text_styles[slot]
  let ops = source.format.ops
  let style = match ops {
    Some(ops) => (ops.effective)(self, slot)
    None => source
  }
  // C1: Non-wrapping text (single-line TextInput) always shapes unconstrained (-1.0), unless an
  // ellipsis has to know the width it must fit.
  // Negative or non-finite max_w_pt also means unconstrained (-1.0);
  // >= 0.0 means constrained wrapping (0.0 = narrowest wrap, distinct from unconstrained).
  let unconstrained = (!style.wrap && !style.format.ellipsis()) ||
    !max_w_pt.is_finite() ||
    max_w_pt < 0.0
  let wrap_w : Float = if unconstrained { -1.0 } else { max_w_pt }
  let max_wq = quantize_pt(wrap_w)
  // ADR-3: the reach also covers the anchor inset, which can have grown since the shape was
  // cached. Refresh before any early return, or a wider `pad_t` on an unchanged paragraph
  // would leave the bound short of the ink.
  self.refresh_slot_text_reach(slot)
  let epoch = shaper.font_epoch()
  let mut old = 0U
  let mut reuse = 0U
  match self.shaped[slot] {
    Some(existing) => {
      let held = self.shaped_style[slot]
      if existing.font_epoch == self.font_epoch &&
        self.shaped_text[slot] == text &&
        quantize_pt(held.font_size_pt) == quantize_pt(style.font_size_pt) {
        let fits = !unconstrained &&
          existing.width_pt <= wrap_w + (1.0 : Float) / (64.0 : Float)
        // Below 0 for a shape made without a width, which no narrower box can match.
        let held_wq = self.shaped_max_wq[slot]
        if held_wq == max_wq ||
          (if self.shaped_wrapped[slot] {
            fits && max_wq <= held_wq
          } else {
            unconstrained || fits
          }) {
          match style.format.ops_with(held.format) {
            Some(ops) =>
              match (ops.compare)(held, style) {
                Same => return existing
                Colors => reuse = existing.shape_id
                Lines => ()
              }
            None => return existing
          }
        }
      }
      // A shape goes back only to the table that made it. The host epoch can
      // move during this layout (a shared table reset by another shape), and
      // an earlier table's ids mean nothing to the current one.
      if existing.font_epoch == epoch {
        old = existing.shape_id
      } else {
        reuse = 0U
      }
    }
    None => ()
  }
  let sp = match ops {
    Some(ops) => shaper.shape_styled((ops.request)(text, style, wrap_w, reuse))
    None => shaper.shape_paragraph(text, style.font_size_pt, wrap_w)
  }
  if old != 0U && shaper.font_epoch() == epoch {
    shaper.release_shape(old)
  }
  let sp = match ops {
    Some(ops) => (ops.space)(self, slot, sp)
    None => sp
  }
  self.shaped[slot] = Some(sp)
  // ADR-3: the only writer of `shaped`, so this also covers a reshape triggered by
  // `set_text` through `flush_relayout_boundaries`. The anchor inset is added rather than
  // maxed, because glyphs reach that far past an anchor already sitting inside the rect.
  self.grow_cull_reach(
    self.text_anchor_inset_pt(slot) + shaped_ink_reach_pt(sp),
  )
  self.shaped_text[slot] = text
  self.shaped_max_wq[slot] = max_wq
  self.shaped_wrapped[slot] = !is_unwrapped_shape(text, sp)
  self.shaped_style[slot] = style
  sp
}

///|
/// Lookup / update the 2-slot quantized measurement cache for `slot`.
fn Scene::measure_cache_get(
  self : Scene,
  slot : Int32,
  wq : Int32,
  hq : Int32,
  pwq : Int32,
  phq : Int32,
  fwq : Int32,
) -> (Float, Float)? {
  let c = self.measure_cache[slot]
  if c.valid0 &&
    c.wq0 == wq &&
    c.hq0 == hq &&
    c.pwq0 == pwq &&
    c.phq0 == phq &&
    c.fwq0 == fwq {
    Some((c.out_w0, c.out_h0))
  } else if c.valid1 &&
    c.wq1 == wq &&
    c.hq1 == hq &&
    c.pwq1 == pwq &&
    c.phq1 == phq &&
    c.fwq1 == fwq {
    Some((c.out_w1, c.out_h1))
  } else {
    None
  }
}

///|
fn Scene::measure_cache_put(
  self : Scene,
  slot : Int32,
  wq : Int32,
  hq : Int32,
  pwq : Int32,
  phq : Int32,
  fwq : Int32,
  out_w : Float,
  out_h : Float,
) -> Unit {
  let c = self.measure_cache[slot]
  c.placed_nodes = 0UL
  if !c.valid0 || (c.valid1 && c.next_evict == 0) {
    c.valid0 = true
    c.wq0 = wq
    c.hq0 = hq
    c.pwq0 = pwq
    c.phq0 = phq
    c.fwq0 = fwq
    c.out_w0 = out_w
    c.out_h0 = out_h
    c.next_evict = 1
  } else {
    c.valid1 = true
    c.wq1 = wq
    c.hq1 = hq
    c.pwq1 = pwq
    c.phq1 = phq
    c.fwq1 = fwq
    c.out_w1 = out_w
    c.out_h1 = out_h
    c.next_evict = 0
  }
}

///|
/// Compute intrinsic/desired border-box size `(w_pt, h_pt)` for `slot`.
/// `avail_w`/`avail_h` carry available wrapping space (`-1.0` = unconstrained);
/// `pct_w`/`pct_h` carry parent definite inner basis for `Dim::Pct` (`-1.0` when parent axis is `Auto`);
/// `forced_w` (`>= 0.0`) overrides the node's own border-box width during flex re-measurement so
/// measured height ALWAYS matches the exact width `layout_box` will place this node at.
fn[T : TextLayoutPort] Scene::measure_node(
  self : Scene,
  slot : Int32,
  avail_w : Float,
  avail_h : Float,
  pct_w : Float,
  pct_h : Float,
  shaper : T,
  forced_w~ : Float = -1.0,
) -> (Float, Float) {
  shaper.flow_box(self, slot, false)
  let wq = quantize_pt(avail_w)
  let hq = quantize_pt(avail_h)
  let pwq = quantize_pt(pct_w)
  let phq = quantize_pt(pct_h)
  let fwq = quantize_pt(forced_w)
  match self.measure_cache_get(slot, wq, hq, pwq, phq, fwq) {
    Some(hit) => {
      self.measure_hits = self.measure_hits + 1
      return hit
    }
    None => ()
  }
  self.measure_misses = self.measure_misses + 1

  let st = self.layout_at(slot)
  let (_, _, _, _, pad_h, pad_v) = box_edges(st)

  let requested = resolve_dim(st.w(), pct_w)
  let clamped_eh = if resolve_dim(st.h(), pct_h) is Some(h) {
    Some(st.limit(false, h, pct_h))
  } else {
    None
  }
  let ratio = st.grid.aspect
  let clamped_ew = if forced_w >= 0 {
    Some(@nb.sanitize_float(forced_w))
  } else if requested is Some(w) {
    Some(st.limit(true, w, pct_w))
  } else if ratio > 0 && clamped_eh is Some(h) {
    Some(st.limit(true, h * ratio, pct_w))
  } else {
    None
  }
  let inner_avail_w = if clamped_ew is Some(w) {
    max_f(0, w - pad_h)
  } else if avail_w >= 0 {
    max_f(0, st.limit(true, avail_w, pct_w) - pad_h)
  } else if resolve_dim(st.max_w(), pct_w) is Some(mx) {
    max_f(0, st.limit(true, mx, pct_w) - pad_h)
  } else {
    -1
  }
  let (cw, ch) = match self.kinds[slot] {
    Text => {
      let sp = self.ensure_text_shaped(slot, inner_avail_w, shaper)
      let is_editable = (self.control_flags[slot] & ctrl_editable_text) != 0U
      let caret_reserve : Float = if is_editable { 2.0 } else { 0.0 }
      let extra_h : Float = if is_editable {
        editable_extra_height_pt(
          self.texts[slot],
          sp,
          self.text_styles[slot].font_size_pt,
        )
      } else {
        0.0
      }
      (sp.width_pt + caret_reserve, sp.height_pt + extra_h)
    }
    Box =>
      if clamped_ew is Some(_) && clamped_eh is Some(_) {
        (0.0F, 0.0F)
      } else {
        let inner_avail_h = if clamped_eh is Some(h) {
          max_f(0, h - pad_v)
        } else if resolve_dim(st.max_h(), pct_h) is Some(mx) {
          max_f(0, (if avail_h >= 0 { min_f(avail_h, mx) } else { mx }) - pad_v)
        } else if avail_h >= 0 {
          max_f(0, avail_h - pad_v)
        } else {
          -1
        }
        // A grid assigns its items a definite width. A flex remeasurement alone does not.
        let parent = self.parents[slot]
        let child_pct_w : Float = if requested is None &&
          !(ratio > 0 && clamped_eh is Some(_)) &&
          !(forced_w >= 0 &&
          parent >= 0 &&
          self.layout_at(parent).grid.tracks is Some(_)) {
          -1
        } else {
          inner_avail_w
        }
        let child_pct_h : Float = if clamped_eh is None {
          -1
        } else {
          inner_avail_h
        }
        // Zero-allocation fast path for leaf Box containers and deterministic-height VirtualLists.
        // VirtualList containers ignore mounted children during measure (M2) so bucket swaps never
        // oscillate container size.
        let first = self.first_child[slot]
        if first < 0 && st.grid.leaf is Some(measure) {
          measure(clamped_ew, clamped_eh, inner_avail_w, inner_avail_h)
        } else if first < 0 ||
          (self.control_flags[slot] & ctrl_virtual_list) != 0U {
          (0.0F, 0.0F)
        } else if st.grid.tracks is Some(grid) {
          (grid.solve)(
            self,
            slot,
            inner_avail_w,
            child_pct_h,
            inner_avail_h,
            (i, aw, ah, pw, ph, fw) => {
              self.measure_node(i, aw, ah, pw, ph, shaper, forced_w=fw)
            },
            None,
          )
        } else {
          self.flex_layout(
            slot,
            inner_avail_w,
            inner_avail_h,
            child_pct_w,
            child_pct_h,
            false,
            clamped_eh is None,
            shaper,
          )
        }
      }
  }
  let final_w = if clamped_ew is Some(w) {
    w
  } else {
    st.limit(true, cw + pad_h, pct_w)
  }
  let final_h = if clamped_eh is Some(h) {
    h
  } else {
    st.limit(false, if ratio > 0 { final_w / ratio } else { ch + pad_v }, pct_h)
  }
  self.measure_cache_put(slot, wq, hq, pwq, phq, fwq, final_w, final_h)
  (final_w, final_h)
}

///|
fn[T : TextLayoutPort] Scene::layout_sized_root(
  self : Scene,
  slot : Int32,
  vw : Float,
  vh : Float,
  shaper : T,
) -> Unit {
  let (rw, rh) = self.measure_node(slot, vw, vh, vw, vh, shaper)
  self.layout_box(slot, 0.0, 0.0, rw, rh, vw, vh, shaper)
}

///|
/// Sets the fixed ceiling `(max_w_pt, max_h_pt)` for measuring intrinsic root content size
/// during full layout passes. Changing the cap dirties layout; `None` clears the measurement.
pub fn Scene::set_content_cap(self : Scene, cap : (Float, Float)?) -> Unit {
  let next = cap.map(p => {
    (
      if p.0 >= 0.0 {
        @nb.sanitize_float(p.0)
      } else {
        -1.0F
      },
      if p.1 >= 0.0 {
        @nb.sanitize_float(p.1)
      } else {
        -1.0F
      },
    )
  })
  match (self.cold, next) {
    (None, None) => return
    (Some(c), _) if c.content_cap == next => return
    _ => ()
  }
  let c = self.ensure_cold()
  c.content_cap = next
  if next is None {
    c.content_size = None
  } else {
    self.mark_dirty(dirty_layout)
  }
}

///|
pub fn Scene::content_size(self : Scene) -> (Float, Float)? {
  match self.cold {
    Some(c) => c.content_size
    None => None
  }
}

///|
/// The one layout entry: places the whole `Scene` inside `(viewport_w_pt, viewport_h_pt)`.
///
/// A plain root is sized and placed by its own style. A layer stack root fills the viewport and each
/// of its children is sized as a root of its own, so `main` keeps what a plain root would get. An
/// overlay gets its natural size here, and `place_overlay_layers` limits and moves it once scrolling
/// and virtual lists have settled.
pub fn[T : TextLayoutPort] Scene::layout(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  shaper : T,
) -> Unit {
  self.mutated_since_accept = true
  self.sync_font_epoch(shaper)
  self.flush_stale_shapes(shaper)
  guard self.is_valid(self.root) else { return }
  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  // ADR-1 single valid-placement invariant: this call may be answered by the in-place
  // boundary queue ONLY while the root still holds a complete placement taken at exactly
  // this viewport. `dirty_layout` alone is not that condition — `sync_font_epoch` empties
  // every `measure_cache` without raising it, a non-boundary edit elsewhere empties the
  // root's, and a resized viewport invalidates the recorded percentage basis. Each of those
  // needs the full pass, so each must fail this test.
  let root_cache = self.measure_cache[self.root.idx]
  let root_placed_ok = root_cache.placed_nodes != 0UL &&
    root_cache.placed_pct_w == vw &&
    root_cache.placed_pct_h == vh
  if root_placed_ok && (self.dirty & dirty_layout) == 0U {
    let has_cap = self.cold is Some(c) && c.content_cap is Some(_)
    if !has_cap || self.relayout_leaves.is_empty() {
      if self.flush_relayout_boundaries(shaper) {
        return
      }
    }
  }
  // A full pass subsumes the queue, but only once every queued boundary's ancestor chain is
  // invalidated: the boundary route deliberately skipped that, so `layout_box` would reuse
  // the ancestor's recorded placement and never descend to the changed slot. Draining the
  // queue without invalidating is what loses the change.
  self.force_relayout_queue()
  self.layout_passes += 1
  // A full pass rewrites every rect, scroll clamp and content extent that
  // `AcceptedHitEntry` freezes, so the frozen snapshot must be rebuilt.
  self.dirty = self.dirty | dirty_hit
  let mut slot = self.root.idx
  let mut finish : ((Scene, Float, Float) -> Unit)? = None
  if self.cold is Some(c) {
    if c.has_layer_stack {
      slot = self.first_child[slot]
      finish = c.stack_layout
    }
    if slot >= 0 && c.content_cap is Some((cap_w, cap_h)) {
      c.content_size = Some(
        self.measure_node(slot, cap_w, cap_h, -1.0, -1.0, shaper),
      )
    }
  }
  // A plain root has no sibling.
  while slot >= 0 {
    self.layout_sized_root(slot, vw, vh, shaper)
    slot = self.next_sibling[slot]
  }
  if finish is Some(place_stack) {
    place_stack(self, vw, vh)
  }
  self.clear_all_layout_dirty()
}

///|
fn[T : TextLayoutPort] Scene::layout_box(
  self : Scene,
  slot : Int32,
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  pct_w : Float,
  pct_h : Float,
  shaper : T,
) -> Unit {
  shaper.flow_box(self, slot, false)
  let cache = self.measure_cache[slot]
  let rect = self.rects[slot]
  if cache.placed_nodes != 0UL &&
    rect.w == w &&
    rect.h == h &&
    cache.placed_pct_w == pct_w &&
    cache.placed_pct_h == pct_h {
    // Child coordinates are parent-relative. Moving this root does not
    // require re-running flex or walking its descendants.
    if rect.x != x || rect.y != y {
      self.rects[slot] = {
        ..rect,
        x: @nb.sanitize_float(x),
        y: @nb.sanitize_float(y),
      }
    }
    self.layout_reused += cache.placed_nodes
    return
  }
  cache.order = None
  cache.floating = None
  let before = self.layout_computed + self.layout_reused
  self.layout_computed += 1UL
  let st = self.layout_at(slot)
  let (_, pr, _, pb, pad_h, pad_v) = box_edges(st)
  let inner_w = max_f(0.0, w - pad_h)
  let inner_h = max_f(0.0, h - pad_v)

  let first = self.first_child[slot]
  let (content_w, content_h) = if self.kinds[slot] is Text {
    let sp = self.ensure_text_shaped(slot, inner_w, shaper)
    let is_editable = (self.control_flags[slot] & ctrl_editable_text) != 0U
    let caret_reserve : Float = if is_editable { 2.0 } else { 0.0 }
    let extra_h : Float = if is_editable {
      editable_extra_height_pt(
        self.texts[slot],
        sp,
        self.text_styles[slot].font_size_pt,
      )
    } else {
      0.0
    }
    if self.text_styles[slot].format.ops is Some(ops) {
      (ops.place)(self, slot, inner_w - caret_reserve, q => shaper.line_spans(q))
    }
    // What lies on a text takes no room, and stays where `set_layout_rect` has put it.
    let mut c = first
    while c >= 0 {
      let { x, y, .. } = self.rects[c]
      let (cw, ch) = self.measure_node(c, -1.0, -1.0, -1.0, -1.0, shaper)
      self.layout_box(c, x, y, cw, ch, -1.0, -1.0, shaper)
      c = self.next_sibling[c]
    }
    let content_w = max_f(w, sp.width_pt + caret_reserve + pad_h)
    let content_h = max_f(h, sp.height_pt + extra_h + pad_v)
    (content_w, content_h)
  } else if first < 0 {
    (w, h)
  } else if st.grid.tracks is Some(_) {
    (w, h)
  } else {
    // Match the definite grid item width used during measurement.
    let parent = self.parents[slot]
    let child_pct_w : Float = if resolve_dim(st.w(), pct_w) is None &&
      !(st.grid.aspect > 0 && resolve_dim(st.h(), pct_h) is Some(_)) &&
      !(parent >= 0 && self.layout_at(parent).grid.tracks is Some(_)) {
      -1.0
    } else {
      inner_w
    }
    let child_pct_h : Float = if resolve_dim(st.h(), pct_h) is None {
      -1.0
    } else {
      inner_h
    }

    let (max_right, max_bottom) = self.flex_layout(
      slot, inner_w, inner_h, child_pct_w, child_pct_h, true, false, shaper,
    )
    let content_w = max_f(w, max_right + pr)
    let content_h = max_f(h, max_bottom + pb)
    (content_w, content_h)
  }
  self.rects[slot] = { x, y, w, h, content_w, content_h, }.sanitize()
  if first >= 0 &&
    self.kinds[slot] is Box &&
    (st.grid.tracks is Some(_) || cache.floating is Some(_)) {
    let measure = (i, aw, ah, pw, ph, fw) => {
      self.measure_node(i, aw, ah, pw, ph, shaper, forced_w=fw)
    }
    let place = (i, cx, cy, cw, ch, pw, ph) => {
      self.layout_box(i, cx, cy, cw, ch, pw, ph, shaper)
    }
    if st.grid.tracks is Some(grid) {
      self.children_y_sorted[slot] = true
      let (gw, gh) = (grid.solve)(
        self,
        slot,
        inner_w,
        inner_h,
        inner_h,
        measure,
        Some(place),
      )
      self.rects[slot] = {
        x,
        y,
        w,
        h,
        content_w: max_f(w, gw + pad_h),
        content_h: max_f(h, gh + pad_v),
      }.sanitize()
    }
    if cache.floating is Some(a) {
      (a.arrange)(self, slot, w, h, measure, place)
    }
  }
  shaper.flow_box(self, slot, true)
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  self.scroll_x[slot] = self.scroll_x[slot].clamp(min=0.0, max=max_sx)
  self.scroll_y[slot] = self.scroll_y[slot].clamp(min=0.0, max=max_sy)
  if first < 0 || self.kinds[slot] is Text {
    return
  }
  cache.placed_pct_w = pct_w
  cache.placed_pct_h = pct_h
  cache.placed_nodes = if self.rects[slot].w == w && self.rects[slot].h == h {
    self.layout_computed + self.layout_reused - before
  } else {
    0UL
  }
}

///|
/// Reverse visual order only. Enable wrapping on either axis. Plain flex_wrap
/// continues to wrap rows only for existing layouts.
pub fn LayoutStyle::with_flow(
  self : LayoutStyle,
  reverse~ : Bool = false,
  wrap~ : Bool = self.flex_wrap,
) -> LayoutStyle {
  {
    ..self,
    flex_wrap: wrap,
    grid: {
      ..self.grid,
      equal: Some(layout_options_equal),
      reverse: if reverse {
        Some(xs => xs.rev_in_place())
      } else {
        None
      },
      column_wrap: wrap,
    },
  }
}

///|
fn LayoutStyle::alignment(
  self : LayoutStyle,
  parent : LayoutStyle,
) -> AlignItems {
  match self.align_self {
    Auto => parent.align_items
    Start => Start
    Center => Center
    End => End
    Stretch => Stretch
  }
}

///|
/// Measurement and placement share the same bases, line breaks and flexed text widths.
fn[T : TextLayoutPort] Scene::flex_layout(
  self : Scene,
  slot : Int32,
  inner_w : Float,
  inner_h : Float,
  child_pct_w : Float,
  child_pct_h : Float,
  place : Bool,
  auto_h : Bool,
  shaper : T,
) -> (Float, Float) {
  let st = self.layout_at(slot)
  let is_row = st.direction is Row
  let inner_main = if is_row { inner_w } else { inner_h }
  let inner_cross = if is_row { inner_h } else { inner_w }
  let gap = max_f(0, @nb.sanitize_float(st.gap))
  let line_gap = if st.grid.line_gap >= 0 { st.grid.line_gap } else { gap }
  let wrap = (is_row || st.grid.column_wrap) && st.flex_wrap && inner_main >= 0
  let children : Array[Int32] = []
  for c = self.first_child[slot]; c >= 0; c = self.next_sibling[c] {
    if self.layout_at(c).grid.absolute is Some(a) {
      if place {
        self.measure_cache[slot].floating = Some(a)
      }
    } else {
      children.push(c)
    }
  }
  let n = children.length()
  let final_main = FixedArray::make(n, 0.0F)
  let final_cross = FixedArray::make(n, 0.0F)
  let main_margin = FixedArray::make(n, 0.0F)
  let cross_margin = FixedArray::make(n, 0.0F)
  for i, ch in children {
    let cst = self.layout_at(ch)
    let mh = @nb.sanitize_float(cst.margin_l) + @nb.sanitize_float(cst.margin_r)
    let mv = @nb.sanitize_float(cst.margin_t) + @nb.sanitize_float(cst.margin_b)
    let (cw, ct) = self.measure_node(
      ch,
      if inner_w >= 0 {
        max_f(0, inner_w - mh)
      } else {
        -1
      },
      if inner_h >= 0 {
        max_f(0, inner_h - mv)
      } else {
        -1
      },
      child_pct_w,
      child_pct_h,
      shaper,
    )
    let ratio = cst.grid.aspect
    // Stretch supplies the cross size only for two auto dimensions (width and height occupy the low four bits).
    let both_auto = (cst.dim_kinds & 15U) == 0U
    final_main[i] = if ratio > 0 &&
      both_auto &&
      !wrap &&
      inner_cross >= 0 &&
      cst.alignment(st) is Stretch {
      if is_row {
        cst.limit(false, inner_h - mv, child_pct_h) * ratio
      } else {
        cst.limit(true, inner_w - mh, child_pct_w) / ratio
      }
    } else if is_row {
      cw
    } else {
      ct
    }
    final_cross[i] = if is_row { ct } else { cw }
    main_margin[i] = if is_row { mh } else { mv }
    cross_margin[i] = if is_row { mv } else { mh }
  }
  let (pl, _, pt, _, _, _) = box_edges(st)
  let mut max_right = pl
  let mut max_bottom = pt
  let mut y_sorted = true
  let mut prev_top = 0.0F
  let mut start = 0
  let mut line_start = if is_row { pt } else { pl }
  let mut longest = 0.0F
  let mut breadth = 0.0F
  // Reverse wrapping distributes leftover space across lines after flexing their children.
  let flip = wrap && place && st.grid.flip
  let lines : FixedArray[(Int32, Float, Float, Float, Bool)]? = if flip {
    Some(FixedArray::make(n, (0, 0, 0, 0, false)))
  } else {
    None
  }
  let mut take = -1
  let mut count = 0
  let mut extra = 0.0F
  while start < n {
    let mut end = start
    let mut resolved_main_sum = if wrap {
      0.0F
    } else {
      gap * Float::from_int(n - 1)
    }
    let mut line_cross = 0.0F
    let mut baseline = 0.0F
    let mut fits_main = false
    if take >= 0 && lines is Some(ls) {
      let (last, width, cross, base, fits) = ls[take]
      fits_main = fits
      end = last
      resolved_main_sum = width
      line_cross = cross + extra
      baseline = base
      take += 1
    } else {
      let mut grow = 0.0F
      let mut shrink = 0.0F
      while end < n {
        let next = resolved_main_sum +
          (if wrap && end > start { gap } else { 0 }) +
          final_main[end] +
          main_margin[end]
        if wrap && end > start && next > inner_main + 0.015625F {
          break
        }
        let cst = self.layout_at(children[end])
        resolved_main_sum = next
        line_cross = max_f(line_cross, final_cross[end] + cross_margin[end])
        grow += max_f(0, @nb.sanitize_float(cst.flex_grow))
        shrink += max_f(0, @nb.sanitize_float(cst.flex_shrink)) *
          final_main[end]
        end += 1
      }
      let free = inner_main - resolved_main_sum
      let flex = (free < 0 && shrink > 0) || (free > 0 && grow > 0)
      if (place && !wrap) ||
        (flex && (place || (is_row && inner_w >= 0 && (auto_h || wrap)))) {
        resolved_main_sum = gap * Float::from_int(end - start - 1)
        // Keep the gaps-first sum for layout. The placement cursor adds gaps
        // between siblings, so the two Float sums can differ by a rounding step.
        fits_main = place && st.overflow is Clip && flex
        let mut cursor = 0.0F
        line_cross = 0
        for i in start..<end {
          let ch = children[i]
          let cst = self.layout_at(ch)
          let mut m = final_main[i]
          if free > 0 && grow > 0 {
            m += free * (max_f(0, @nb.sanitize_float(cst.flex_grow)) / grow)
          } else if free < 0 && shrink > 0 {
            m -= -free *
              (max_f(0, @nb.sanitize_float(cst.flex_shrink)) * m / shrink)
          }
          // Negative margins can let an earlier sibling protrude.
          if fits_main {
            fits_main = if is_row {
              cst.margin_l >= 0 && cst.margin_r >= 0
            } else {
              cst.margin_t >= 0 && cst.margin_b >= 0
            }
          }
          // Close only an overshooting flexible end. Leave fixed sizes intact.
          if fits_main &&
            i == end - 1 &&
            m != final_main[i] &&
            cursor + m + main_margin[i] > inner_main {
            m = inner_main - cursor - main_margin[i]
          }
          let share = m
          m = cst.limit(
            is_row,
            m,
            if is_row {
              child_pct_w
            } else {
              child_pct_h
            },
          )
          if fits_main {
            // A min/max bound can leave genuine overflow after distribution.
            fits_main = m == share
            cursor = cursor + m + main_margin[i] + gap
          }
          if is_row &&
            (m - final_main[i]).abs() > 0.001F &&
            cst.h() is Auto &&
            !(place && !wrap && cst.alignment(st) is Stretch) {
            final_cross[i] = self.measure_node(
                ch,
                m,
                if inner_h >= 0 {
                  max_f(0, inner_h - cross_margin[i])
                } else {
                  -1
                },
                child_pct_w,
                child_pct_h,
                shaper,
                forced_w=m,
              ).1
          }
          if !is_row && cst.grid.aspect > 0 && cst.w() is Auto {
            final_cross[i] = cst.limit(true, m * cst.grid.aspect, child_pct_w)
          }
          final_main[i] = m
          resolved_main_sum = resolved_main_sum + m + main_margin[i]
          line_cross = max_f(line_cross, final_cross[i] + cross_margin[i])
        }
      }
      if is_row && st.align_items is Baseline {
        let mut descent = 0.0F
        for i in start..<end {
          let child = children[i]
          let cs = self.layout_at(child)
          if cs.align_self is Auto {
            let b = if self.kinds[child] is Text {
              let (_, _, top, _, pad, _) = box_edges(cs)
              shaper.flow_box(self, child, false)
              let shape = self.ensure_text_shaped(
                child,
                max_f(0, final_main[i] - pad),
                shaper,
              )
              if shape.lines.length() > 0 {
                top + shape.lines[0].baseline_y_pt
              } else {
                final_cross[i]
              }
            } else {
              final_cross[i]
            }
            baseline = max_f(baseline, b + @nb.sanitize_float(cs.margin_t))
            descent = max_f(
              descent,
              final_cross[i] - b + @nb.sanitize_float(cs.margin_b),
            )
            // Baseline items never stretch, so their cross margin is no longer needed.
            cross_margin[i] = b
          }
        }
        line_cross = max_f(line_cross, baseline + descent)
      }
      if !place || flip {
        longest = if start == 0 {
          resolved_main_sum
        } else {
          max_f(longest, resolved_main_sum)
        }
        if start > 0 {
          breadth += line_gap
        }
        breadth += line_cross
        start = end
        if lines is Some(ls) {
          ls[count] = (end, resolved_main_sum, line_cross, baseline, fits_main)
          count += 1
          if end == n {
            extra = max_f(0, inner_cross - breadth) / Float::from_int(count)
            take = 0
            start = 0
            line_start += inner_cross
          }
        }
        continue
      }
    }
    // A line that holds every child takes the whole row, as it does without wrapping.
    let inner_cross = if flip || end - start < n {
      line_cross
    } else {
      inner_cross
    }
    let n = end - start
    let rem = max_f(0.0, inner_main - resolved_main_sum)
    let (start_offset, extra_gap) : (Float, Float) = match st.justify_content {
      Start => (0.0, 0.0)
      Center => (rem * (0.5 : Float), 0.0)
      End => (rem, 0.0)
      SpaceAround => {
        let unit = rem / Float::from_int(n)
        (unit * 0.5, unit)
      }
      SpaceEvenly => {
        let unit = rem / Float::from_int(n + 1)
        (unit, unit)
      }
      SpaceBetween => (0, if n > 1 { rem / Float::from_int(n - 1) } else { 0 })
    }

    let mut cursor_main = start_offset
    for i = start; i < end; i = i + 1 {
      let ch = children[i]
      let cst = self.layout_at(ch)
      let ml = @nb.sanitize_float(cst.margin_l)
      let mr = @nb.sanitize_float(cst.margin_r)
      let mt = @nb.sanitize_float(cst.margin_t)
      let mb = @nb.sanitize_float(cst.margin_b)
      let m = final_main[i]
      let align = cst.alignment(st)
      let cr = if align is Stretch &&
        (if is_row { cst.h() is Auto } else { cst.w() is Auto }) {
        cst.limit(
          !is_row,
          inner_cross - cross_margin[i],
          if is_row {
            child_pct_h
          } else {
            child_pct_w
          },
        )
      } else {
        final_cross[i]
      }
      let margin_cross_start = if is_row { mt } else { ml }
      let margin_cross_total = if is_row { mt + mb } else { ml + mr }
      let cross_rem = max_f(0.0, inner_cross - cr - margin_cross_total)
      let cross_offset : Float = match align {
        Baseline =>
          if is_row {
            baseline - cross_margin[i]
          } else {
            margin_cross_start
          }
        Start | Stretch => margin_cross_start
        Center => margin_cross_start + cross_rem * (0.5 : Float)
        End => margin_cross_start + cross_rem
      }
      let origin = if is_row { pl } else { pt }
      let main = if st.grid.reverse is Some(_) {
        origin + inner_main - cursor_main - m - (if is_row { mr } else { mb })
      } else {
        origin + cursor_main + (if is_row { ml } else { mt })
      }
      let cross = if flip {
        line_start -
        cross_offset -
        cr +
        margin_cross_start * 2 -
        margin_cross_total
      } else {
        line_start + cross_offset
      }
      let (cx, cy, cw, ch_h) = if is_row {
        (main, cross, m, cr)
      } else {
        (cross, main, cr, m)
      }
      self.layout_box(ch, cx, cy, cw, ch_h, child_pct_w, child_pct_h, shaper)
      let placed = self.rects[ch]
      if placed.y < 0 {
        self.cull_layout_ordered = false
      }
      if i > 0 && placed.y < prev_top {
        y_sorted = false
      }
      prev_top = placed.y
      // The viewport already includes every fully distributed line, even
      // when the last child is fixed. Always account for cross-axis overflow.
      if !fits_main || !is_row || placed.x != cx || placed.w != cw {
        max_right = max_f(max_right, placed.x + placed.w + mr)
      }
      if !fits_main || is_row || placed.y != cy || placed.h != ch_h {
        max_bottom = max_f(max_bottom, placed.y + placed.h + mb)
      }
      cursor_main = cursor_main + m + main_margin[i] + gap + extra_gap
    }

    start = end
    line_start += if flip {
      -(inner_cross + line_gap)
    } else {
      inner_cross + line_gap
    }
  }

  if place {
    if st.grid.reverse is Some(reverse) && n > 0 {
      reverse(children)
      self.measure_cache[slot].order = Some(children)
      y_sorted = false
    }
    self.children_y_sorted[slot] = y_sorted
    (max_right, max_bottom)
  } else {
    if wrap {
      longest = min_f(longest, inner_main)
    }
    if is_row {
      (longest, breadth)
    } else {
      (breadth, longest)
    }
  }
}

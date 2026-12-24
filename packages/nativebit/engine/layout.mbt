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
  let ops = self.text_styles[slot].format.ops
  let style = match ops {
    Some(ops) => (ops.effective)(self, slot)
    None => self.text_styles[slot]
  }
  // C1: Non-wrapping text (single-line TextInput) always shapes unconstrained (-1.0), unless an
  // ellipsis has to know the width it must fit.
  // Negative or non-finite max_w_pt also means unconstrained (-1.0);
  // >= 0.0 means constrained wrapping (0.0 = narrowest wrap, distinct from unconstrained).
  let unconstrained = (!style.wrap && !style.format.ellipsis()) ||
    max_w_pt.is_nan() ||
    max_w_pt.is_inf() ||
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
  if !c.valid0 || (c.valid1 && c.next_evict == 0) {
    self.measure_cache[slot] = {
      ..c,
      placed_nodes: 0UL,
      valid0: true,
      wq0: wq,
      hq0: hq,
      pwq0: pwq,
      phq0: phq,
      fwq0: fwq,
      out_w0: out_w,
      out_h0: out_h,
      next_evict: 1,
    }
  } else {
    self.measure_cache[slot] = {
      ..c,
      placed_nodes: 0UL,
      valid1: true,
      wq1: wq,
      hq1: hq,
      pwq1: pwq,
      phq1: phq,
      fwq1: fwq,
      out_w1: out_w,
      out_h1: out_h,
      next_evict: 0,
    }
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

  let st = self.layouts[slot]
  let (_, _, _, _, pad_h, pad_v) = box_edges(st)

  let forced_w_opt : Float? = if forced_w >= 0.0 {
    Some(max_f(0.0, @nb.sanitize_float(forced_w)))
  } else {
    None
  }
  let explicit_w = match forced_w_opt {
    Some(fw) => Some(fw)
    None => resolve_dim(st.w(), pct_w)
  }
  let explicit_h = resolve_dim(st.h(), pct_h)

  let (raw_w, raw_h) = match self.kinds[slot] {
    Text => {
      // Apply min_w / max_w BEFORE shaping unless forced_w already carries the clamped flex width.
      let outer_wrap_w : Float = match forced_w_opt {
        Some(fw) => fw
        None => {
          let max_w_opt = resolve_dim(st.max_w(), pct_w)
          let min_w_opt = resolve_dim(st.min_w(), pct_w)
          let mut w0 : Float = match explicit_w {
            Some(ew) => ew
            None => if avail_w >= 0.0 { avail_w } else { -1.0 }
          }
          match max_w_opt {
            Some(mx) => w0 = if w0 >= 0.0 { min_f(w0, mx) } else { mx }
            None => ()
          }
          match min_w_opt {
            Some(mn) => if w0 >= 0.0 && w0 < mn { w0 = mn }
            None => ()
          }
          w0
        }
      }
      let inner_max_w : Float = if outer_wrap_w >= 0.0 {
        max_f(0.0, outer_wrap_w - pad_h)
      } else {
        -1.0
      }
      let sp = self.ensure_text_shaped(slot, inner_max_w, shaper)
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
      let w = match explicit_w {
        Some(ew) => ew
        None => sp.width_pt + caret_reserve + pad_h
      }
      let h = match explicit_h {
        Some(eh) => eh
        None => sp.height_pt + extra_h + pad_v
      }
      (w, h)
    }
    Box =>
      match (explicit_w, explicit_h) {
        (Some(ew), Some(eh)) => (ew, eh)
        _ => {
          let clamped_ew : Float? = match forced_w_opt {
            Some(fw) => Some(fw)
            None =>
              match explicit_w {
                Some(ew) =>
                  Some(clamp_min_max(ew, st.min_w(), st.max_w(), pct_w))
                None => None
              }
          }
          let clamped_eh : Float? = match explicit_h {
            Some(eh) => Some(clamp_min_max(eh, st.min_h(), st.max_h(), pct_h))
            None => None
          }
          let inner_avail_w : Float = match clamped_ew {
            Some(ew) => max_f(0.0, ew - pad_h)
            None => {
              let mut w_cap : Float = if avail_w >= 0.0 {
                avail_w
              } else {
                -1.0
              }
              match resolve_dim(st.max_w(), pct_w) {
                Some(mx) =>
                  w_cap = if w_cap >= 0.0 { min_f(w_cap, mx) } else { mx }
                None => ()
              }
              if w_cap >= 0.0 {
                // Placement widens the box up to `min_w`, so its content gets that width too.
                match resolve_dim(st.min_w(), pct_w) {
                  Some(mn) => w_cap = max_f(w_cap, mn)
                  None => ()
                }
                max_f(0.0, w_cap - pad_h)
              } else {
                -1.0
              }
            }
          }
          let inner_avail_h : Float = match clamped_eh {
            Some(eh) => max_f(0.0, eh - pad_v)
            None => {
              let mut h_cap : Float = if avail_h >= 0.0 {
                avail_h
              } else {
                -1.0
              }
              match resolve_dim(st.max_h(), pct_h) {
                Some(mx) =>
                  h_cap = if h_cap >= 0.0 { min_f(h_cap, mx) } else { mx }
                None => ()
              }
              if h_cap >= 0.0 {
                max_f(0.0, h_cap - pad_v)
              } else {
                -1.0
              }
            }
          }
          // A grid assigns its items a definite width. A flex remeasurement alone does not.
          let parent = self.parents[slot]
          let child_pct_w : Float = if resolve_dim(st.w(), pct_w) is None &&
            !(forced_w >= 0 &&
            parent >= 0 &&
            self.layouts[parent].grid is Tracks(_)) {
            -1
          } else {
            inner_avail_w
          }
          let child_pct_h : Float = if explicit_h is None {
            -1
          } else {
            inner_avail_h
          }
          // Zero-allocation fast path for leaf Box containers and deterministic-height VirtualLists.
          // VirtualList containers ignore mounted children during measure (M2) so bucket swaps never
          // oscillate container size.
          let first = self.first_child[slot]
          if first < 0 || (self.control_flags[slot] & ctrl_virtual_list) != 0U {
            let w = match clamped_ew {
              Some(ew) => ew
              None => pad_h
            }
            let h = match clamped_eh {
              Some(eh) => eh
              None => pad_v
            }
            (w, h)
          } else if st.grid is Tracks(grid) {
            let (gw, gh) = (grid.solve)(
              self,
              slot,
              inner_avail_w,
              child_pct_h,
              (ch, cw) => {
                self.measure_node(
                  ch,
                  cw,
                  inner_avail_h,
                  cw,
                  -1,
                  shaper,
                  forced_w=cw,
                )
              },
              None,
            )
            (
              if clamped_ew is Some(v) {
                v
              } else {
                gw + pad_h
              },
              if clamped_eh is Some(v) {
                v
              } else {
                gh + pad_v
              },
            )
          } else {
            let is_row = st.direction is Row
            let gap = max_f(0.0, @nb.sanitize_float(st.gap))
            let children : Array[Int32] = []
            let mut c = first
            while c >= 0 {
              children.push(c)
              c = self.next_sibling[c]
            }
            let n = children.length()
            let total_gap = if n > 1 {
              gap * Float::from_int(n - 1)
            } else {
              0.0
            }
            let base_w = FixedArray::make(n, (0.0 : Float))
            let base_h = FixedArray::make(n, (0.0 : Float))
            let m_h = FixedArray::make(n, (0.0 : Float))
            let m_v = FixedArray::make(n, (0.0 : Float))
            let mut main_sum : Float = total_gap
            let mut cross_max : Float = 0.0
            let mut total_grow : Float = 0.0
            let mut total_shrink_weight : Float = 0.0

            for i = 0; i < n; i = i + 1 {
              let ch = children[i]
              let cst = self.layouts[ch]
              let ml = @nb.sanitize_float(cst.margin_l)
              let mr = @nb.sanitize_float(cst.margin_r)
              let mt = @nb.sanitize_float(cst.margin_t)
              let mb = @nb.sanitize_float(cst.margin_b)
              m_h[i] = ml + mr
              m_v[i] = mt + mb
              let c_avail_w = if inner_avail_w >= 0.0 {
                max_f(0.0, inner_avail_w - m_h[i])
              } else {
                -1.0
              }
              let c_avail_h = if inner_avail_h >= 0.0 {
                max_f(0.0, inner_avail_h - m_v[i])
              } else {
                -1.0
              }
              let (cw, ch_h) = self.measure_node(
                ch, c_avail_w, c_avail_h, child_pct_w, child_pct_h, shaper,
              )
              base_w[i] = cw
              base_h[i] = ch_h
              if is_row {
                main_sum = main_sum + cw + m_h[i]
                cross_max = max_f(cross_max, ch_h + m_v[i])
                total_grow = total_grow +
                  max_f(0.0, @nb.sanitize_float(cst.flex_grow))
                total_shrink_weight = total_shrink_weight +
                  max_f(0.0, @nb.sanitize_float(cst.flex_shrink)) * cw
              } else {
                main_sum = main_sum + ch_h + m_v[i]
                cross_max = max_f(cross_max, cw + m_h[i])
              }
            }

            if is_row &&
              inner_avail_w >= 0.0 &&
              (st.flex_wrap || clamped_eh is None) {
              let mut start = 0
              let mut width : Float = 0.0
              let mut height : Float = 0.0
              while start < n {
                let (end, line_w, line_h) = self.resolve_row_line(
                  children,
                  start,
                  base_w,
                  base_h,
                  m_h,
                  m_v,
                  gap,
                  inner_avail_w,
                  inner_avail_h,
                  child_pct_w,
                  child_pct_h,
                  shaper,
                  st.flex_wrap,
                  main_sum,
                  cross_max,
                  total_grow,
                  total_shrink_weight,
                )
                width = if start == 0 { line_w } else { max_f(width, line_w) }
                if start > 0 {
                  height += gap
                }
                height += line_h
                start = end
              }
              // Reporting the wide item's own width would make placement break lines elsewhere.
              main_sum = if st.flex_wrap {
                min_f(width, inner_avail_w)
              } else {
                width
              }
              cross_max = height
            }

            let content_w = if is_row { main_sum } else { cross_max }
            let content_h = if is_row { cross_max } else { main_sum }
            let w = match clamped_ew {
              Some(ew) => ew
              None => content_w + pad_h
            }
            let h = match clamped_eh {
              Some(eh) => eh
              None => content_h + pad_v
            }
            (w, h)
          }
        }
      }
  }

  let final_w = match forced_w_opt {
    Some(fw) => fw
    None => clamp_min_max(raw_w, st.min_w(), st.max_w(), pct_w)
  }
  let final_h = clamp_min_max(raw_h, st.min_h(), st.max_h(), pct_h)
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
  let st = self.layouts[slot]
  let (mw, mh) = self.measure_node(slot, vw, vh, vw, vh, shaper)
  let rw = match resolve_dim(st.w(), vw) {
    Some(w) => clamp_min_max(w, st.min_w(), st.max_w(), vw)
    None => clamp_min_max(mw, st.min_w(), st.max_w(), vw)
  }
  let rh = match resolve_dim(st.h(), vh) {
    Some(h) => clamp_min_max(h, st.min_h(), st.max_h(), vh)
    None => clamp_min_max(mh, st.min_h(), st.max_h(), vh)
  }
  self.layout_box(slot, 0.0, 0.0, rw, rh, vw, vh, shaper)
}

///|
/// Run M1.1 single-line border-box Flexbox layout for the entire `Scene`
/// inside `(viewport_w_pt, viewport_h_pt)` using `shaper`.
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
    if self.flush_relayout_boundaries(shaper) {
      return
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
  self.layout_sized_root(self.root.idx, vw, vh, shaper)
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
  let before = self.layout_computed + self.layout_reused
  self.layout_computed += 1UL
  let st = self.layouts[slot]
  let (pl, pr, pt, pb, pad_h, pad_v) = box_edges(st)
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
  } else if st.grid is Tracks(grid) {
    // Sparse placement advances row by row and grid gaps are nonnegative.
    self.children_y_sorted[slot] = true
    let (gw, gh) = (grid.solve)(
      self,
      slot,
      inner_w,
      inner_h,
      (ch, cw) => {
        self.measure_node(ch, cw, inner_h, cw, -1, shaper, forced_w=cw)
      },
      Some((ch, cx, cy, cw, ht) => {
        self.layout_box(ch, pl + cx, pt + cy, cw, ht, cw, ht, shaper)
      }),
    )
    (max_f(w, gw + pad_h), max_f(h, gh + pad_v))
  } else {
    let children : Array[Int32] = []
    let mut c = first
    while c >= 0 {
      children.push(c)
      c = self.next_sibling[c]
    }
    let n = children.length()

    let is_row = st.direction is Row
    let gap = max_f(0.0, @nb.sanitize_float(st.gap))
    let total_gap = if n > 1 { gap * Float::from_int(n - 1) } else { 0.0 }
    let inner_main = if is_row { inner_w } else { inner_h }
    let inner_cross = if is_row { inner_h } else { inner_w }

    let base_main = FixedArray::make(n, (0.0 : Float))
    let base_cross = FixedArray::make(n, (0.0 : Float))
    let margin_h = FixedArray::make(n, (0.0 : Float))
    let margin_v = FixedArray::make(n, (0.0 : Float))
    let mut used_main : Float = total_gap
    let mut total_grow : Float = 0.0
    let mut total_shrink_weight : Float = 0.0

    // Match the definite grid item width used during measurement.
    let parent = self.parents[slot]
    let child_pct_w : Float = if resolve_dim(st.w(), pct_w) is None &&
      !(parent >= 0 && self.layouts[parent].grid is Tracks(_)) {
      -1.0
    } else {
      inner_w
    }
    let child_pct_h : Float = if resolve_dim(st.h(), pct_h) is None {
      -1.0
    } else {
      inner_h
    }

    for i = 0; i < n; i = i + 1 {
      let ch = children[i]
      let cst = self.layouts[ch]
      let ml = @nb.sanitize_float(cst.margin_l)
      let mr = @nb.sanitize_float(cst.margin_r)
      let mt = @nb.sanitize_float(cst.margin_t)
      let mb = @nb.sanitize_float(cst.margin_b)
      margin_h[i] = ml + mr
      margin_v[i] = mt + mb
      let avail_cw = max_f(0.0, inner_w - (ml + mr))
      let avail_ch = max_f(0.0, inner_h - (mt + mb))
      let (mw, mh) = self.measure_node(
        ch, avail_cw, avail_ch, child_pct_w, child_pct_h, shaper,
      )
      let bm = if is_row { mw } else { mh }
      let bc = if is_row { mh } else { mw }
      base_main[i] = bm
      base_cross[i] = bc
      let margin_main = if is_row { ml + mr } else { mt + mb }
      used_main = used_main + bm + margin_main
      let grow = max_f(0.0, @nb.sanitize_float(cst.flex_grow))
      let shrink = max_f(0.0, @nb.sanitize_float(cst.flex_shrink))
      total_grow = total_grow + grow
      total_shrink_weight = total_shrink_weight + shrink * bm
    }

    let wrap = is_row && st.flex_wrap
    let final_main = base_main
    let final_cross = base_cross
    let mut resolved_main_sum : Float = total_gap
    if !wrap {
      let free_space = inner_main - used_main

      for i = 0; i < n; i = i + 1 {
        let ch = children[i]
        let cst = self.layouts[ch]
        let mut m = base_main[i]
        if free_space > 0.0 && total_grow > 0.0 {
          let grow = max_f(0.0, @nb.sanitize_float(cst.flex_grow))
          m = m + free_space * (grow / total_grow)
        } else if free_space < 0.0 && total_shrink_weight > 0.0 {
          let shrink = max_f(0.0, @nb.sanitize_float(cst.flex_shrink))
          let delta = -free_space *
            (shrink * base_main[i] / total_shrink_weight)
          m = max_f(0.0, m - delta)
        }
        if is_row {
          m = clamp_min_max(m, cst.min_w(), cst.max_w(), child_pct_w)
        } else {
          m = clamp_min_max(m, cst.min_h(), cst.max_h(), child_pct_h)
        }
        let margin_cross = if is_row { margin_v[i] } else { margin_h[i] }
        let cross_auto = if is_row { cst.h() is Auto } else { cst.w() is Auto }
        let mut cr = if cst.alignment(st) is Stretch && cross_auto {
          max_f(0.0, inner_cross - margin_cross)
        } else if is_row &&
          cross_auto &&
          (m - base_main[i]).abs() > (0.001 : Float) {
          // Width changed by flex grow/shrink: re-measure height at the exact placed width!
          let avail_ch = max_f(0.0, inner_h - margin_cross)
          let (_, re_h) = self.measure_node(
            ch,
            m,
            avail_ch,
            child_pct_w,
            child_pct_h,
            shaper,
            forced_w=m,
          )
          re_h
        } else {
          base_cross[i]
        }
        if is_row {
          cr = clamp_min_max(cr, cst.min_h(), cst.max_h(), child_pct_h)
        } else {
          cr = clamp_min_max(cr, cst.min_w(), cst.max_w(), child_pct_w)
        }
        final_main[i] = m
        final_cross[i] = cr
      }

      for i = 0; i < n; i = i + 1 {
        let margin_main = if is_row { margin_h[i] } else { margin_v[i] }
        resolved_main_sum = resolved_main_sum + final_main[i] + margin_main
      }
    }
    let mut max_right : Float = pl
    let mut max_bottom : Float = pt
    // ADR-3: recorded from the rects this loop actually writes, so it answers for negative
    // margins, a negative gap, every `justify_content` and both axes without reasoning about
    // any of them. Equal tops count as ordered: `encode_node` only needs the guarantee that
    // no later sibling starts higher than the one it stops at.
    let mut y_sorted = true
    let mut prev_top : Float = 0.0

    let mut start = 0
    let mut line_y = pt
    while start < n {
      let (end, resolved_main_sum, line_cross) = if wrap {
        self.resolve_row_line(
          children, start, final_main, final_cross, margin_h, margin_v, gap, inner_w,
          inner_h, child_pct_w, child_pct_h, shaper, true, 0.0, 0.0, 0.0, 0.0,
        )
      } else {
        (n, resolved_main_sum, inner_cross)
      }
      // A line that holds every child takes the whole row, as it does without wrapping.
      let inner_cross = if end - start < n { line_cross } else { inner_cross }
      let n = end - start
      let rem = max_f(0.0, inner_main - resolved_main_sum)
      let (start_offset, extra_gap) : (Float, Float) = match
        st.justify_content {
        Start => (0.0, 0.0)
        Center => (rem * (0.5 : Float), 0.0)
        End => (rem, 0.0)
        SpaceBetween =>
          if n > 1 {
            (0.0, rem / Float::from_int(n - 1))
          } else {
            (0.0, 0.0)
          }
      }

      let mut cursor_main = start_offset
      for i = start; i < end; i = i + 1 {
        let ch = children[i]
        let cst = self.layouts[ch]
        let ml = @nb.sanitize_float(cst.margin_l)
        let mr = @nb.sanitize_float(cst.margin_r)
        let mt = @nb.sanitize_float(cst.margin_t)
        let mb = @nb.sanitize_float(cst.margin_b)
        let m = final_main[i]
        let align = cst.alignment(st)
        let cr = if wrap && align is Stretch && cst.h() is Auto {
          clamp_min_max(
            max_f(0.0, inner_cross - margin_v[i]),
            cst.min_h(),
            cst.max_h(),
            child_pct_h,
          )
        } else {
          final_cross[i]
        }
        let margin_cross_start = if is_row { mt } else { ml }
        let margin_cross_total = if is_row { mt + mb } else { ml + mr }
        let cross_rem = max_f(0.0, inner_cross - cr - margin_cross_total)
        let cross_offset : Float = match align {
          Start | Stretch => margin_cross_start
          Center => margin_cross_start + cross_rem * (0.5 : Float)
          End => margin_cross_start + cross_rem
        }
        let (cx, cy, cw, ch_h) = if is_row {
          (pl + cursor_main + ml, line_y + cross_offset, m, cr)
        } else {
          (pl + cross_offset, pt + cursor_main + mt, cr, m)
        }
        self.layout_box(ch, cx, cy, cw, ch_h, child_pct_w, child_pct_h, shaper)
        let placed = self.rects[ch]
        if i > 0 && placed.y < prev_top {
          y_sorted = false
        }
        prev_top = placed.y
        max_right = max_f(max_right, placed.x + placed.w + mr)
        max_bottom = max_f(max_bottom, placed.y + placed.h + mb)
        let margin_main = if is_row { ml + mr } else { mt + mb }
        cursor_main = cursor_main + m + margin_main + gap + extra_gap
      }

      start = end
      line_y += inner_cross + gap
    }

    self.children_y_sorted[slot] = y_sorted
    let content_w = max_f(w, max_right + pr)
    let content_h = max_f(h, max_bottom + pb)
    (content_w, content_h)
  }
  self.rects[slot] = { x, y, w, h, content_w, content_h, }.sanitize()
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
/// Measure and placement must break before flexing and remeasure at the same flexed widths.
fn[T : TextLayoutPort] Scene::resolve_row_line(
  self : Scene,
  children : Array[Int32],
  start : Int32,
  base_w : FixedArray[Float],
  base_h : FixedArray[Float],
  m_h : FixedArray[Float],
  m_v : FixedArray[Float],
  gap : Float,
  inner_avail_w : Float,
  inner_avail_h : Float,
  child_pct_w : Float,
  child_pct_h : Float,
  shaper : T,
  wrap : Bool,
  used : Float,
  cross : Float,
  grow : Float,
  shrink : Float,
) -> (Int32, Float, Float) {
  let mut end = children.length()
  let mut main_sum = used
  let mut cross_max = cross
  let mut total_grow = grow
  let mut total_shrink_weight = shrink
  if wrap {
    end = start
    main_sum = 0.0
    cross_max = 0.0
    total_grow = 0.0
    total_shrink_weight = 0.0
    while end < children.length() {
      let next = main_sum +
        (if end > start { gap } else { 0.0 }) +
        base_w[end] +
        m_h[end]
      // A width measured from these children comes back through the padding with float error.
      if end > start && next > inner_avail_w + (1.0 : Float) / (64.0 : Float) {
        break
      }
      let cst = self.layouts[children[end]]
      main_sum = next
      cross_max = max_f(cross_max, base_h[end] + m_v[end])
      total_grow += max_f(0.0, @nb.sanitize_float(cst.flex_grow))
      total_shrink_weight += max_f(0.0, @nb.sanitize_float(cst.flex_shrink)) *
        base_w[end]
      end += 1
    }
  }
  let total_gap = gap * Float::from_int(end - start - 1)
  let free = inner_avail_w - main_sum
  let needs_flex = (free < 0.0 && total_shrink_weight > 0.0) ||
    (free > 0.0 && total_grow > 0.0)
  if needs_flex {
    let mut flexed_main_sum : Float = total_gap
    let mut flexed_cross_max : Float = 0.0
    for i = start; i < end; i = i + 1 {
      let ch = children[i]
      let cst = self.layouts[ch]
      let mut nw = base_w[i]
      if free > 0.0 && total_grow > 0.0 {
        nw = nw +
          free * (max_f(0.0, @nb.sanitize_float(cst.flex_grow)) / total_grow)
      } else if free < 0.0 && total_shrink_weight > 0.0 {
        let sw = max_f(0.0, @nb.sanitize_float(cst.flex_shrink)) * base_w[i]
        nw = max_f(0.0, nw - -free * (sw / total_shrink_weight))
      }
      nw = clamp_min_max(nw, cst.min_w(), cst.max_w(), child_pct_w)
      let mut nh = base_h[i]
      if (nw - base_w[i]).abs() > (0.001 : Float) && cst.h() is Auto {
        let c_avail_h = if inner_avail_h >= 0.0 {
          max_f(0.0, inner_avail_h - m_v[i])
        } else {
          -1.0
        }
        let (_, re_h) = self.measure_node(
          ch,
          nw,
          c_avail_h,
          child_pct_w,
          child_pct_h,
          shaper,
          forced_w=nw,
        )
        nh = re_h
      }
      base_w[i] = nw
      base_h[i] = nh
      flexed_main_sum = flexed_main_sum + nw + m_h[i]
      flexed_cross_max = max_f(flexed_cross_max, nh + m_v[i])
    }
    main_sum = flexed_main_sum
    cross_max = flexed_cross_max
  }

  (end, main_sum, cross_max)
}

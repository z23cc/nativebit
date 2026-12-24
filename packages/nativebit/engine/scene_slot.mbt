///|
/// Single source of truth for every retained-`Scene` slot column write.
///
/// `FrameArena::reconcile` (via `Scene::write_node_fields`) and the incremental
/// `Scene::set_*` primitives in `scene_mutate.mbt` both route their field writes through
/// these helpers, so style interning, `measure_cache` invalidation and the
/// `disabled`/`focusable` interaction-pointer cleanup can never drift between the two
/// frontends. Nothing here allocates a cold table, keeping `examples/web_preview`'s
/// `wasm-gc` call graph free of `SceneColdState`.

///|
fn Scene::apply_slot_layout(
  self : Scene,
  slot : Int32,
  layout : LayoutStyle,
) -> Unit {
  self.layouts[slot] = layout
  // ADR-3: the reach of a text slot is measured from its anchor, which sits at
  // `border_width + max(pad_l, pad_t)`. Growing any of those moves the anchor without
  // reshaping anything, so the bound has to be re-grown from here as well.
  self.refresh_slot_text_reach(slot)
  // ADR-3: a negative padding, margin or gap is the one thing that can place a child above
  // the box it belongs to, which retires the sibling walk's ordering premise for good.
  // Sanitized first: a `NaN` compares false against `< 0.0` and would swallow a real
  // negative margin sitting next to it inside the same `min_f` chain.
  if min_f(
      min_f(
        min_f(
          @nb.sanitize_float(layout.pad_t),
          @nb.sanitize_float(layout.pad_b),
        ),
        min_f(
          @nb.sanitize_float(layout.pad_l),
          @nb.sanitize_float(layout.pad_r),
        ),
      ),
      min_f(
        min_f(
          min_f(
            @nb.sanitize_float(layout.margin_t),
            @nb.sanitize_float(layout.margin_b),
          ),
          @nb.sanitize_float(layout.gap),
        ),
        min_f(
          @nb.sanitize_float(layout.margin_l),
          @nb.sanitize_float(layout.margin_r),
        ),
      ),
    ) <
    0.0 {
    self.cull_layout_ordered = false
  }
}

///|
fn Scene::apply_slot_paint(
  self : Scene,
  slot : Int32,
  paint : PaintStyle?,
) -> Unit {
  let blurs = (p : PaintStyle?) => (p is Some(p) && p.blurs()).to_int()
  self.blur_count += blurs(paint) - blurs(self.paints[slot])
  self.paints[slot] = paint
  if !self.had_fill && paint is Some(p) && p.needs_ext() {
    self.had_fill = true
  }
}

///|
fn Scene::apply_slot_text(self : Scene, slot : Int32, text : String) -> Unit {
  self.texts[slot] = text
}

///|
fn Scene::apply_slot_text_style(
  self : Scene,
  slot : Int32,
  style : TextStyle,
) -> Unit {
  match style.format.ops {
    Some(ops) => (ops.restyle)(self, slot, style)
    None => self.text_styles[slot] = style
  }
}

///|
fn Scene::apply_slot_action(
  self : Scene,
  slot : Int32,
  scope : Int32,
  action : Int32,
) -> Unit {
  self.action_scope[slot] = scope
  self.action_slot[slot] = action
}

///|
/// Intern the new style BEFORE releasing the old one so an unchanged style never
/// churns its `StyleTable` bucket.
fn Scene::apply_slot_style_deltas(
  self : Scene,
  slot : Int32,
  deltas : Array[StateDelta]?,
) -> Unit {
  let new_style_id = match deltas {
    Some(d) => self.style_table.intern(d)
    None => -1
  }
  let old_style_id = self.style_ids[slot]
  self.style_ids[slot] = new_style_id
  self.style_table.release(old_style_id)
}

///|
/// Write `control_flags` and drop every hot interaction pointer the new flags forbid.
fn Scene::apply_slot_control_flags(
  self : Scene,
  slot : Int32,
  flags : UInt32,
) -> Unit {
  self.disabled_here[slot] = (flags & ctrl_disabled) != 0U
  let flags = self.effective_flags(slot, flags)
  self.control_flags[slot] = flags
  let cur_id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  if (flags & ctrl_disabled) != 0U {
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
  } else if (flags & ctrl_focusable) == 0U && self.focused_node == cur_id {
    self.focused_node = StableId::invalid()
    self.focus_visible = false
  }
}

///|
/// Write the five declared fixed-row VirtualList columns plus the two derived `Double`
/// columns (`vl_origin_d`, `vl_total_h_d`) that `child_origin_d` and `max_scroll_d` read.
fn Scene::apply_slot_vl(
  self : Scene,
  slot : Int32,
  row_h : Double,
  total_rows : Int32,
  first_row : Int32,
  bucket_h : Double,
  rendered_bucket : Int32,
) -> Unit {
  self.vl_row_h[slot] = row_h
  self.vl_total_rows[slot] = total_rows
  self.vl_first_row[slot] = first_row
  self.vl_bucket_h[slot] = bucket_h
  self.vl_rendered_bucket[slot] = rendered_bucket
  self.vl_origin_d[slot] = first_row.to_double() * row_h
  self.vl_total_h_d[slot] = total_rows.to_double() * row_h
}

///|
/// Keep the declaration separate so re-enabling a parent does not re-enable
/// a child the app disabled. All consumers read the effective control flags.
fn Scene::effective_flags(self : Scene, slot : Int32, flags : UInt32) -> UInt32 {
  let parent = self.parents[slot]
  if parent >= 0 {
    flags | (self.control_flags[parent] & ctrl_disabled)
  } else {
    flags
  }
}

///|
fn Scene::declared_flags(self : Scene, slot : Int32) -> UInt32 {
  let flags = self.control_flags[slot]
  if self.disabled_here[slot] {
    flags
  } else {
    flags & ctrl_disabled.lnot()
  }
}

///|
/// For read-modify-write updates. Writing back `control_flags_of` would
/// make a disabled ancestor's state permanent on the child.
pub fn Scene::declared_control_flags(self : Scene, id : StableId) -> UInt32 {
  if self.is_valid(id) {
    self.declared_flags(id.idx)
  } else {
    0U
  }
}

///|
/// Reconciliation already visits every child in parent-first order. Incremental
/// edits only visit branches whose effective state changed.
fn Scene::inherit_disabled(self : Scene, slot : Int32) -> Unit {
  let flags = self.declared_flags(slot)
  if self.effective_flags(slot, flags) == self.control_flags[slot] {
    return
  }
  self.apply_slot_control_flags(slot, flags)
  self.sync_slot_state_and_resolve(slot) |> ignore
  self.mark_slot_paint_dirty(slot)
  self.mark_slot_hit_dirty(slot)
  self.inherit_children(slot)
}

///|
fn Scene::inherit_children(self : Scene, slot : Int32) -> Unit {
  let mut child = self.first_child[slot]
  while child >= 0 {
    self.inherit_disabled(child)
    child = self.next_sibling[child]
  }
}

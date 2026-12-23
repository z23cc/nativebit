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
  self.paints[slot] = paint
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
  self.text_styles[slot] = style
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
/// Glyph colours live in the host shape, so a palette-only span change still retires it.
/// Returns `true` when the spans actually changed (a layout input for `measure_node`).
fn Scene::apply_slot_code_spans(
  self : Scene,
  slot : Int32,
  code : Array[TextSpan]?,
) -> Bool {
  if self.code_spans[slot] == code {
    return false
  }
  self.retire_shape(slot)
  self.code_spans[slot] = code
  true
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
  self.control_flags[slot] = flags
  let cur_id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  if (flags & ctrl_disabled) != 0U {
    if self.hovered_node == cur_id {
      let _ = self.set_hovered(StableId::invalid())
    }
    if self.focused_node == cur_id {
      self.remember_focus()
      self.focused_node = StableId::invalid()
      self.focus_visible = false
    }
    if self.captured_pointer == cur_id {
      self.pointer_in_captured = false
    }
  } else if (flags & ctrl_focusable) == 0U && self.focused_node == cur_id {
    self.remember_focus()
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

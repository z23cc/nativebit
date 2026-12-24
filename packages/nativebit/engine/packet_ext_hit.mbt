///|
fn clamp_d_ext(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// Exact 4-corner rounded-rectangle SDF admission test matching MSL `sd_rounded_box <= 0.0`
/// (`docs/phase2-p211-inspector-spec.md` §3.3).
pub fn point_in_rounded_rect(
  x : Float,
  y : Float,
  bx : Float,
  by : Float,
  bw : Float,
  bh : Float,
  r_tl : Float,
  r_tr : Float,
  r_br : Float,
  r_bl : Float,
) -> Bool {
  if bw <= 0.0 || bh <= 0.0 {
    return false
  }
  let xd = x.to_double()
  let yd = y.to_double()
  let hx = bw.to_double() * 0.5
  let hy = bh.to_double() * 0.5
  let px = xd - (bx.to_double() + hx)
  let py = yd - (by.to_double() + hy)
  let raw_r = if px >= 0.0 {
    if py >= 0.0 {
      r_br.to_double()
    } else {
      r_tr.to_double()
    }
  } else if py >= 0.0 {
    r_bl.to_double()
  } else {
    r_tl.to_double()
  }
  let half_min = if hx < hy { hx } else { hy }
  let r = clamp_d_ext(raw_r, 0.0, half_min)
  let ax = if px < 0.0 { -px } else { px }
  let ay = if py < 0.0 { -py } else { py }
  let qx = ax - hx + r
  let qy = ay - hy + r
  let dx = if qx > 0.0 { qx } else { 0.0 }
  let dy = if qy > 0.0 { qy } else { 0.0 }
  let m = if qx > qy { qx } else { qy }
  let inner = if m < 0.0 { m } else { 0.0 }
  let sdf = (dx * dx + dy * dy).sqrt() + inner - r
  sdf <= 0.0
}

///|
fn point_in_rclip_floats(
  floats : Array[Float],
  start_shape : Int32,
  count : Int32,
  x : Float,
  y : Float,
) -> Bool {
  if count <= 0 {
    return true
  }
  let end_f = (start_shape + count) * 8
  if start_shape < 0 || end_f > floats.length() {
    return true
  }
  for si = 0; si < count; si = si + 1 {
    let base = (start_shape + si) * 8
    if !point_in_rounded_rect(
        x,
        y,
        floats[base + 0],
        floats[base + 1],
        floats[base + 2],
        floats[base + 3],
        floats[base + 4],
        floats[base + 5],
        floats[base + 6],
        floats[base + 7],
      ) {
      return false
    }
  }
  true
}

///|
fn Scene::point_in_rclip_for_id(
  self : Scene,
  id : StableId,
  x : Float,
  y : Float,
) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          match ext.accepted_rclip_of.get(pack_stable_id(id)) {
            Some(packed) => {
              let start_shape = (packed >> 4).reinterpret_as_int()
              let count = (packed & 0xFU).reinterpret_as_int()
              point_in_rclip_floats(
                ext.accepted_rclip_floats,
                start_shape,
                count,
                x,
                y,
              )
            }
            None => true
          }
        None => true
      }
    None => true
  }
}

///|
fn Scene::copy_rclip_shapes_for_id(
  self : Scene,
  id : StableId,
  dst : Array[Float],
) -> Unit {
  dst.clear()
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          match ext.accepted_rclip_of.get(pack_stable_id(id)) {
            Some(packed) => {
              let start_shape = (packed >> 4).reinterpret_as_int()
              let count = (packed & 0xFU).reinterpret_as_int()
              let base = start_shape * 8
              let n_floats = count * 8
              if base >= 0 &&
                base + n_floats <= ext.accepted_rclip_floats.length() {
                for i = 0; i < n_floats; i = i + 1 {
                  dst.push(ext.accepted_rclip_floats[base + i])
                }
              }
            }
            None => ()
          }
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::snapshot_captured_rclip(self : Scene, id : StableId) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          self.copy_rclip_shapes_for_id(id, ext.captured_rclip_floats)
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::clear_captured_rclip(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.captured_rclip_floats.clear()
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::point_in_captured_rclip(self : Scene, x : Float, y : Float) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          let count = ext.captured_rclip_floats.length() / 8
          point_in_rclip_floats(ext.captured_rclip_floats, 0, count, x, y)
        }
        None => true
      }
    None => true
  }
}

///|
fn Scene::snapshot_hover_latched_rclip(self : Scene, id : StableId) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          self.copy_rclip_shapes_for_id(id, ext.hover_latched_rclip_floats)
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::clear_hover_latched_rclip(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.hover_latched_rclip_floats.clear()
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::point_in_hover_latched_rclip(
  self : Scene,
  x : Float,
  y : Float,
) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          let count = ext.hover_latched_rclip_floats.length() / 8
          point_in_rclip_floats(ext.hover_latched_rclip_floats, 0, count, x, y)
        }
        None => true
      }
    None => true
  }
}

///|
/// Single unified Runtime-only hit admission predicate honoring both rectangular scissor/bounds
/// and identity-keyed frozen rounded clip chains (`docs/phase2-p211-inspector-spec.md` §3.3).
pub fn Scene::hit_admits_ext(
  self : Scene,
  e : AcceptedHitEntry,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  point_in_rect(x_pt, y_pt, e.clip) &&
  point_in_rect(x_pt, y_pt, e.rect) &&
  self.point_in_rclip_for_id(e.id, x_pt, y_pt)
}

///|
fn Scene::hit_test_entry_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action : Bool,
) -> AcceptedHitEntry? {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    let barrier = (e.control_flags & ctrl_pointer_barrier) != 0U
    if require_action && !e.has_action && !barrier {
      continue
    }
    if self.hit_admits_ext(e, x, y) {
      return if require_action && !e.has_action { None } else { Some(e) }
    }
  }
  None
}

///|
/// Runtime-only hit test over frozen last-`Accepted` snapshot honoring rounded clip chains.
pub fn Scene::hit_test_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action~ : Bool = false,
) -> StableId {
  match self.hit_test_entry_accepted_ext(x_pt, y_pt, require_action) {
    Some(e) => e.id
    None => StableId::invalid()
  }
}

///|
fn Scene::hit_test_click_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> HitProbe {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !self.hit_admits_ext(e, x, y) {
      continue
    }
    if (e.control_flags & (ctrl_disabled | ctrl_pointer_barrier)) != 0U {
      return BlockedDisabled
    }
    if e.has_action {
      return Hit(e)
    }
  }
  Miss
}

///|
fn Scene::hit_test_focus_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> HitProbe {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !self.hit_admits_ext(e, x, y) {
      continue
    }
    if (e.control_flags & (ctrl_disabled | ctrl_pointer_barrier)) != 0U {
      return BlockedDisabled
    }
    if (e.control_flags & ctrl_focusable) != 0U {
      return Hit(e)
    }
  }
  Miss
}

///|
fn Scene::hit_test_interactive_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> AcceptedHitEntry? {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    let interactive = e.has_action ||
      (
        e.control_flags &
        (ctrl_focusable | ctrl_disabled | ctrl_pointer_barrier)
      ) !=
      0U ||
      e.has_style_deltas
    if !interactive {
      continue
    }
    if self.hit_admits_ext(e, x, y) {
      return Some(e)
    }
  }
  None
}

///|
/// Select the single topmost visual `accepted_hits` target at `(x_pt, y_pt)` (respecting
/// rounded-clip SDF `hit_admits_ext` and overlay interactivity) and bubble strictly along its
/// ancestor chain within the same layer — never leaking through covered siblings or across
/// non-modal overlays.
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::hit_test_context_menu_candidates_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> Array[(StableId, Int32, Int32)] {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  let out : Array[(StableId, Int32, Int32)] = []
  let has_stack = self.has_layer_stack()
  let mut top_entry : AcceptedHitEntry? = None
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !self.hit_admits_ext(e, x, y) {
      continue
    }
    if has_stack && !self.is_node_interactive_in_stack(e.id) {
      continue
    }
    top_entry = Some(e)
    break
  }
  guard top_entry is Some(hit) else { return out }
  let top_layer = if has_stack { self.layer_index_of(hit.id) } else { 0 }
  // Build lookup of accepted entries by StableId so ancestor bubbling strictly uses the
  // frozen accepted action slots & flags (never reading unaccepted candidate slots).
  let accepted_by_id : Map[UInt64, AcceptedHitEntry] = Map([])
  for e in self.accepted_hits {
    accepted_by_id[pack_stable_id(e.id)] = e
  }
  if !self.is_valid(hit.id) {
    if hit.action_scope >= 0 &&
      hit.action_slot >= 0 &&
      (hit.control_flags & ctrl_disabled) == 0U {
      out.push((hit.id, hit.action_scope, hit.action_slot))
    }
    return out
  }
  let mut cur = hit.id.idx
  let mut guard_steps = 0
  let max_steps = self.alive.length()
  while cur >= 0 &&
        cur < self.alive.length() &&
        self.alive[cur] &&
        guard_steps < max_steps {
    let cur_id : StableId = { idx: cur, gen: self.slot_gen[cur], }
    if has_stack && top_layer > 0 && self.layer_index_of(cur_id) != top_layer {
      // Never bubble out of a non-modal/modal overlay layer into the stack root or main layer.
      break
    }
    match accepted_by_id.get(pack_stable_id(cur_id)) {
      Some(ae) =>
        if ae.action_scope >= 0 &&
          ae.action_slot >= 0 &&
          (ae.control_flags & ctrl_disabled) == 0U &&
          (!has_stack || self.is_node_interactive_in_stack(ae.id)) {
          out.push((ae.id, ae.action_scope, ae.action_slot))
        }
      None => ()
    }
    cur = self.parents[cur]
    guard_steps = guard_steps + 1
  }
  out
}

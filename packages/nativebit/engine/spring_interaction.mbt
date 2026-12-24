///|
fn Scene::find_accepted_hit_clipped(
  self : Scene,
  id : StableId,
) -> (Int32, @nb.Rect)? {
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if e.id == id {
      match e.rect.intersect(e.clip) {
        Some(cr) if cr.w > 0.0 && cr.h > 0.0 => return Some((i, cr))
        _ => return None
      }
    }
  }
  None
}

///|
fn Scene::higher_hit_occludes(
  self : Scene,
  owner : StableId,
  owner_hit_idx : Int32,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  let mut i = self.accepted_hits.length() - 1
  while i > owner_hit_idx {
    let e = self.accepted_hits[i]
    if e.id != owner && self.hit_admits_ext(e, x_pt, y_pt) {
      let flags = e.control_flags
      let is_scroll_only = (flags & ctrl_scroll_only) != 0U
      let is_interactive = !is_scroll_only &&
        (e.has_action || (flags & ctrl_focusable) != 0U || e.has_style_deltas)
      if is_interactive {
        return true
      }
    }
    i = i - 1
  }
  false
}

///|
/// True iff `slot` or any of its ancestors has a `Hover`-sensitive `TransformDelta` or an
/// active transform spring (either in candidate channels or last-accepted animating set).
/// Scopes hover admission latching strictly to self-induced transform motion so normal
/// non-transform apps follow layout shifts identically to HEAD.
fn Scene::is_slot_or_ancestor_hover_xform_driven(
  self : Scene,
  st : SpringState,
  slot : Int32,
) -> Bool {
  if st.xform_deltas.is_empty() &&
    st.accepted_animating_xform_ids.is_empty() &&
    st.channels.is_empty() {
    return false
  }
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps < limit {
    let pk = pack_stable_id({ idx: cur, gen: self.slot_gen[cur], })
    if st.accepted_animating_xform_ids.contains(pk) {
      return true
    }
    if st.xform_deltas.get(pk) is Some(deltas) {
      for d in deltas {
        if (d.mask.0 & state_hover) != 0U {
          return true
        }
      }
    }
    for ch in st.channels {
      if spring_prop_is_transform(ch.prop) && pack_stable_id(ch.id) == pk {
        return true
      }
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  false
}

///|
/// Exact DFS pre-order / layer paint-order comparator: returns `true` iff `candidate` is
/// painted strictly AFTER `owner` (works even when `owner` was self-clipped out of `accepted_hits`).
fn Scene::is_slot_painted_after(
  self : Scene,
  candidate : Int32,
  owner : Int32,
) -> Bool {
  if candidate < 0 || owner < 0 || candidate == owner {
    return false
  }
  if self.has_layer_stack() {
    let cli = self.layer_index_of({
      idx: candidate,
      gen: self.slot_gen[candidate],
    })
    let oli = self.layer_index_of({ idx: owner, gen: self.slot_gen[owner], })
    if cli != oli {
      return cli > oli
    }
  }
  let limit = self.alive.length()
  let path_c : Array[Int32] = []
  let mut cur = candidate
  let mut steps = 0
  while cur >= 0 && cur < limit && steps < limit {
    path_c.push(cur)
    cur = self.parents[cur]
    steps = steps + 1
  }
  let path_o : Array[Int32] = []
  cur = owner
  steps = 0
  while cur >= 0 && cur < limit && steps < limit {
    path_o.push(cur)
    cur = self.parents[cur]
    steps = steps + 1
  }
  let mut ic = path_c.length() - 1
  let mut io = path_o.length() - 1
  while ic >= 0 && io >= 0 && path_c[ic] == path_o[io] {
    ic = ic - 1
    io = io - 1
  }
  if io < 0 && ic >= 0 {
    return true
  }
  if ic < 0 {
    return false
  }
  let target_c = path_c[ic]
  let mut sib = self.next_sibling[path_o[io]]
  let mut guard_n = 0
  while sib >= 0 && sib < limit && guard_n < limit {
    if sib == target_c {
      return true
    }
    sib = self.next_sibling[sib]
    guard_n = guard_n + 1
  }
  false
}

///|
/// Check whether any interactive hit painted strictly higher than `owner` covers `(x_pt, y_pt)`.
/// Works both when `owner` is present in `accepted_hits` and when `owner` was self-clipped out.
fn Scene::any_higher_interactive_hit_at(
  self : Scene,
  owner : StableId,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  match self.find_accepted_hit_clipped(owner) {
    Some((oi, _)) => self.higher_hit_occludes(owner, oi, x_pt, y_pt)
    None => {
      let mut i = self.accepted_hits.length() - 1
      while i >= 0 {
        let e = self.accepted_hits[i]
        if e.id != owner && self.hit_admits_ext(e, x_pt, y_pt) {
          let flags = e.control_flags
          let is_scroll_only = (flags & ctrl_scroll_only) != 0U
          let is_interactive = !is_scroll_only &&
            (
              e.has_action ||
              (flags & ctrl_focusable) != 0U ||
              e.has_style_deltas
            )
          if is_interactive &&
            self.is_valid(e.id) &&
            self.is_slot_painted_after(e.id.idx, owner.idx) {
            return true
          }
        }
        i = i - 1
      }
      false
    }
  }
}

///|
fn Scene::clear_hover_latch_state(self : Scene, st : SpringState) -> Unit {
  st.hover_latched_owner = StableId::invalid()
  st.hover_latched_region = None
  st.hover_latched_logical_rect = None
  self.clear_hover_latched_rclip()
}

///|
/// Clear the latched hover admission region (called on scroll, cancel, or inerting).
pub fn Scene::clear_hover_latch(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => self.clear_hover_latch_state(st)
        None => self.clear_hover_latched_rclip()
      }
    None => ()
  }
}

///|
/// Runtime-only event-path hover latch hook called immediately after `Scene::apply_pointer` /
/// `Scene::apply_pointer_ext` (before any reconcile or `sync_spring_targets`), scoped strictly
/// to hover-transform-driven owners. Never reachable from `examples/web_preview`.
pub fn Scene::sync_hover_latch_after_pointer(
  self : Scene,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
  prev_hovered : StableId,
) -> Unit {
  let st = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(s) => s
        None => return
      }
    None => return
  }
  if phase is Cancel {
    self.clear_hover_latch_state(st)
    return
  }
  let cur_hovered = self.hovered_node
  if st.hover_latched_owner.is_present() &&
    st.hover_latched_owner == prev_hovered &&
    cur_hovered != prev_hovered &&
    !self.is_in_hovered_chain(prev_hovered) &&
    self.is_valid(prev_hovered) &&
    self.is_node_interactive_in_stack(prev_hovered) &&
    (self.control_flags[prev_hovered.idx] & ctrl_disabled) == 0U &&
    self.is_slot_or_ancestor_hover_xform_driven(st, prev_hovered.idx) &&
    st.hover_latched_logical_rect == self.abs_rect(prev_hovered) {
    let in_latched = match st.hover_latched_region {
      Some(latched_r) =>
        rect_contains_pt(latched_r, x_pt, y_pt) &&
        self.point_in_hover_latched_rclip(x_pt, y_pt)
      None => false
    }
    let in_current = match self.find_accepted_hit_clipped(prev_hovered) {
      Some((_, cur_r)) =>
        rect_contains_pt(cur_r, x_pt, y_pt) &&
        self.point_in_rclip_for_id(prev_hovered, x_pt, y_pt)
      None => false
    }
    if (in_latched || in_current) &&
      !self.any_higher_interactive_hit_at(prev_hovered, x_pt, y_pt) {
      let _ = self.set_hovered(prev_hovered)
      return
    }
  }
  if cur_hovered.is_present() &&
    self.is_valid(cur_hovered) &&
    self.is_slot_or_ancestor_hover_xform_driven(st, cur_hovered.idx) {
    if cur_hovered != st.hover_latched_owner {
      match self.find_accepted_hit_clipped(cur_hovered) {
        Some((_, cr)) => {
          st.hover_latched_owner = cur_hovered
          st.hover_latched_region = Some(cr)
          st.hover_latched_logical_rect = self.abs_rect(cur_hovered)
          self.snapshot_hover_latched_rclip(cur_hovered)
        }
        None => self.clear_hover_latch_state(st)
      }
    }
  } else {
    self.clear_hover_latch_state(st)
  }
}

///|
/// Runtime-only post-Accepted hover refresh honoring the latched admission region strictly
/// for hover-transform-driven owners whose untransformed logical rect has not shifted.
pub fn Scene::refresh_hover_presented(self : Scene) -> Bool {
  let st_opt = match self.cold {
    Some(scold) => scold.springs
    None => None
  }
  if self.is_hover_suppressed() || !self.has_pointer_pos {
    match st_opt {
      Some(st) => self.clear_hover_latch_state(st)
      None => self.clear_hover_latched_rclip()
    }
    return self.set_hovered(StableId::invalid())
  }
  let st = match st_opt {
    Some(s) => s
    None => return self.refresh_hover_ext()
  }
  if st.hover_latched_owner.is_present() &&
    st.hover_latched_owner == self.hovered_node &&
    self.is_valid(self.hovered_node) &&
    self.is_node_interactive_in_stack(self.hovered_node) &&
    (self.control_flags[self.hovered_node.idx] & ctrl_disabled) == 0U &&
    self.is_slot_or_ancestor_hover_xform_driven(st, self.hovered_node.idx) &&
    st.hover_latched_logical_rect == self.abs_rect(self.hovered_node) {
    let in_latched = match st.hover_latched_region {
      Some(latched_r) =>
        rect_contains_pt(latched_r, self.last_pointer_x, self.last_pointer_y) &&
        self.point_in_hover_latched_rclip(
          self.last_pointer_x,
          self.last_pointer_y,
        )
      None => false
    }
    let in_current = match self.find_accepted_hit_clipped(self.hovered_node) {
      Some((_, cur_r)) =>
        rect_contains_pt(cur_r, self.last_pointer_x, self.last_pointer_y) &&
        self.point_in_rclip_for_id(
          self.hovered_node,
          self.last_pointer_x,
          self.last_pointer_y,
        )
      None => false
    }
    if (in_latched || in_current) &&
      !self.any_higher_interactive_hit_at(
        self.hovered_node,
        self.last_pointer_x,
        self.last_pointer_y,
      ) {
      return false
    }
  }
  let changed = self.refresh_hover_ext()
  if self.hovered_node.is_present() &&
    self.is_valid(self.hovered_node) &&
    self.is_slot_or_ancestor_hover_xform_driven(st, self.hovered_node.idx) {
    if self.hovered_node != st.hover_latched_owner ||
      st.hover_latched_logical_rect != self.abs_rect(self.hovered_node) {
      match self.find_accepted_hit_clipped(self.hovered_node) {
        Some((_, cr)) => {
          st.hover_latched_owner = self.hovered_node
          st.hover_latched_region = Some(cr)
          st.hover_latched_logical_rect = self.abs_rect(self.hovered_node)
          self.snapshot_hover_latched_rclip(self.hovered_node)
        }
        None => self.clear_hover_latch_state(st)
      }
    }
  } else {
    self.clear_hover_latch_state(st)
  }
  changed
}

///|
/// Read-only query returning the frozen `Accepted` presented rectangle for `id`.
/// Strictly reads frozen `accepted_hits` / `accepted_extra` (never live `rects` or
/// scroll, so a same-generation rejected relayout / `Retry` can never leak candidate geometry).
pub fn Scene::presented_rect(self : Scene, id : StableId) -> @nb.Rect? {
  if !id.is_present() {
    return None
  }
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    if self.accepted_hits[i].id == id {
      return Some(self.accepted_hits[i].rect)
    }
  }
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) =>
          st.accepted_extra.get(pack_stable_id(id)).map(n => n.window_rect)
        None => None
      }
    None => None
  }
}

///|
/// True iff `slot` or any of its ancestors had an active unconverged transform spring in the
/// last `Accepted` frame (used by `audit_scene` Check #2 overlap & Check #4 focus Warn exemptions).
fn Scene::is_slot_or_ancestor_animating_xform(
  self : Scene,
  slot : Int32,
) -> Bool {
  let ids = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) if !st.accepted_animating_xform_ids.is_empty() =>
          st.accepted_animating_xform_ids
        _ => return false
      }
    None => return false
  }
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps < limit {
    let pk = pack_stable_id({ idx: cur, gen: self.slot_gen[cur], })
    if ids.contains(pk) {
      return true
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  false
}

///|
/// Collect all live `Exiting` accepted layers whose physical subtree has 0 remaining
/// `Running` or `TerminalAwaitingAccept` spring channels and has not yet dispatched `on_exit_done`.
/// `element::Runtime` iterates these in stable order, skipping any whose `on_exit_done` is `None`,
/// and marks + dispatches at most ONE `Some(msg)` per `Accepted` frame.
/// An optional exit target narrows the wait to one node, so an unrelated
/// repeating animation inside the layer cannot keep it alive.
pub fn Scene::completed_exit_layers(
  self : Scene,
  exit_target? : (StableId) -> StableId?,
) -> Array[(StableId, Int32, Int32)] {
  let out : Array[(StableId, Int32, Int32)] = []
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return out
  }
  for al in scold.accepted_layers {
    if (al.flags & layer_flag_exiting) == 0U || !self.is_valid(al.id) {
      continue
    }
    let pk = pack_stable_id(al.id)
    let already_dispatched = match scold.springs {
      Some(st) => st.exit_done_dispatched.contains(pk)
      None => false
    }
    if already_dispatched {
      continue
    }
    let target = match exit_target {
      Some(lookup) => lookup(al.id)
      None => None
    }
    let mut has_active_in_subtree = false
    match scold.springs {
      Some(st) =>
        for ch in st.channels {
          guard self.is_valid(ch.id) else { continue }
          let relevant = match target {
            Some(id) => ch.id == id
            None => self.is_slot_in_subtree(ch.id.idx, al.id.idx)
          }
          if relevant {
            has_active_in_subtree = true
            break
          }
        }
      None => ()
    }
    if !has_active_in_subtree {
      out.push((al.id, al.action_scope, al.action_slot))
    }
  }
  out
}

///|
pub fn Scene::mark_exit_done_dispatched(self : Scene, id : StableId) -> Unit {
  if id.is_present() {
    let st = self.ensure_cold().ensure_springs()
    st.exit_done_dispatched[pack_stable_id(id)] = true
  }
}

///|
/// Diagnostic counter for tests verifying zero-spring `exit_done_dispatched` leak freedom.
pub fn Scene::exit_done_dispatched_count(self : Scene) -> Int32 {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.exit_done_dispatched.length()
        None => 0
      }
    None => 0
  }
}

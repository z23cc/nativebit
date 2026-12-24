///|
priv struct Ghost {
  original : StableId
  shared_only : Bool
  mut parent : StableId
  key : UInt64
  slots : Array[Int32]
  drops : Array[() -> Unit]
  track : MotionTrack
  initial : Float
  mut start : UInt64?
  mut alpha : Float
  mut next : Float
}

///|
pub fn Glides::on_exit(self : Glides, id : StableId, curve : Curve) -> Bool {
  let k = pack_stable_id(id)
  guard self.scene.is_valid(id) &&
    !self.exits.contains(k) &&
    MotionTrack::to(0, 0, 1, curve) is Some(t) else {
    return false
  }
  self.exits[k] = (
    t,
    {
      rect: self.scene.rects[id.idx],
      alpha: 1,
      clip: false,
      stack: None,
      corners: None,
    },
  )
  true
}

///|
fn[T] move_exit_entry(
  table : Map[UInt64, T],
  old : UInt64,
  fresh : UInt64,
) -> Unit {
  if table.get(old) is Some(value) {
    table.remove(old)
    table[fresh] = value
  }
}

///|
/// The detached slot keeps rendering state. Observers, hit snapshots and
/// animation owners belong to the dead handle, never to the new generation.
fn Scene::detach_slot(self : Scene, slot : Int32) -> Unit {
  let old = self.slot_pack(slot)
  self.slot_gen[slot] = (self.slot_gen[slot] + 1U).max(1U)
  let fresh = self.slot_pack(slot)
  if self.cold is Some({ ext: Some(e), .. }) {
    move_exit_entry(e.surface_specs, old, fresh)
    move_exit_entry(e.icon_sources, old, fresh)
    move_exit_entry(e.resolved_icons, old, fresh)
    move_exit_entry(e.fill_motions, old, fresh)
    if e.strokes is Some(lines) {
      move_exit_entry(lines, old, fresh)
    }
    e.drawn.remove(old)
    // Rounds, blur and stroke frames describe a packet, not mutable slot data.
  }
  if self.cold is Some({ springs: Some(st), .. }) {
    // Freeze the shown transform and paint. Direct cleanup prunes the dead
    // channels and their index together, including interaction and layer state.
    move_exit_entry(st.base_xforms, old, fresh)
    if st.accepted_local_xforms.get(old) is Some(xf) {
      st.base_xforms[fresh] = xf
    }
    if st.candidate_paints.get(old) is Some(paint) {
      self.resolved_paints[slot] = paint
    }
    st.accepted_local_xforms.remove(old)
    st.candidate_local_xforms.remove(old)
    st.candidate_paints.remove(old)
    st.accepted_extra.remove(old)
    st.accepted_animating_xform_ids.remove(old)
    st.prev_logical_xform.remove(old)
    st.prev_logical_paint.remove(old)
    st.specs.remove(old)
    st.xform_deltas.remove(old)
    st.exit_done_dispatched.remove(old)
  }
}

///|
/// Keep the slots and shaped paragraphs, under fresh generations. No app id
/// resolves to them, and only the drawing pass follows the detached links.
pub fn Glides::leave(self : Glides, id : StableId) -> Unit {
  let s = self.scene
  let i = id.idx
  guard self.used < 128 &&
    self.ghosts.length() < 16 &&
    s.is_valid(id) &&
    self.exits.get(pack_stable_id(id)) is Some((track, frame)) &&
    s.find_accepted_hit_clipped(id) is Some(_) &&
    s.glide_box(i) is Some(_) else {
    return
  }
  let p = s.parents[i]
  guard p >= 0 else { return }
  let parent = StableId::{ idx: p, gen: s.slot_gen[p], }
  let slots = [i]
  let mut j = 0
  while j < slots.length() {
    let mut c = s.first_child[slots[j]]
    while c >= 0 {
      guard self.used + slots.length() < 128 else { return }
      slots.push(c)
      c = s.next_sibling[c]
    }
    j += 1
  }
  let key = s.keys[i]
  let initial = frame.alpha
  s.rects[i] = frame.rect
  s.unlink_child(i, p)
  s.cold_release_subtree(i)
  for slot in slots {
    let old = StableId::{ idx: slot, gen: s.slot_gen[slot], }
    s.detach_slot(slot)
    for g in self.ghosts {
      if g.parent == old {
        g.parent = { idx: slot, gen: s.slot_gen[slot], }
      }
    }
    s.keys[slot] = 0
    s.action_slot[slot] = -1
    s.control_flags[slot] = s.control_flags[slot] & ctrl_clip_rounded
    s.text_overlays.remove(slot)
    if s.focused_node.idx == slot {
      s.focused_node = StableId::invalid()
      s.focus_visible = false
    }
    if s.captured_pointer().idx == slot {
      s.clear_pointer_capture()
    }
  }
  // A Retry can keep the old hit snapshot alive after the scope has died.
  s.accepted_hits.retain(e => s.is_valid(e.id))
  s.refresh_hover_presented() |> ignore
  s.mark_structural_change(p)
  self.used += slots.length()
  self.ghosts.push({
    original: id,
    shared_only: self.items.get(i) is Some({ fade: Some(_), .. }),
    parent,
    key,
    slots,
    drops: [],
    track,
    initial,
    start: None,
    alpha: initial,
    next: initial,
  })
}

///|
pub fn Glides::hold(self : Glides, id : StableId, drop : () -> Unit) -> Bool {
  for g in self.ghosts {
    if g.slots.contains(id.idx) {
      g.drops.push(drop)
      return true
    }
  }
  false
}

///|
fn Glides::stage_exits(self : Glides, now : UInt64, still : Bool) -> Bool {
  let s = self.scene
  self.trailing.clear()
  self.exits.retain((k, _) => s.is_valid(unpack_stable_id(k)))
  for g in self.ghosts {
    g.next = 0
    guard !g.shared_only &&
      !still &&
      !self.claimed.contains(g.slots[0]) &&
      s.is_valid(g.parent) else {
      continue
    }
    let p = g.parent.idx
    let i = g.slots[0]
    let r = s.rects[i]
    let id = s.find_unique_by_key(g.key)
    if g.key != 0 &&
      s.is_valid(id) &&
      s.parents[id.idx] == p &&
      s.glide_box(id.idx) is Some(_) {
      if self.sources.contains(id.idx) {
        continue
      }
      let end = s.rects[id.idx]
      self.sources[id.idx] = (
        @nb.Rect::new(r.x - end.x, r.y - end.y, r.w, r.h),
        g.alpha,
      )
      let item = match self.items.get(id.idx) {
        Some(item) if item.id == id => item
        _ =>
          {
            id,
            track: g.track,
            shared: 0,
            shared_group: 0,
            fade: None,
            blend: None,
            visible: true,
            returning: true,
            enter: false,
            accepted: None,
            staged: None,
          }
      }
      self.items[id.idx] = item
      continue
    }
    let start = g.start.unwrap_or(now)
    g.start = Some(start)
    let (progress, _, done) = g.track.sample(now - start.min(now))
    guard !done else { continue }
    g.next = g.initial * Float::from_double(1 - progress).clamp(min=0, max=1)
    let list = self.trailing.get(p).unwrap_or([])
    list.push(i)
    self.trailing[p] = list
    self.draw[i] = {
      rect: r,
      alpha: g.next,
      clip: false,
      stack: None,
      corners: None,
    }
  }
  !self.trailing.is_empty()
}

///|
pub fn Glides::finish_exits(self : Glides, close : Bool) -> Unit {
  self.ghosts.retain(g => {
    g.alpha = g.next
    if !close && g.alpha > 0 {
      return true
    }
    for drop in g.drops {
      drop()
    }
    self.scene.free_subtree(g.slots[0])
    self.used -= g.slots.length()
    false
  })
}

///|
impl HostPass for GlidePass with fn trailing(self, slot) {
  self.trailing.get(slot)
}

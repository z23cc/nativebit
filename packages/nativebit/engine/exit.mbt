///|
priv struct Ghost {
  parent : StableId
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
    { rect: self.scene.rects[id.idx], alpha: 1, clip: false, },
  )
  true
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
    let old = s.slot_pack(slot)
    s.slot_gen[slot] = (s.slot_gen[slot] + 1U).max(1U)
    let pk = s.slot_pack(slot)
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
    if s.cold is Some({ ext: Some(ext), .. }) {
      if ext.surface_specs.get(old) is Some(surface) {
        ext.surface_specs[pk] = surface
      }
      if ext.icon_sources.get(old) is Some(icon) {
        ext.icon_sources[pk] = icon
      }
    }
    if s.cold is Some({ springs: Some(st), .. }) {
      if st.accepted_local_xforms.get(old) is Some(xf) {
        st.base_xforms[pk] = xf
      }
      if st.candidate_paints.get(old) is Some(paint) {
        s.resolved_paints[slot] = paint
      }
    }
  }
  // A Retry can keep the old hit snapshot alive after the scope has died.
  s.accepted_hits.retain(e => s.is_valid(e.id))
  s.refresh_hover_presented() |> ignore
  s.mark_structural_change(p)
  self.used += slots.length()
  self.ghosts.push({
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
    guard !still && !self.claimed.contains(g.slots[0]) && s.is_valid(g.parent) else {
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
    self.draw[i] = { rect: r, alpha: g.next, clip: false, }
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

///|
priv struct SharedBox {
  id : StableId
  node : ShownNode
  mut stack : PictureStack
  mut blend : Blend?
  mut rect : @nb.Rect
  mut alpha : Float
}

///|
/// Only one visible endpoint per layer and key can take part. A covered
/// navigation page stays mounted but has an empty clip.
fn Glides::pair(self : Glides, still : Bool, same_size : Bool) -> Unit {
  self.destinations.clear()
  self.sources.clear()
  self.claimed.clear()
  let scene = self.scene
  let vp = @nb.Rect::new(0, 0, self.next.0, self.next.1)
  for i, item in self.items {
    item.blend = None
    item.visible = item.shared == 0
    guard item.shared != 0 &&
      scene.is_valid(item.id) &&
      scene.glide_box(i) is Some(_) else {
      continue
    }
    let node = scene.shown_in(i, scene.next_xforms(), vp)
    guard node.visible_rect() is Some(_) else { continue }
    let layer = scene.layer_index_of(item.id)
    guard !scene.is_layer_idx_exiting(layer) else { continue }
    let owner = if layer >= 0 && scene.cold is Some(c) {
      c.layers[layer].id
    } else {
      scene.root
    }
    let key = (pack_stable_id(owner), item.shared_group, item.shared)
    item.visible = true
    self.destinations[key] = if self.destinations.contains(key) {
      None
    } else {
      let face = Face::{ id: item.id, rect: scene.rects[i], alpha: 1, }
      let stack = PictureStack::{
        faces: [face],
        radius: scene.candidate_paint_for(scene.ensure_cold().springs, i).radius,
        mode: Unscaled,
        clip: false,
      }
      Some({
        id: item.id,
        node,
        rect: node.window_rect(),
        alpha: 1,
        stack,
        blend: None,
      })
    }
  }
  guard same_size else { return }
  for key, dest in self.destinations {
    if dest is Some(d) && self.previous.get(key) is Some(Some(old)) {
      let item = self.items[d.id.idx]
      if item.fade is Some((mode, clip)) {
        let blend = if d.id == old.id {
          old.blend
        } else {
          Some(Blend::{ from: old.stack, mode, clip, })
        }
        if blend is Some(b) {
          item.blend = Some((b, d))
          d.blend = Some(b)
        }
      }
      if old.id == d.id || (still && d.blend is None) {
        continue
      }
      self.sources[d.id.idx] = (
        d.node.local_rect(old.rect),
        if d.blend is Some(_) {
          0
        } else {
          old.alpha
        },
      )
      self.claimed[old.id.idx] = true
    }
  }
}

///|
/// Window space survives different scroll offsets. Track the last *drawn*
/// position so reversing a push halfway goes back from that point.
fn Glides::accept_shared(self : Glides) -> Unit {
  for _, dest in self.destinations {
    if dest is Some(d) &&
      self.items.get(d.id.idx) is Some({ staged: Some(a), .. }) {
      d.rect = d.node.group_rect(
        @nb.Rect::new(
          a.shown.x - a.target.x,
          a.shown.y - a.target.y,
          a.shown.w,
          a.shown.h,
        ),
      )
      d.alpha = a.alpha
      if !a.active {
        d.blend = None
      }
    }
  }
  let old = self.previous
  self.previous = self.destinations
  self.destinations = old
}

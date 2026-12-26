///|
/// Where a wheel goes. Every way to scroll asks here: `apply_scroll`, `apply_scroll_ext`, and the
/// handlers in front of them.
///
/// The topmost overlay layer that shows something at the point has the wheel to itself: what is
/// behind it stays still, whether or not the layer scrolls. In that layer the wheel goes to the
/// closest box with room along its main direction.

///|
/// The root of the topmost layer that shows something at the point, by the rule for a press outside
/// of a layer (`check_outside_click_accepted`): the bare wrapper of a layer does not count. The
/// page has a root of its own beside them, so what a layer on its way out still shows is not part of
/// it. Reached through `SceneColdState::wheel_root`, so that a window without layers links none of
/// it. -1 where that layer is gone and only still on screen: nothing scrolls there.
fn Scene::layer_root_at(self : Scene, x : Float, y : Float) -> Int32 {
  if self.cold is Some(cold) {
    for i = cold.accepted_layers.length() - 1; i > 0; i = i - 1 {
      let layer = cold.accepted_layers[i]
      if (layer.flags & (layer_flag_exiting | layer_flag_passive)) == 0U &&
        layer.layer_idx >= cold.accepted_inert_floor &&
        layer.contains(x, y) {
        return if self.is_valid(layer.id) { layer.id.idx } else { -1 }
      }
    }
  }
  self.layer_main_root().idx
}

///|
/// The root of the layer that has the wheel at a point, `None` where that layer is gone and only
/// still on screen. Whether it takes input now is for the caller to ask.
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::wheel_layer(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> StableId? {
  let slot = match self.cold {
    Some({ wheel_root: Some(f), .. }) =>
      f(self, @nb.sanitize_float(x_pt), @nb.sanitize_float(y_pt))
    _ => self.layer_main_root().idx
  }
  if slot < 0 {
    None
  } else {
    Some({ idx: slot, gen: self.slot_gen[slot], })
  }
}

///|
/// Offers a wheel at a point to the boxes it is for, the closest first, until one takes it: the box
/// under the pointer and what is around it, up to the root of its layer. A scroller that is only
/// behind that box, as a list is behind its scroll bar, comes before what is around both.
fn Scene::offer_wheel(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  take : (Int32) -> Bool,
) -> Unit {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  let root = match self.cold {
    Some({ wheel_root: Some(f), .. }) => f(self, x, y)
    _ => self.root.idx
  }
  let mut at = -1
  let mut scroller = -1
  for i = self.accepted_hits.length() - 1; i >= 0 && scroller < 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if (at < 0 || e.scrollable) &&
      self.is_valid(e.id) &&
      e.contains(x, y) &&
      self.slot_has_ancestor(e.id.idx, root) {
      if at < 0 {
        at = e.id.idx
      }
      if e.scrollable {
        scroller = e.id.idx
      }
    }
  }
  while at >= 0 {
    if scroller >= 0 && self.slot_has_ancestor(scroller, at) {
      at = scroller
      scroller = -1
    }
    if take(at) || at == root {
      break
    }
    at = self.parents[at]
  }
}

///|
/// `offer_wheel` over the accepted frame as it is drawn, with its rounded clips.
pub fn Scene::offer_wheel_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  take : (StableId) -> Bool,
) -> Unit {
  self.offer_wheel(x_pt, y_pt, slot => {
    take({ idx: slot, gen: self.slot_gen[slot], })
  })
}

///|
/// The box that a wheel at a point scrolls, -1 for none. Where none has room along the main
/// direction, the closest one with any takes what little goes the other way.
fn Scene::wheel_target(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  dx_pt : Float,
  dy_pt : Float,
) -> Int32 {
  let mut target = -1
  self.offer_wheel(x_pt, y_pt, slot => {
    let (x, y) = self.max_scroll_d(slot)
    let has_room = (if dx_pt.abs() > dy_pt.abs() { x } else { y }) > 0.0
    if has_room || (target < 0 && x + y > 0.0) {
      target = slot
    }
    has_room
  })
  target
}

///|
fn Scene::scroll_by_wheel(
  self : Scene,
  slot : Int32,
  dx_pt : Float,
  dy_pt : Float,
) -> Bool {
  guard slot >= 0 && self.scroll_slot_by(slot, dx_pt, dy_pt) else {
    return false
  }
  // The action of the accepted frame, which a later one may replace.
  for e in self.accepted_hits {
    if e.id.idx == slot {
      self.scroll_pending_scope[slot] = e.action_scope
      self.scroll_pending_slot[slot] = e.action_slot
    }
  }
  true
}

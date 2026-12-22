///|
/// Declares a tooltip for the node keyed `anchor_key`: a passive layer keyed `key`, shown
/// while the anchor is hovered or focused (hover first, one tooltip at a time) and eligible.
/// It takes no pointer hit, focus or Cancel of its own; a Cancel while it shows hides it
/// until both hover and focus have left the anchor. Returns `false` where `show_layer`
/// would.
pub fn SceneDriver::tooltip(
  self : SceneDriver,
  owner : Scope,
  key : UInt64,
  anchor_key : UInt64,
  build : (Scope, NodeHandle) -> Unit,
  placement~ : @engine.Placement = TopStart,
  gap_pt~ : Float = 6.0,
) -> Bool {
  guard self.live_layer_ctl() is Some(ctl) && anchor_key != 0UL else {
    return false
  }
  let spec = LayerSpec::new(
    key,
    anchor_key~,
    placement~,
    gap_pt~,
    topmost=true,
    passive=true,
  )
  let shown = ctl.tip_shown
  ctl.add_row(
    owner,
    () => shown.get() == anchor_key,
    spec,
    build,
    None,
    None,
    None,
    anchor_key,
  )
}

///|
/// Whether `id` is the node keyed `anchor` or lies inside it.
fn LayerCtl::tip_over(
  self : LayerCtl,
  anchor : UInt64,
  id : @engine.StableId,
) -> Bool {
  let scene = self.driver.scene
  guard id.is_present() && scene.is_valid(id) else { return false }
  let target = scene.find_by_key(anchor)
  guard target.is_present() else { return false }
  let found = Ref(false)
  scene.ax_live_is_hidden(id, p => {
    if engine_unpack(p) == target {
      found.val = true
      true
    } else {
      false
    }
  })
  |> ignore
  found.val
}

///|
/// Hides a showing tooltip for a Cancel; returns whether there was one.
fn LayerCtl::dismiss_tooltip(self : LayerCtl) -> Bool {
  let shown = self.tip_shown.peek()
  guard shown != 0UL else { return false }
  if !self.tip_suppressed.contains(shown) {
    self.tip_suppressed.push(shown)
  }
  self.tip_shown.set(0UL)
  true
}

///|
impl LayerHooks for LayerCtl with fn sync_tooltip(self) {
  guard self.rows.iter().any(r => r.tip_anchor != 0UL) ||
    self.tip_shown.peek() != 0UL else {
    return
  }
  let d = self.driver
  let scene = d.scene
  // Hover and focus count as input does: a hidden node (or one under a hidden ancestor)
  // points at nothing, even while the engine still records it.
  let visible = (id : @engine.StableId) => {
    if id.is_present() && scene.is_valid(id) && !d.is_hidden(id) {
      id
    } else {
      @engine.StableId::invalid()
    }
  }
  let hovered = visible(scene.hovered_id())
  let focused = visible(scene.focused_id())
  let kept = self.tip_suppressed.filter(a => {
    self.tip_over(a, hovered) || self.tip_over(a, focused)
  })
  self.tip_suppressed.clear()
  self.tip_suppressed.append(kept)
  let mut pick = 0UL
  for over in [hovered, focused] {
    for r in self.rows {
      let anchor = r.tip_anchor
      if pick == 0UL &&
        anchor != 0UL &&
        !self.tip_suppressed.contains(anchor) &&
        self.tip_over(anchor, over) {
        // The anchor itself must be able to take input and be on screen.
        let a = scene.find_by_key(anchor)
        let sized = match scene.abs_rect(a) {
          Some(r) => r.w > 0.0 && r.h > 0.0
          None => false
        }
        if LayerHooks::eligible(self, a) &&
          (scene.control_flags_of(a) & @engine.ctrl_disabled) == 0U &&
          !d.is_hidden(a) &&
          sized {
          pick = anchor
        }
      }
    }
  }
  self.tip_shown.set_if_changed(pick) |> ignore
}

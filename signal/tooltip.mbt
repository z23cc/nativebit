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
  guard self.layer_ctl is Some(ctl) && anchor_key != 0UL else { return false }
  let spec = LayerSpec::new(
    key,
    anchor_key~,
    placement~,
    gap_pt~,
    topmost=true,
    passive=true,
  )
  let shown = ctl.tip_shown
  let slot = ctl.add_row(
    owner,
    () => shown.get() == anchor_key,
    spec,
    build,
    None,
    None,
    None,
  )
  guard slot >= 0 else { return false }
  ctl.tips.push((slot, anchor_key))
  true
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
  guard !self.tips.is_empty() else { return }
  let scene = self.driver.scene
  let hovered = scene.hovered_id()
  let focused = scene.focused_id()
  let kept = self.tip_suppressed.filter(a => {
    self.tip_over(a, hovered) || self.tip_over(a, focused)
  })
  self.tip_suppressed.clear()
  self.tip_suppressed.append(kept)
  let mut pick = 0UL
  for over in [hovered, focused] {
    for tip in self.tips {
      let (slot, anchor) = tip
      if pick == 0UL &&
        self.row(slot) is Some(_) &&
        !self.tip_suppressed.contains(anchor) &&
        self.tip_over(anchor, over) {
        let a = scene.find_by_key(anchor)
        if LayerHooks::eligible(self, a) &&
          (scene.control_flags_of(a) & @engine.ctrl_disabled) == 0U {
          pick = anchor
        }
      }
    }
  }
  self.tip_shown.set_if_changed(pick) |> ignore
}

///|
/// Keep overlays in this driver's window even when its host offers popups.
pub fn SceneDriver::set_popups_enabled(
  self : SceneDriver,
  enabled : Bool,
) -> Unit {
  self.scene.set_popups_enabled(enabled)
}

///|
/// A window that moves, hides or resigns focus hides its popup surfaces
/// immediately. Run after dispatch, with the layer ids from the last accepted
/// picture. The next settle retires even a panel already fading out.
pub fn SceneDriver::dismiss_window_popups(
  self : SceneDriver,
  shown : Array[@engine.PopupPacket],
) -> Unit {
  guard self.live_layer_ctl() is Some(ctl) else { return }
  for i = shown.length() - 1; i >= 0; i = i - 1 {
    let id = shown[i].id
    guard ctl.find(id) is Some(row) && row.inst is Some(inst) else { continue }
    if row.spec.exit_phase && !ctl.exit_done.contains(id) {
      ctl.exit_done.push(id)
    }
    if row.tip_anchor != 0UL {
      ctl.dismiss_tooltip() |> ignore
    } else if !inst.exiting {
      ctl.dismiss(id, Cancel)
    }
  }
}

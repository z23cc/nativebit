///|
/// Only an interactive desktop window supplies this capability. At submit,
/// stage the driver's scene.popup_packets() alongside the owner packet.
pub fn RuntimeHost::set_popup_host(
  self : RuntimeHost,
  host : @engine.PopupHost?,
  screen_points~ : Bool = false,
) -> Unit {
  self.driver.scene().set_popup_host(host, screen_points~)
}

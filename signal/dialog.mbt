///|
/// A modal dialog layer keyed `key`: autofocus, focus restored on close, centered with a
/// 12 pt margin. Its panel is published as a `ModalDialog` named `title`; the visible
/// title text itself is hidden from AX. `build_body` and `build_actions` fill the two
/// regions below it; there is no default Enter action, and Tab stays inside. Returns
/// `false` where `show_layer` would.
pub fn SceneDriver::dialog(
  self : SceneDriver,
  owner : Scope,
  when : () -> Bool,
  key : UInt64,
  title : String,
  build_body : (Scope, NodeHandle) -> Unit,
  build_actions : (Scope, NodeHandle) -> Unit,
  on_dismiss : (DismissReason) -> Unit,
  dismiss_on_outside~ : Bool = true,
  panel_layout~ : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    direction: Column,
  },
  panel_paint? : @engine.PaintStyle,
) -> Bool {
  let spec = LayerSpec::new(
    key,
    modal=true,
    autofocus=true,
    restore_focus=true,
    dismiss_on_outside~,
    margin_pt=12.0,
  )
  self.show_layer(
    owner,
    when,
    spec,
    (s, mount) => {
      let panel = NodeHandle::box(
        s,
        self.scene,
        key ^ 0xD1A1_0000_0000_0001UL,
        layout=panel_layout,
        paint?=panel_paint,
      )
      mount.append(panel) |> ignore
      self.set_ax_role(panel, Some(ModalDialog)) |> ignore
      self.set_ax_label(panel, title) |> ignore
      let heading = NodeHandle::text(
        s,
        self.scene,
        key ^ 0xD1A1_0000_0000_0002UL,
        title,
      )
      panel.append(heading) |> ignore
      self.set_hidden(heading, true) |> ignore
      let body = NodeHandle::box(s, self.scene, key ^ 0xD1A1_0000_0000_0003UL)
      panel.append(body) |> ignore
      build_body(s, body)
      let actions = NodeHandle::box(
        s,
        self.scene,
        key ^ 0xD1A1_0000_0000_0004UL,
      )
      panel.append(actions) |> ignore
      build_actions(s, actions)
    },
    on_dismiss~,
  )
}

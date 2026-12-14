///|
/// Centered modal with a named accessibility scope. The caller supplies the
/// surface and its controls, and removes the entry to close it.
pub fn[Msg] dialog(
  label : String,
  content : @element.Element[Msg],
  dismiss : (@element.DismissReason) -> Msg,
  key : UInt64,
  dismiss_on_outside~ : Bool = true,
) -> @element.OverlayEntry[Msg] {
  let root = @element.div()
    .key(part_key(key, 0x444C475F524F4F54UL))
    .ax(role=ModalDialog, label~)
    .row()
    .child(content)
  @element.overlay_entry(
    key,
    root,
    modal=true,
    dismiss_on_outside~,
    autofocus=true,
    restore_focus=true,
    placement=Center,
    margin_pt=12.0,
    on_dismiss=dismiss,
  )
}

///|
/// Tooltip shown by the runtime when the keyed anchor is hovered or focused.
/// Supply a passive visual. The wrapper supplies its accessible name and owner.
pub fn[Msg] tooltip(
  label : String,
  content : @element.Element[Msg],
  key : UInt64,
  anchor_key : UInt64,
) -> @element.OverlayEntry[Msg] {
  let root = @element.div()
    .key(part_key(key, 0x5449505F524F4F54UL))
    .ax(role=Tooltip, label~, owner_key=anchor_key)
    .row()
    .child(content.disabled().ax_hidden())
  @element.overlay_entry(
    key,
    root,
    anchor_key~,
    placement=TopStart,
    gap_pt=6.0,
    margin_pt=8.0,
  )
}

///|
/// Polite bottom-right status with a caller-supplied passive visual. The app
/// controls its lifetime and can change the key to announce a repeat.
pub fn[Msg] toast(
  label : String,
  content : @element.Element[Msg],
  key : UInt64,
) -> @element.OverlayEntry[Msg] {
  let root = @element.div()
    .key(part_key(key, 0x5453545F524F4F54UL))
    .ax(role=Status, label~)
    .row()
    .child(content.disabled().ax_hidden())
  // Placement clamps the offset against the viewport's bottom-right margin.
  @element.overlay_entry(
    key,
    root,
    placement=ViewportOffset(1000000.0, 1000000.0),
    margin_pt=16.0,
  )
}

///|
/// Anchored, non-modal surface. Include it in the layer stack while open.
/// Escape reports `Cancel`. The caller wires the trigger and dismissal state.
pub fn[Msg] popover(
  label : String,
  content : @element.Element[Msg],
  dismiss : (@element.DismissReason) -> Msg,
  key : UInt64,
  anchor_key : UInt64,
  placement~ : @engine.Placement = BottomStart,
  dismiss_on_outside~ : Bool = true,
  autofocus~ : Bool = true,
  restore_focus~ : Bool = true,
) -> @element.OverlayEntry[Msg] {
  let root = @element.div()
    .key(part_key(key, 0x504F505F524F4F54UL))
    .ax(role=Group, label~)
    .row()
    .child(content)
  @element.overlay_entry(
    key,
    root,
    anchor_key~,
    placement~,
    dismiss_on_outside~,
    autofocus~,
    restore_focus~,
    on_dismiss=dismiss,
  )
}

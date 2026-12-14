///|
/// Inner element keys are salted so they never collide with the overlay entry key, which the
/// layer wrapper uses as its own element key.
fn overlay_part_key(key : UInt64, salt : UInt64) -> UInt64 {
  let mixed = (key ^ salt) * 0x100000001b3UL
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

///|
fn[Msg] overlay_panel(
  title : String,
  body : @element.Element[Msg],
  theme : Theme,
  surface_key : UInt64,
  width_pt : Float,
) -> @element.Element[Msg] {
  @element.div()
  .key(surface_key)
  .col()
  .w_pt(width_pt)
  .flex_shrink(1.0)
  .padding(theme.padding_pt * 2.0)
  .gap(theme.padding_pt * 1.5)
  .radius(theme.radius_pt)
  .bg(theme.bg_elevated)
  .border(1.0, theme.border)
  .shadow(@nb.Color::rgba(0, 0, 0, 96), 16.0, offset_y_pt=6.0)
  .child(
    @element.text(
      title,
      size_pt=theme.font_size_pt + 2.0,
      color=theme.text_primary,
    ).ax_hidden(),
  )
  .child(body)
}

///|
/// Centered modal dialog layer named by `title` (`ModalDialog`). Focus moves into the layer and
/// is trapped there; Escape, and outside clicks when `dismiss_on_outside`, report through
/// `dismiss`, and focus returns to the opener when the layer closes. The caller's `body`
/// supplies the message and the Cancel/confirm buttons; there is no default Enter action.
pub fn[Msg] dialog(
  title : String,
  body : @element.Element[Msg],
  dismiss : (@element.DismissReason) -> Msg,
  theme : Theme,
  key : UInt64,
  width_pt~ : Float = 320.0,
  dismiss_on_outside~ : Bool = true,
) -> @element.OverlayEntry[Msg] {
  let panel = overlay_panel(
    title,
    body,
    theme,
    overlay_part_key(key, 0x444C475F50414E4CUL),
    width_pt,
  )
  @headless.dialog(title, panel, dismiss, key, dismiss_on_outside~)
}

///|
/// Tooltip layer naming the element keyed `anchor_key`. Declare it whenever the trigger is
/// enabled: the runtime decides when it is shown (hover or focus, one at a time). It takes
/// no focus, clicks or dismiss action, and is placed above the trigger, flipping below when
/// there is no room.
pub fn[Msg] tooltip(
  text : String,
  theme : Theme,
  key : UInt64,
  anchor_key : UInt64,
  width_pt~ : Float = 220.0,
) -> @element.OverlayEntry[Msg] {
  let bubble = @element.div()
    .key(overlay_part_key(key, 0x5449505F42554242UL))
    .w_pt(width_pt)
    .flex_shrink(1.0)
    .padding_xy(theme.padding_pt, theme.padding_pt * 0.75)
    .radius(theme.radius_pt * 0.75)
    .bg(theme.text_primary)
    .child(
      @element.text(text, size_pt=theme.label_size_pt, color=theme.bg_surface),
    )
  @headless.tooltip(text, bubble, key, anchor_key)
}

///|
/// Polite status toast (`Status`) near the bottom of the window. It takes no focus, actions
/// or dismissal: the app controls its lifetime, and changes `key` to announce a repeat of
/// the same text.
pub fn[Msg] toast(
  text : String,
  theme : Theme,
  key : UInt64,
  width_pt~ : Float = 256.0,
) -> @element.OverlayEntry[Msg] {
  let card = @element.div()
    .key(overlay_part_key(key, 0x5453545F43415244UL))
    .row()
    .w_pt(width_pt)
    .flex_shrink(1.0)
    .align_items(Center)
    .gap(theme.padding_pt)
    .padding_xy(theme.padding_pt * 1.5, theme.padding_pt)
    .radius(theme.radius_pt)
    .bg(theme.bg_elevated)
    .border(1.0, theme.border)
    .shadow(@nb.Color::rgba(0, 0, 0, 72), 12.0, offset_y_pt=4.0)
    .children([
      @element.div()
      .key(overlay_part_key(key, 0x5453545F42415220UL))
      .w_pt(4.0)
      .h_pt(theme.font_size_pt + 4.0)
      .flex_shrink(0.0)
      .radius(2.0)
      .bg(theme.accent),
      @element.text(text, size_pt=theme.font_size_pt, color=theme.text_primary).flex_shrink(
        1.0,
      ),
    ])
  @headless.toast(text, card, key)
}

///|
/// Themed non-modal surface anchored to `anchor_key`. Include it while open
/// and wire the trigger and dismissal to the app's state.
pub fn[Msg] popover(
  title : String,
  body : @element.Element[Msg],
  dismiss : (@element.DismissReason) -> Msg,
  theme : Theme,
  key : UInt64,
  anchor_key : UInt64,
  width_pt~ : Float = 320.0,
  placement~ : @engine.Placement = BottomStart,
  dismiss_on_outside~ : Bool = true,
  autofocus~ : Bool = true,
  restore_focus~ : Bool = true,
) -> @element.OverlayEntry[Msg] {
  let panel = overlay_panel(
    title,
    body,
    theme,
    overlay_part_key(key, 0x504F505F50414E4CUL),
    width_pt,
  )
  @headless.popover(
    title,
    panel,
    dismiss,
    key,
    anchor_key,
    placement~,
    dismiss_on_outside~,
    autofocus~,
    restore_focus~,
  )
}

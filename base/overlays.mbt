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
/// Viewport offset beyond any real window; `place` clamps it to the bottom-right margin.
let overlay_far_corner : Float = 1000000.0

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
  let panel = @element.div()
    .key(overlay_part_key(key, 0x444C475F50414E4CUL))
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
  let root = @element.div()
    .key(overlay_part_key(key, 0x444C475F524F4F54UL))
    .ax(role=ModalDialog, label=title)
    .row()
    .child(panel)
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
  // Block pointer hits through the bubble without disabling its semantic owner.
  let bubble = @element.div()
    .disabled()
    .key(overlay_part_key(key, 0x5449505F42554242UL))
    .w_pt(width_pt)
    .flex_shrink(1.0)
    .padding_xy(theme.padding_pt, theme.padding_pt * 0.75)
    .radius(theme.radius_pt * 0.75)
    .bg(theme.text_primary)
    .child(
      @element.text(text, size_pt=theme.label_size_pt, color=theme.bg_surface).ax_hidden(),
    )
  let root = @element.div()
    .key(overlay_part_key(key, 0x5449505F524F4F54UL))
    .ax(role=Tooltip, label=text, owner_key=anchor_key)
    .row()
    .child(bubble)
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
    .disabled()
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
      .bg(theme.accent)
      .ax_hidden(),
      @element.text(text, size_pt=theme.font_size_pt, color=theme.text_primary)
      .flex_shrink(1.0)
      .ax_hidden(),
    ])
  let root = @element.div()
    .key(overlay_part_key(key, 0x5453545F524F4F54UL))
    .ax(role=Status, label=text)
    .row()
    .child(card)
  @element.overlay_entry(
    key,
    root,
    placement=ViewportOffset(overlay_far_corner, overlay_far_corner),
    margin_pt=16.0,
  )
}

///|
fn[Msg] dock_button(
  glyph : String,
  label : String,
  msg : Msg,
  theme : @base.Theme,
  key : UInt64,
  disabled : Bool,
) -> @element.Element[Msg] {
  let text_color = if disabled {
    theme.text_disabled
  } else {
    theme.text_primary
  }
  let button = @element.div()
    .key(key)
    .ax(role=Button, label~)
    .flex_shrink(0.0)
    .align_items(Center)
    .justify_content(Center)
    .overflow(Clip)
    .child(
      @element.text(glyph, size_pt=12.0, color=text_color, wrap=false).ax_hidden(),
    )
  if disabled {
    button.disabled()
  } else {
    button
    .focusable()
    .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
    .active_bg(theme.bg_active)
    .hover_bg(theme.bg_hover)
    .on_click(msg)
    .keymap([(@engine.chord_key(0U, @engine.vk_return), 1U)], _ => msg)
  }
}

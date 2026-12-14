///|
/// Controlled tabs require NBAX v3 (Phase 5.1B3, `docs/phase5-spec.md` §5).
/// The app owns `selected`, every message and the panel content. Tabs only emit the supplied `msg`.
/// Layout: TabList (`max(34, theme.row_h_pt)` tall) above a 1pt divider, `gap` and the TabPanel.
/// Tabs keep their natural width (they never shrink or clip their label).

///|
let tab_indicator_pt : Float = 2.0

///|
let tab_gap_pt : Float = 2.0

///|
/// One tab of `tabs`. `key` must be non-zero and unique within the view;
/// `msg` selects this tab (re-selecting the selected tab re-emits it).
pub struct TabItem[Msg] {
  key : UInt64
  label : String
  msg : Msg
  disabled : Bool
}

///|
pub fn[Msg] TabItem::new(
  key : UInt64,
  label : String,
  msg : Msg,
  disabled~ : Bool = false,
) -> TabItem[Msg] {
  { key, label, msg, disabled, }
}

///|
fn[Msg] tab_view(
  item : @headless.ControlState,
  theme : Theme,
) -> @element.Element[Msg] {
  let selected = item.selected
  let disabled = item.disabled
  let style = theme.control_style(Ghost, disabled~)
  let fg = if disabled {
    theme.text_disabled
  } else if selected {
    theme.text_primary
  } else {
    theme.text_muted
  }
  let bar = @element.div().h_pt(tab_indicator_pt).flex_shrink(0.0)
  let bar = if selected {
    bar.bg(if disabled { theme.text_disabled } else { theme.accent })
  } else {
    bar
  }
  let el = @element.div()
    .col()
    .h_pt(style.height_pt)
    .flex_shrink(0.0)
    .radius(style.radius_pt)
    .children([
      @element.div()
      .row()
      .flex_grow(1.0)
      .padding_xy(style.padding_x_pt, 0.0)
      .align_items(Center)
      .justify_content(Center)
      .child(
        @element.text(
          item.label,
          size_pt=style.font_size_pt,
          color=fg,
          wrap=false,
        )
        .flex_shrink(0.0)
        .ax_hidden(),
      ),
      bar.ax_hidden(),
    ])
  style.interaction(el, 0.0)
}

///|
/// Controlled horizontal tabs with a panel. `label` names the TabList for AX only.
/// A tab is selected when its key equals `selected`; when no key matches, none is.
/// The app renders the selected tab's content as `panel`; the TabPanel takes the selected
/// tab's label as its AX name and points `owner_key` at it.
/// Tab enters on the selected tab if enabled, otherwise the first enabled one.
/// Left/Right, Home and End move focus and emit the target tab's `msg`, skipping disabled tabs.
/// Space emits the focused tab's `msg`; Enter is not bound. `disabled=true` disables every tab.
/// `gap` separates the TabList divider from the panel.
pub fn[Msg] tabs(
  label : String,
  items : Array[TabItem[Msg]],
  selected : UInt64,
  panel : @element.Element[Msg],
  theme : Theme,
  key : UInt64,
  disabled~ : Bool = false,
  gap~ : Float = 12.0,
) -> @element.Element[Msg] {
  let choices = items.map(item => {
    @headless.Choice::new(
      item.key,
      item.label,
      item.msg,
      disabled=item.disabled,
    )
  })
  let (list, content) = @headless.tab_parts(
    label,
    choices,
    selected,
    panel,
    key,
    item => tab_view(item, theme),
    disabled~,
  )
  let list = list
    .row()
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .gap(tab_gap_pt)
  @element.div()
  .key(key)
  .col()
  .gap(gap)
  .children([
    @element.div().col().flex_shrink(0.0).children([list, divider(theme)]),
    content.col().flex_grow(1.0),
  ])
}

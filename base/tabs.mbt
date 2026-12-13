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
fn tabs_part_key(key : UInt64, salt : UInt64) -> UInt64 {
  let mixed = (key ^ salt) * 0x100000001b3UL
  if mixed == 0UL {
    1UL
  } else {
    mixed
  }
}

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
  item : TabItem[Msg],
  selected : Bool,
  theme : Theme,
  disabled : Bool,
) -> @element.Element[Msg] {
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
    .key(item.key)
    .ax(role=Tab(selected), label=item.label)
    .col()
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .radius(theme.radius_pt)
    .children([
      @element.div()
      .row()
      .flex_grow(1.0)
      .padding_xy(theme.padding_pt * 1.5, 0.0)
      .align_items(Center)
      .justify_content(Center)
      .child(
        @element.text(
          item.label,
          size_pt=theme.font_size_pt,
          color=fg,
          wrap=false,
        )
        .flex_shrink(0.0)
        .ax_hidden(),
      ),
      bar.ax_hidden(),
    ])
  if disabled {
    return el.disabled()
  }
  el
  .focusable()
  // Offset 0 keeps the ring inside the TabList.
  .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
  // State patches resolve first-match per property, so Active must precede Hover.
  .active_bg(theme.bg_active)
  .hover_bg(theme.bg_hover)
  .roving_choice(selected)
  .on_click(item.msg)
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
  let mut owner = 0UL
  let mut panel_label = ""
  for item in items {
    if item.key == selected {
      owner = item.key
      panel_label = item.label
      break
    }
  }
  let list = @element.div()
    .key(tabs_part_key(key, 0x5441424C4953545FUL))
    .ax(role=TabList, label~)
    .row()
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .gap(tab_gap_pt)
    .focus_group(@engine.focus_group_roving_h)
    .children(
      items.map(item => {
        tab_view(item, item.key == selected, theme, disabled || item.disabled)
      }),
    )
  let list = if disabled { list.disabled() } else { list }
  @element.div()
  .key(key)
  .col()
  .gap(gap)
  .children([
    @element.div().col().flex_shrink(0.0).children([list, divider(theme)]),
    @element.div()
    .key(tabs_part_key(key, 0x54414250414E454CUL))
    .ax(role=TabPanel, label=panel_label, owner_key=owner)
    .col()
    // Auto width so the default Stretch fills the Tabs root; a Pct width collapses to 0 when
    // the root itself is Auto-width.
    .flex_grow(1.0)
    .child(panel),
  ])
}

///|
/// Controlled non-editable Select requires NBAX v3 (Phase 5.1B3, `docs/phase5-spec.md` §5).
/// The app owns `SelectModel`, the selected key and the options; `select_update` reports
/// `Picked(key)` and the app stores it. Focus stays on the trigger while the list is open:
/// the list is a non-modal overlay that neither autofocuses nor restores focus.
/// Long lists show a window of at most `visible_rows` options; the window follows the active
/// option and ▲/▼ page buttons outside the ListBox move it by one page.

///|
/// One choice of a Select. `key` must be unique within the options.
#derive(Eq, Debug)
pub(all) struct SelectOption {
  key : UInt64
  label : String
  disabled : Bool
}

///|
pub fn SelectOption::new(
  key : UInt64,
  label : String,
  disabled~ : Bool = false,
) -> SelectOption {
  { key, label, disabled, }
}

///|
/// `active` indexes the options (-1 = none); `top` is the first visible option.
#derive(Eq, Debug)
pub(all) struct SelectModel {
  open : Bool
  active : Int32
  top : Int32
}

///|
pub fn SelectModel::closed() -> SelectModel {
  { open: false, active: -1, top: 0, }
}

///|
/// `Open` is idempotent (AX Expand); `Close` is idempotent (AX Collapse, Esc, focus traversal).
/// `Confirm` (Enter/Space), `Step(delta)` (arrows) and `Edge(last)` (Home/End) open a closed
/// list without committing. `Page(pages)` (▲/▼) scrolls an open list by whole pages without
/// committing. `Pick(key)` commits an enabled option.
#derive(Eq, Debug)
pub(all) enum SelectEvent {
  Open
  Close
  Confirm
  Step(Int32)
  Edge(Bool)
  Page(Int32)
  Pick(UInt64)
  Dismiss(@element.DismissReason)
}

///|
#derive(Eq, Debug)
pub(all) enum SelectOutcome {
  Idle
  Picked(UInt64)
  Closed
}

///|
fn select_rows(visible_rows : Int32) -> Int32 {
  if visible_rows < 1 {
    1
  } else {
    visible_rows
  }
}

///|
fn select_enabled(options : Array[SelectOption], i : Int32) -> Bool {
  i >= 0 && i < options.length() && !options[i].disabled
}

///|
fn select_edge(options : Array[SelectOption], last : Bool) -> Int32 {
  let n = options.length()
  for k = 0; k < n; k = k + 1 {
    let i = if last { n - 1 - k } else { k }
    if !options[i].disabled {
      return i
    }
  }
  -1
}

///|
/// First enabled option in `[lo, hi)` scanning forward, or backward when `backward`; -1 if none.
fn select_scan(
  options : Array[SelectOption],
  lo : Int32,
  hi : Int32,
  backward : Bool,
) -> Int32 {
  let lo = if lo < 0 { 0 } else { lo }
  let hi = if hi > options.length() { options.length() } else { hi }
  for k = 0; k < hi - lo; k = k + 1 {
    let i = if backward { hi - 1 - k } else { lo + k }
    if !options[i].disabled {
      return i
    }
  }
  -1
}

///|
/// Moves by `delta` and lands on the farthest enabled option not past the target,
/// else the nearest enabled option beyond it, else stays.
/// Without an active option, starts from the visible window `[top, top + rows)`:
/// forward picks the first enabled option at or after `top`, backward the last one at or
/// before the window's end, each falling back to the other direction.
fn select_step(
  options : Array[SelectOption],
  from : Int32,
  delta : Int32,
  top : Int32,
  rows : Int32,
) -> Int32 {
  let n = options.length()
  if from < 0 || from >= n {
    if delta < 0 {
      let a = select_scan(options, 0, top + rows, true)
      return if a >= 0 { a } else { select_scan(options, top + rows, n, false) }
    }
    let a = select_scan(options, top, n, false)
    return if a >= 0 { a } else { select_scan(options, 0, top, true) }
  }
  if delta == 0 {
    return from
  }
  let dir = if delta > 0 { 1 } else { -1 }
  let mut target = from + delta
  if target < 0 {
    target = 0
  } else if target >= n {
    target = n - 1
  }
  let mut i = target
  while i != from {
    if !options[i].disabled {
      return i
    }
    i = i - dir
  }
  let mut j = target + dir
  while j >= 0 && j < n {
    if !options[j].disabled {
      return j
    }
    j = j + dir
  }
  from
}

///|
fn select_opened(
  options : Array[SelectOption],
  selected : UInt64,
  active : Int32,
  rows : Int32,
) -> SelectModel {
  let active = if active >= 0 {
    active
  } else {
    let mut a = -1
    for i, opt in options {
      if opt.key == selected && !opt.disabled {
        a = i
        break
      }
    }
    if a >= 0 {
      a
    } else {
      select_edge(options, false)
    }
  }
  // The initial window starts at the active option.
  let top = @headless.select_window_top(
    if active >= 0 {
      active
    } else {
      0
    },
    active,
    options.length(),
    rows,
  )
  { open: true, active, top, }
}

///|
/// Pure transition. `selected` seeds the active option on open; `visible_rows` must match the view.
/// Options may change between frames: a stale or disabled `active` counts as none.
/// `Page` moves the window by whole pages (the last page is clamped to end at the last option),
/// keeps `active` if still visible, otherwise moves it to the first (forward) or last (backward)
/// enabled option of the new page, or to none when the page is all disabled. With no active
/// option, `Confirm` on an open list does nothing.
pub fn select_update(
  model : SelectModel,
  event : SelectEvent,
  options : Array[SelectOption],
  selected : UInt64,
  visible_rows~ : Int32 = 8,
) -> (SelectModel, SelectOutcome) {
  let rows = select_rows(visible_rows)
  let n = options.length()
  let cur = if select_enabled(options, model.active) {
    model.active
  } else {
    -1
  }
  // The window the view currently shows.
  let top = @headless.select_window_top(model.top, cur, n, rows)
  let move_to = fn(active : Int32) -> (SelectModel, SelectOutcome) {
    (
      {
        open: true,
        active,
        top: @headless.select_window_top(top, active, n, rows),
      },
      Idle,
    )
  }
  match event {
    Open =>
      if model.open {
        (model, Idle)
      } else {
        (select_opened(options, selected, -1, rows), Idle)
      }
    Close | Dismiss(_) =>
      if model.open {
        (SelectModel::closed(), Closed)
      } else {
        (model, Idle)
      }
    Confirm =>
      if !model.open {
        (select_opened(options, selected, -1, rows), Idle)
      } else if cur >= 0 {
        (SelectModel::closed(), Picked(options[cur].key))
      } else {
        (model, Idle)
      }
    Step(delta) =>
      if !model.open {
        (select_opened(options, selected, -1, rows), Idle)
      } else {
        move_to(select_step(options, cur, delta, top, rows))
      }
    Page(pages) =>
      if !model.open || pages == 0 {
        (model, Idle)
      } else {
        let new_top = @headless.select_window_top(
          top + pages * rows,
          -1,
          n,
          rows,
        )
        let active = if cur >= new_top && cur < new_top + rows {
          cur
        } else {
          select_scan(options, new_top, new_top + rows, pages < 0)
        }
        ({ open: true, active, top: new_top, }, Idle)
      }
    Edge(last) => {
      let target = select_edge(options, last)
      if !model.open {
        (select_opened(options, selected, target, rows), Idle)
      } else {
        move_to(target)
      }
    }
    Pick(key) => {
      for opt in options {
        if opt.key == key {
          if opt.disabled {
            break
          }
          return (SelectModel::closed(), Picked(key))
        }
      }
      (model, Idle)
    }
  }
}

///|
let select_page_btn_h_pt : Float = 20.0

///|
fn[Msg] select_page_skin(
  previous : Bool,
  enabled : Bool,
  theme : Theme,
) -> @element.Element[Msg] {
  let el = @element.div()
    .row()
    .h_pt(select_page_btn_h_pt)
    .flex_shrink(0.0)
    .align_items(Center)
    .justify_content(Center)
    .radius(4.0)
    .child(
      @element.text(
        if previous {
          "▴"
        } else {
          "▾"
        },
        size_pt=theme.label_size_pt,
        color=if enabled { theme.text_muted } else { theme.text_disabled },
        wrap=false,
      ).ax_hidden(),
    )
  if enabled {
    el.active_bg(theme.bg_active).hover_bg(theme.bg_hover)
  } else {
    el
  }
}

///|
fn[Msg] select_option_skin(
  opt : @headless.SelectItem,
  selected : Bool,
  active : Bool,
  theme : Theme,
) -> @element.Element[Msg] {
  let fg = if opt.disabled { theme.text_disabled } else { theme.text_primary }
  let kids : Array[@element.Element[Msg]] = [
    @element.text(opt.label, size_pt=theme.font_size_pt, color=fg, wrap=false)
    .flex_grow(1.0)
    .flex_shrink(1.0)
    .overflow(Clip)
    .ax_hidden(),
  ]
  if selected {
    kids.push(
      @element.text(
        "✓",
        size_pt=theme.font_size_pt,
        color=if opt.disabled { theme.text_disabled } else { theme.accent },
        wrap=false,
      )
      .flex_shrink(0.0)
      .ax_hidden(),
    )
  }
  let el = @element.div()
    .row()
    .h_pt(Float::from_double(theme.row_h_pt))
    .flex_shrink(0.0)
    .padding_xy(theme.padding_pt, 0.0)
    .gap(theme.padding_pt)
    .align_items(Center)
    .radius(4.0)
    .children(kids)
  if opt.disabled {
    return el
  }
  let el = if active { el.bg(theme.bg_active) } else { el }
  el.hover_bg(theme.bg_hover)
}

///|
fn[Msg] select_trigger_skin(
  value : String,
  open : Bool,
  disabled : Bool,
  placeholder : String,
  width_pt : Float,
  theme : Theme,
) -> @element.Element[Msg] {
  let (shown, shown_fg) = if value.length() > 0 {
    (value, if disabled { theme.text_disabled } else { theme.text_primary })
  } else {
    (placeholder, if disabled { theme.text_disabled } else { theme.text_muted })
  }
  let trigger = @element.div()
    .row()
    .w_pt(width_pt)
    .h_pt(control_row_height(theme))
    .flex_shrink(0.0)
    .padding_xy(theme.padding_pt * 1.5, 0.0)
    .gap(theme.padding_pt)
    .align_items(Center)
    .radius(theme.radius_pt)
    .bg(theme.bg_input)
    .border(1.0, theme.border)
    .children([
      @element.text(
        shown,
        size_pt=theme.font_size_pt,
        color=shown_fg,
        wrap=false,
      )
      .flex_grow(1.0)
      .flex_shrink(1.0)
      .overflow(Clip)
      .ax_hidden(),
      @element.text(
        if open {
          "▴"
        } else {
          "▾"
        },
        size_pt=theme.label_size_pt,
        color=if disabled { theme.text_disabled } else { theme.text_muted },
        wrap=false,
      )
      .flex_shrink(0.0)
      .ax_hidden(),
    ])
  if disabled {
    return trigger
  }
  trigger
  .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
  // State patches resolve first-match per property, so Active must precede Hover.
  .active_bg(theme.bg_active)
  .hover_bg(theme.bg_hover)
}

///|
/// Controlled Select. Returns the trigger for the layout and, while open and enabled, the list
/// overlay for `element::layer_stack`. `label` is the AX name; the AX value is the selected
/// option's label. `placeholder` is drawn when no option matches `selected`.
///
/// - Trigger: pointer click / AX Press emit `Open` or `Close` from the live `model.open`.
///   Enter/Space emit `Confirm`, Up/Down `Step(∓1)`, Home/End `Edge`; Esc emits `Close` and is
///   bound only while open.
/// - List: option click emits `Pick(key)`; ▲/▼ emit `Page(∓1)`. A click on the list's
///   padding emits `Open` (a no-op while open) so it never falls through.
/// - `disabled=true`: the trigger is not focusable or clickable and no overlay is returned.
pub fn[Msg] select_view(
  model : SelectModel,
  lift : (SelectEvent) -> Msg,
  label : String,
  options : Array[SelectOption],
  selected : UInt64,
  theme : Theme,
  key : UInt64,
  placeholder~ : String = "",
  disabled~ : Bool = false,
  visible_rows~ : Int32 = 8,
  width_pt~ : Float = 200.0,
) -> (@element.Element[Msg], @element.OverlayEntry[Msg]?) {
  @headless.select_view(
    label,
    key,
    options.map(opt => {
      @headless.SelectItem::new(opt.key, opt.label, disabled=opt.disabled)
    }),
    selected,
    model.open,
    model.active,
    model.top,
    action => {
      lift(
        match action {
          Open => Open
          Close => Close
          Confirm => Confirm
          Step(delta) => Step(delta)
          Edge(last) => Edge(last)
          Page(pages) => Page(pages)
          Pick(key) => Pick(key)
          Dismiss(reason) => Dismiss(reason)
        },
      )
    },
    (value, open, disabled) => {
      select_trigger_skin(value, open, disabled, placeholder, width_pt, theme)
    },
    (opt, selected, active) => select_option_skin(opt, selected, active, theme),
    (previous, enabled) => select_page_skin(previous, enabled, theme),
    () => {
      @element.div()
      .w_pt(width_pt)
      .padding(4.0)
      .radius(theme.radius_pt)
      .bg(theme.bg_elevated)
      .border(1.0, theme.border)
      .shadow(@nb.Color::rgba(0, 0, 0, 72), 12.0, offset_y_pt=4.0)
    },
    disabled~,
    visible_rows~,
  )
}

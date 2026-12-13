///|
pub struct State {
  priv dark : Bool
  priv choices : Bool
  priv alerts : Bool
  priv email : Bool
  priv desktop : Bool
  priv delivery : UInt64
  priv compact : Bool
  priv visible_rows : Int32
  priv count : Int32
  priv input : @base.TextInputModel
  priv submitted : String
  priv menu : @base.MenuModel
  priv list : @base.VirtualListModel
  priv reversed : Bool
  priv list_disabled : Bool
}

///|
pub enum Msg {
  ToggleTheme
  TogglePage
  ToggleAlerts
  ToggleEmail
  ToggleDesktop
  SetDelivery(UInt64)
  Add
  Reset
  Input(@base.TextInputEvent)
  Menu(@base.MenuEvent)
  Palette(@base.VirtualListEvent)
  Resize(Bool, Int32)
}

///|
let breakpoint : Float = 760.0

///|
let sort_key : UInt64 = @element.hash_key_str("gallery-sort")

///|
priv struct Sizes {
  edge : Float
  heading : Float
  gap : Float
  buttons : Float
  fields : Float
  list_frame : Float
  row : Float
}

///|
let stacked : Sizes = {
  edge: 12.0,
  heading: 44.0,
  gap: 12.0,
  buttons: 130.0,
  fields: 148.0,
  list_frame: 114.0,
  row: 34.0,
}

///|
let wide : Sizes = {
  edge: 36.0,
  heading: 58.0,
  gap: 28.0,
  buttons: 166.0,
  fields: 256.0,
  list_frame: 160.0,
  row: 40.0,
}

///|
/// Keyboard navigation scrolls the list itself. Keep its viewport inside the page.
fn visible_rows(compact : Bool, height : Float) -> Int32 {
  let s = if compact { stacked } else { wide }
  let above = if compact { s.buttons + s.fields + 2.0 * s.gap } else { 0.0 }
  let room = height - 2.0 * s.edge - s.heading - s.gap - above - s.list_frame
  (room / s.row).to_int().clamp(min=1, max=7)
}

///|
pub fn initial_state(width~ : Float = 960.0, height~ : Float = 720.0) -> State {
  let compact = width < breakpoint
  {
    dark: false,
    choices: false,
    alerts: true,
    email: true,
    desktop: false,
    delivery: 23UL,
    compact,
    visible_rows: visible_rows(compact, height),
    count: 0,
    input: @base.TextInputModel::new(text="Ada"),
    submitted: "",
    menu: @base.MenuModel::closed(),
    list: @base.VirtualListModel::new(active=0, selected=0),
    reversed: false,
    list_disabled: false,
  }
}

///|
fn dimensions(w : Int32, h : Int32, scale : Float) -> (Bool, Int32) {
  let ratio = if scale > 0.0 { scale } else { 1.0 }
  let compact = Float::from_int(w) < breakpoint * ratio
  (compact, visible_rows(compact, Float::from_int(h) / ratio))
}

///|
/// The Web driver observes dimensions every frame. Dispatch only on layout changes.
pub fn resize(
  state : State,
  width_px : Int32,
  height_px : Int32,
  scale : Float,
) -> Msg? {
  let (compact, rows) = dimensions(width_px, height_px, scale)
  if state.compact == compact && state.visible_rows == rows {
    None
  } else {
    Some(Resize(compact, rows))
  }
}

///|
fn on_host(signal : @engine.HostSignal) -> Msg? {
  match signal {
    ViewportChanged(w, h, scale) => {
      let (compact, rows) = dimensions(w, h, scale)
      Some(Resize(compact, rows))
    }
    _ => None
  }
}

///|
fn sort_items(disabled : Bool) -> Array[@base.MenuItem] {
  [
    @base.menu_action(1UL, "Palette order", 1U),
    @base.menu_action(2UL, "Most used", 2U, disabled=true),
    @base.menu_action(3UL, "Reverse order", 3U),
    @base.menu_action(
      4UL,
      if disabled {
        "Enable list"
      } else {
        "Disable list"
      },
      4U,
    ),
  ]
}

///|
let colors : FixedArray[(String, Int32)] = [
  ("Iris", 0x6455D9),
  ("Ocean", 0x236BD5),
  ("Lagoon", 0x13779A),
  ("Pine", 0x157C69),
  ("Clover", 0x377D42),
  ("Ochre", 0x9D6414),
  ("Tangerine", 0xB6511E),
  ("Coral", 0xC2434F),
  ("Rose", 0xC53972),
  ("Orchid", 0xAB40A6),
  ("Plum", 0x8D46B9),
  ("Amethyst", 0x8049D1),
  ("Dusk", 0x5453AE),
  ("Cobalt", 0x3552B9),
  ("Harbor", 0x366B90),
  ("Spruce", 0x226D68),
  ("Moss", 0x57732B),
  ("Olive", 0x78712B),
  ("Copper", 0x9D572C),
  ("Brick", 0xB3453C),
  ("Wine", 0xA03C58),
  ("Mulberry", 0x893F77),
  ("Graphite", 0x55576A),
  ("Slate", 0x475B76),
]

///|
fn swatch(row : Int32, reversed : Bool) -> (String, @nb.Color, String) {
  let (name, rgb) = colors[if reversed {
      colors.length() - 1 - row
    } else {
      row
    }]
  let color = @nb.Color::rgb(rgb >> 16, (rgb >> 8) & 255, rgb & 255)
  (name, color, "#" + rgb.to_string(radix=16).to_upper())
}

///|
fn update(state : State, msg : Msg) -> State {
  match msg {
    ToggleTheme => { ..state, dark: !state.dark, }
    TogglePage =>
      {
        ..state,
        choices: !state.choices,
        menu: @base.MenuModel::closed(),
        // The remounted palette starts at scroll offset zero. Keep the color only.
        list: @base.VirtualListModel::new(
          active=0,
          selected=state.list.selected,
        ),
      }
    ToggleAlerts => { ..state, alerts: !state.alerts, }
    ToggleEmail => { ..state, email: !state.email, }
    ToggleDesktop => { ..state, desktop: !state.desktop, }
    SetDelivery(delivery) => { ..state, delivery, }
    Add => { ..state, count: state.count + 1, }
    Reset => { ..state, count: 0, }
    Resize(compact, visible_rows) => { ..state, compact, visible_rows, }
    Input(ev) => {
      let (input, outcome) = @base.text_input_update(state.input, ev)
      let submitted = match outcome {
        Submitted(text) => text
        _ => state.submitted
      }
      { ..state, input, submitted, }
    }
    Palette(ev) => {
      let (list, _) = @base.virtual_list_update(state.list, ev, colors.length())
      { ..state, list, }
    }
    Menu(ev) => {
      let (menu, outcome) = @base.menu_update(state.menu, ev, _ => {
        sort_items(state.list_disabled)
      })
      if outcome is Picked(4U) {
        { ..state, menu, list_disabled: !state.list_disabled, }
      } else if outcome is Picked(cmd) && (cmd == 3U) != state.reversed {
        // Selection follows the color. Navigation restarts at the new first row.
        let selected = colors.length() - 1 - state.list.selected
        let list = @base.VirtualListModel::new(active=0, selected~)
        { ..state, menu, reversed: !state.reversed, list, }
      } else {
        { ..state, menu, }
      }
    }
  }
}

///|
fn label(
  text : String,
  size : Float,
  color : @nb.Color,
) -> @element.Element[Msg] {
  @element.text(text, size_pt=size, color~, wrap=false).overflow(Clip)
}

///|
fn card(
  content : Array[@element.Element[Msg]],
  t : @base.Theme,
  compact : Bool,
  height : Float,
) -> @element.Element[Msg] {
  @base.column(content, gap=if compact { 8.0 } else { 14.0 })
  .h_pt(height)
  .justify_content(SpaceBetween)
  .padding(if compact { 12.0 } else { 20.0 })
  .border(1.0, t.border)
  .bg(t.bg_elevated)
  .radius(16.0)
  .flex_shrink(0.0)
}

///|
fn buttons(
  state : State,
  t : @base.Theme,
  sizes : Sizes,
) -> @element.Element[Msg] {
  let count = "Count: \{state.count}"
  card(
    [
      @base.row([
        label("Buttons", 20.0, t.text_primary),
        @base.spacer(),
        @element.div()
        .padding(6.0)
        .radius(7.0)
        .bg(t.bg_selected)
        .child(
          label(count, 13.0, t.text_primary).ax(role=StaticText, label=count),
        ),
      ]).align_items(Center),
      @base.row(
        [
          @base.button("Add one", Add, t, 2UL, primary=true).flex_grow(1.0),
          @base.button("Reset", Reset, t, 3UL, disabled=state.count == 0).flex_grow(
            1.0,
          ),
          @base.button("Disabled", Add, t, 4UL, disabled=true).flex_grow(1.0),
        ],
        gap=10.0,
      ),
      label("Add one to enable Reset.", 13.0, t.text_muted),
    ],
    t,
    state.compact,
    sizes.buttons,
  )
}

///|
fn fields(
  state : State,
  t : @base.Theme,
  sizes : Sizes,
) -> @element.Element[Msg] {
  let previous = @base.TextInputModel::new(text=state.submitted)
  let input = @base.text_input_view(
    state.input,
    ev => Input(ev),
    t,
    5UL,
    label="Display name",
    input_h_pt=36.0,
  )
  let output = @base.text_input_view(
    previous,
    ev => Input(ev),
    t,
    6UL,
    label="Last submitted",
    input_h_pt=36.0,
    disabled=true,
  )
  let pair = if state.compact {
    @base.row([input.w(Pct(50.0)), output.w(Pct(50.0))], gap=12.0)
  } else {
    @base.column([input.w(Pct(100.0)), output.w(Pct(100.0))], gap=18.0)
  }
  card(
    [
      label("Text input", 20.0, t.text_primary),
      pair.w(Pct(100.0)),
      label("Press Enter to submit the name.", 13.0, t.text_muted),
    ],
    t,
    state.compact,
    sizes.fields,
  )
}

///|
fn color_list(
  state : State,
  t : @base.Theme,
  sizes : Sizes,
) -> @element.Element[Msg] {
  let (current, accent, _) = swatch(state.list.selected, state.reversed)
  let status = "Current: " + current
  let list_h = t.row_h_pt * state.visible_rows.to_double()
  let list = @base.virtual_list_view(
      state.list,
      ev => Palette(ev),
      t,
      if state.reversed {
        9UL
      } else {
        8UL
      },
      colors.length(),
      list_h,
      fn(row, active, selected) {
        let (name, color, hex) = swatch(row, state.reversed)
        @base.row(
          [
            @element.div().w_pt(36.0).h_pt(22.0).radius(6.0).bg(color),
            label(name, 14.0, t.text_primary),
            @base.spacer(),
            label(
              if selected {
                "✓  " + hex
              } else {
                hex
              },
              13.0,
              if active {
                t.text_primary
              } else {
                t.text_muted
              },
            ),
          ],
          gap=12.0,
        )
        .align_items(Center)
        .padding(8.0)
        .radius(8.0)
        .bg(if active { t.bg_selected } else { t.bg_elevated })
        .hover_bg(if active { t.bg_selected } else { t.bg_hover })
        .ax(role=Row, label=name)
        .disabled(enabled=state.list_disabled)
      },
    )
    .w(Pct(100.0))
    .ax(role=List, label="Accent colors")
    .disabled(enabled=state.list_disabled)
    .opacity(if state.list_disabled { 0.52 } else { 1.0 })
  card(
    [
      @base.row([
        label("Accent colors", 20.0, t.text_primary),
        @base.spacer(),
        @base.button("Sort", Menu(Open(100UL)), t, sort_key).w_pt(74.0),
      ]).align_items(Center),
      @base.divider(t).key_str("palette-divider"),
      list,
      @base.divider(t),
      @base.row(
        [
          @element.div().w_pt(12.0).h_pt(12.0).radius(6.0).bg(accent),
          label(status, 14.0, t.text_primary).ax(role=StaticText, label=status),
          @base.spacer(),
          label(
            if state.list_disabled {
              "List disabled"
            } else {
              "\{colors.length()} swatches"
            },
            13.0,
            t.text_muted,
          ),
        ],
        gap=8.0,
      ).align_items(Center),
    ],
    t,
    state.compact,
    Float::from_double(list_h) + sizes.list_frame,
  )
}

///|
fn choice_panels(
  state : State,
  t : @base.Theme,
) -> (@element.Element[Msg], @element.Element[Msg]) {
  let disabled = !state.alerts
  let channels = card(
    [
      label("Notifications", 20.0, t.text_primary),
      @base.toggle_switch("Enable alerts", state.alerts, ToggleAlerts, t, 11UL),
      @base.divider(t),
      @base.column(
        [
          @base.checkbox(
            "Email alerts",
            state.email,
            ToggleEmail,
            t,
            12UL,
            disabled~,
          ),
          @base.checkbox(
            "Desktop alerts",
            state.desktop,
            ToggleDesktop,
            t,
            13UL,
            disabled~,
          ),
          @base.toggle_switch(
            "Sound",
            false,
            ToggleAlerts,
            t,
            14UL,
            disabled=true,
          ),
        ],
        gap=if state.compact { 2.0 } else { 8.0 },
      ),
    ],
    t,
    state.compact,
    if state.compact {
      218.0
    } else {
      326.0
    },
  )
  let summary = if disabled {
    "Alerts paused"
  } else if !state.email && !state.desktop {
    "Choose a notification channel"
  } else {
    let frequency = if state.delivery == 21UL { "Instant" } else { "Daily" }
    let channel = if state.email && state.desktop {
      "Email and desktop"
    } else if state.email {
      "Email"
    } else {
      "Desktop"
    }
    frequency + " · " + channel
  }
  let delivery = card(
    [
      label("Delivery", 20.0, t.text_primary).ax_hidden(),
      @base.radio_group(
        "Delivery",
        [
          @base.RadioOption::new(21UL, "Instant", SetDelivery(21UL)),
          @base.RadioOption::new(
            22UL,
            "Hourly",
            SetDelivery(22UL),
            disabled=true,
          ),
          @base.RadioOption::new(23UL, "Daily", SetDelivery(23UL)),
        ],
        state.delivery,
        t,
        20UL,
        disabled~,
      ),
      @base.divider(t),
      @base.row(
        [
          @element.div()
          .w_pt(10.0)
          .h_pt(10.0)
          .radius(5.0)
          .bg(
            if disabled || (!state.email && !state.desktop) {
              t.text_disabled
            } else {
              t.accent
            },
          ),
          label(summary, 14.0, t.text_primary),
        ],
        gap=8.0,
      ).align_items(Center),
    ],
    t,
    state.compact,
    if state.compact {
      202.0
    } else {
      326.0
    },
  )
  (channels, delivery)
}

///|
fn heading(state : State, t : @base.Theme) -> @element.Element[Msg] {
  let mark = @base.row(
      [(16.0 : Float), 30.0, 22.0].map(fn(h) {
        @element.div().w_pt(7.0).h_pt(h).radius(3.5).bg(t.accent)
      }),
      gap=3.0,
    )
    .align_items(Center)
    .ax_hidden()
  let size : Float = if state.compact { 19.0 } else { 30.0 }
  @base.row(
    [
      mark,
      @base.column(
        [
          label("NATIVEBIT", 12.0, t.text_muted),
          label(
            if state.compact {
              "Gallery"
            } else {
              "Component gallery"
            },
            size,
            t.text_primary,
          ),
        ],
        gap=4.0,
      ),
      @base.spacer(),
      @base.button(
        if state.dark {
          "Light theme"
        } else {
          "Dark theme"
        },
        ToggleTheme,
        t,
        1UL,
      ),
      @base.button(
        if state.choices {
          "Basics"
        } else {
          "Choices"
        },
        TogglePage,
        t,
        10UL,
        primary=true,
      ).w_pt(86.0),
    ],
    gap=if state.compact { 8.0 } else { 16.0 },
  )
  .align_items(Center)
  .flex_shrink(0.0)
}

///|
fn hint(
  key : String,
  action : String,
  t : @base.Theme,
) -> @element.Element[Msg] {
  @base.row(
    [
      @element.div()
      .padding(5.0)
      .bg(t.bg_elevated)
      .border(1.0, t.border)
      .radius(5.0)
      .child(label(key, 12.0, t.text_primary)),
      label(action, 13.0, t.text_muted),
    ],
    gap=7.0,
  ).align_items(Center)
}

///|
fn view(state : State) -> @element.Element[Msg] {
  let (_, color, _) = swatch(state.list.selected, state.reversed)
  // Primary buttons use the surface color for text. Lighten the fill for dark surfaces.
  let accent = if state.dark {
    let tint = fn(channel : Int32) { (2 * channel + 255) / 3 }
    @nb.Color::rgb(tint(color.r()), tint(color.g()), tint(color.b()))
  } else {
    color
  }
  let defaults = if state.dark {
    @base.Theme::dark()
  } else {
    @base.Theme::light()
  }
  let sizes = if state.compact { stacked } else { wide }
  let t : @base.Theme = {
    ..defaults,
    accent,
    focus_ring: accent,
    bg_selected: if state.dark {
      defaults.bg_active
    } else {
      @nb.Color::rgb(235, 238, 249)
    },
    border: if state.dark {
      defaults.border
    } else {
      @nb.Color::rgb(221, 225, 236)
    },
    bg_surface: if state.dark {
      defaults.bg_surface
    } else {
      @nb.Color::rgb(245, 246, 250)
    },
    row_h_pt: sizes.row.to_double(),
  }
  let gap : Float = if state.compact { sizes.gap } else { 18.0 }
  let (left, right) = if state.choices {
    choice_panels(state, t)
  } else {
    (
      @base.column([buttons(state, t, sizes), fields(state, t, sizes)], gap~),
      color_list(state, t, sizes),
    )
  }
  let panels = if state.compact {
    @base.column([left.w(Pct(100.0)), right.w(Pct(100.0))], gap~)
  } else {
    @base.row([left.w(Pct(50.0)), right.w(Pct(50.0))], gap=20.0)
  }
  let keys = if state.choices {
    [
      hint("Tab", "Move focus", t),
      hint("Space", "Toggle", t),
      hint("↑ ↓", "Select", t),
      hint("Home / End", "First / last", t),
    ]
  } else {
    [
      hint("Tab", "Move focus", t),
      hint("Space / Enter", "Activate", t),
      hint("↑ ↓", "Navigate", t),
      hint("Esc", "Close menu", t),
    ]
  }
  let shortcuts = if state.compact {
    @base.column(
      [
        @base.row([keys[0], @base.spacer(), keys[1]]),
        @base.row([keys[2], @base.spacer(), keys[3]]),
      ],
      gap=10.0,
    )
  } else {
    @base.row(keys, gap=26.0).align_items(Center)
  }
  let page = @base.column(
      [
        heading(state, t).h_pt(sizes.heading),
        panels.w(Pct(100.0)).flex_shrink(0.0),
        shortcuts.flex_shrink(0.0),
      ],
      gap=sizes.gap,
    )
    .w(Pct(100.0))
    .h(Pct(100.0))
    .padding(sizes.edge)
    .bg(t.bg_surface)
    .overflow(Clip)
  let menu = @base.menu_view(
    state.menu,
    ev => Menu(ev),
    t,
    sort_key,
    _ => sort_items(state.list_disabled),
    root_placement=BottomEnd,
    width_pt=188.0,
  )
  @element.layer_stack(@base.focus_scope(page), menu)
}

///|
pub fn gallery_app() -> @element.App[State, Msg] {
  { update, view, on_host, }
}

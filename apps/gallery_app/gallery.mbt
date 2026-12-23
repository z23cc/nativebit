///|
pub let contract_version : String = "signal-gallery@1"

///|
pub let basics : UInt64 = 101UL

///|
pub let choices : UInt64 = 102UL

///|
pub let history : UInt64 = 103UL

///|
pub let schedule : UInt64 = 104UL

///|
pub let layers : UInt64 = 105UL

///|
pub let key_theme : UInt64 = 1UL

///|
pub let key_add : UInt64 = 2UL

///|
pub let key_reset : UInt64 = 3UL

///|
pub let key_disabled : UInt64 = 4UL

///|
pub let key_name : UInt64 = 5UL

///|
pub let key_last : UInt64 = 6UL

///|
pub let key_sort : UInt64 = 7UL

///|
/// The accent list in palette order; reversed, it is mounted again under `key_list_reversed`.
pub let key_list : UInt64 = 8UL

///|
pub let key_list_reversed : UInt64 = 9UL

///|
pub let key_review : UInt64 = 51UL

///|
pub let key_show_toast : UInt64 = 52UL

///|
pub let key_dismiss_toast : UInt64 = 53UL

///|
pub let key_dialog_cancel : UInt64 = 54UL

///|
pub let key_dialog_save : UInt64 = 55UL

///|
pub let key_dialog : UInt64 = 56UL

///|
pub let key_tooltip : UInt64 = 57UL

///|
/// The Sort menu's id.
pub let sort_menu : UInt64 = 100UL

///|
pub let key_tabs : UInt64 = 10UL

///|
pub let key_alerts : UInt64 = 11UL

///|
pub let key_email : UInt64 = 12UL

///|
pub let key_desktop : UInt64 = 13UL

///|
pub let key_sound : UInt64 = 14UL

///|
pub let key_delivery : UInt64 = 20UL

///|
pub let key_zone : UInt64 = 30UL

///|
pub let key_language : UInt64 = 40UL

///|
let breakpoint : Float = 760.0

///|
let zones : Array[@widgets.SelectOption] = [
  @widgets.SelectOption::new(31UL, "London"),
  @widgets.SelectOption::new(32UL, "Paris", disabled=true),
  @widgets.SelectOption::new(33UL, "Tokyo"),
  @widgets.SelectOption::new(34UL, "Sydney"),
]

///|
pub let colors : Array[(String, Int32)] = [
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
  gap: 10.0,
  buttons: 130.0,
  fields: 148.0,
  list_frame: 114.0,
  row: 36.0,
}

///|
let short_stack : Sizes = {
  ..stacked,
  edge: 8.0,
  heading: 36.0,
  gap: 6.0,
  buttons: 98.0,
  fields: 118.0,
}

///|
let wide : Sizes = {
  edge: 36.0,
  heading: 58.0,
  gap: 28.0,
  buttons: 166.0,
  fields: 256.0,
  list_frame: 160.0,
  row: 36.0,
}

///|
/// The layout the window size asks for; a change rebuilds the page, a theme change never does.
#derive(Eq, Debug)
pub(all) struct Mode {
  compact : Bool
  short : Bool
  visible_rows : Int32
}

///|
/// Keyboard navigation scrolls the list itself. Keep its viewport inside the page.
fn available_rows(s : Sizes, compact : Bool, height : Float) -> Int32 {
  let above = if compact { s.buttons + s.fields + 2.0 * s.gap } else { 0.0 }
  let tabs = s.row + 1.0 + s.gap
  let room = height -
    tabs -
    2.0 * s.edge -
    s.heading -
    s.gap -
    above -
    s.list_frame
  (room / s.row).to_int()
}

///|
pub fn layout_for(width : Float, height : Float) -> Mode {
  let compact = width < breakpoint
  let rows = available_rows(
    if compact {
      stacked
    } else {
      wide
    },
    compact,
    height,
  )
  // Drop secondary copy before the last focusable row would be clipped.
  if compact && rows < 1 {
    {
      compact: true,
      short: true,
      visible_rows: available_rows(short_stack, true, height).clamp(
        min=1,
        max=7,
      ),
    }
  } else {
    { compact, short: false, visible_rows: rows.clamp(min=1, max=7), }
  }
}

///|
fn sizes_of(mode : Mode) -> Sizes {
  if mode.short {
    short_stack
  } else if mode.compact {
    stacked
  } else {
    wide
  }
}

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
/// The Elm Gallery's palette: the chosen swatch is the accent, lightened on dark surfaces.
fn gallery_palette(dark : Bool, color : @nb.Color) -> @widgets.Palette {
  let defaults = if dark {
    @widgets.Palette::dark()
  } else {
    @widgets.Palette::light()
  }
  let accent = if dark {
    let tint = fn(channel : Int32) { (2 * channel + 255) / 3 }
    @nb.Color::rgb(tint(color.r()), tint(color.g()), tint(color.b()))
  } else {
    color
  }
  {
    ..defaults,
    accent,
    focus_ring: accent,
    bg_selected: if dark {
      defaults.bg_active
    } else {
      @nb.Color::rgb(235, 238, 249)
    },
    border: if dark {
      defaults.border
    } else {
      @nb.Color::rgb(221, 225, 236)
    },
    bg_surface: if dark {
      defaults.bg_surface
    } else {
      @nb.Color::rgb(245, 246, 250)
    },
  }
}

///|
priv struct State {
  ui : @widgets.Ui
  tab_ui : @widgets.Ui
  dark : @signal.Signal[Bool]
  section : @signal.Signal[UInt64]
  mode : @signal.Signal[Mode]
  date : @signal.Signal[@widgets.CalendarDate]
  zone : @signal.Signal[UInt64]
  picker : @signal.Signal[@widgets.SelectModel]
  alerts : @signal.Signal[Bool]
  email : @signal.Signal[Bool]
  desktop : @signal.Signal[Bool]
  delivery : @signal.Signal[UInt64]
  count : @signal.Signal[Int32]
  input : @signal.TextBuffer
  last : @signal.TextBuffer
  active : @signal.Signal[Int32]
  selected : @signal.Signal[Int32]
  menu : @signal.Signal[@widgets.MenuModel]
  reversed : @signal.Signal[Bool]
  list_disabled : @signal.Signal[Bool]
  dialog_open : @signal.Signal[Bool]
  /// The toast's text and key; a new key announces the text again.
  notice : @signal.Signal[String?]
  notice_key : @signal.Signal[UInt64]
}

///|
/// A Signal Gallery on a `RuntimeHost`, the app both desktop hosts run.
pub struct Gallery {
  priv host : @runtime_abi.RuntimeHost
  priv mut state : State?
}

///|
pub fn Gallery::load(
  platform~ : String,
  width~ : Float = 960.0,
  height~ : Float = 720.0,
) -> Gallery raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=width,
      viewport_h=height,
    ),
    // The page's menus, dialog, toast and tooltip stack above the root.
    @runtime_abi.HostConfig::new(contract_version~, platform~, mount_root=(
      d,
      owner,
      key,
      layout,
    ) => d.mount_layered_root_in(owner, key, layout~)),
  )
  let app : Gallery = { host, state: None, }
  let rc = host.load_static(app)
  guard rc == 0 else { fail("gallery: load failed with \{rc}") }
  app
}

///|
pub fn Gallery::host(self : Gallery) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn Gallery::dark(self : Gallery) -> Bool {
  match self.state {
    Some(s) => s.dark.peek()
    None => false
  }
}

///|
pub fn Gallery::section(self : Gallery) -> UInt64 {
  match self.state {
    Some(s) => s.section.peek()
    None => basics
  }
}

///|
pub fn Gallery::count(self : Gallery) -> Int32 {
  match self.state {
    Some(s) => s.count.peek()
    None => 0
  }
}

///|
pub fn Gallery::mode(self : Gallery) -> Mode {
  match self.state {
    Some(s) => s.mode.peek()
    None => { compact: false, short: false, visible_rows: 1, }
  }
}

///|
/// The name field's committed text and the last submitted text.
pub fn Gallery::input_text(self : Gallery) -> String {
  match self.state {
    Some(s) => s.input.text()
    None => ""
  }
}

///|
pub fn Gallery::submitted(self : Gallery) -> String {
  match self.state {
    Some(s) => s.last.text()
    None => ""
  }
}

///|
/// `(active, selected)` of the accent list.
pub fn Gallery::list_rows(self : Gallery) -> (Int32, Int32) {
  match self.state {
    Some(s) => (s.active.peek(), s.selected.peek())
    None => (-1, -1)
  }
}

///|
/// The Sort menu's state.
pub fn Gallery::menu(self : Gallery) -> @widgets.MenuModel {
  match self.state {
    Some(s) => s.menu.peek()
    None => @widgets.MenuModel::closed()
  }
}

///|
/// `(reversed, list disabled)` of the accent list.
pub fn Gallery::sort(self : Gallery) -> (Bool, Bool) {
  match self.state {
    Some(s) => (s.reversed.peek(), s.list_disabled.peek())
    None => (false, false)
  }
}

///|
/// `(dialog open, toast text)` of the Layers page.
pub fn Gallery::layers(self : Gallery) -> (Bool, String?) {
  match self.state {
    Some(s) => (s.dialog_open.peek(), s.notice.peek())
    None => (false, None)
  }
}

///|
pub fn Gallery::zone(self : Gallery) -> UInt64 {
  match self.state {
    Some(s) => s.zone.peek()
    None => 0UL
  }
}

///|
pub fn Gallery::channels(self : Gallery) -> (Bool, Bool, Bool, UInt64) {
  match self.state {
    Some(s) =>
      (s.alerts.peek(), s.email.peek(), s.desktop.peek(), s.delivery.peek())
    None => (false, false, false, 0UL)
  }
}

///|
fn label(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
  size : Float,
  color : (@widgets.Palette) -> @nb.Color,
) -> @signal.NodeHandle {
  s.ui.text(sc, parent, text, size~, color~, layout={
    ..@engine.LayoutStyle::default(),
    overflow: Clip,
  })
}

///|
fn primary_text(p : @widgets.Palette) -> @nb.Color {
  p.text_primary
}

///|
fn muted_text(p : @widgets.Palette) -> @nb.Color {
  p.text_muted
}

///|
fn pick(m : Mode, short : Float, compact : Float, wide : Float) -> Float {
  if m.short {
    short
  } else if m.compact {
    compact
  } else {
    wide
  }
}

///|
fn card_layout(m : Mode, height : Float, grows : Bool) -> @engine.LayoutStyle {
  let pad = pick(m, 9.0, 12.0, 20.0)
  {
    // A card that holds an inline list is a minimum, so the list pushes what follows it down.
    ..(if grows {
      @engine.LayoutStyle::default().with_min_h(Pt(height))
    } else {
      @engine.LayoutStyle::default().with_h(Pt(height))
    }),
    direction: Column,
    gap: pick(m, 4.0, 8.0, 14.0),
    justify_content: SpaceBetween,
    pad_l: pad,
    pad_r: pad,
    pad_t: pad,
    pad_b: pad,
    border_width: 1.0,
    flex_shrink: 0.0,
  }
}

///|
/// A card whose size follows the window mode in place, so nothing inside is rebuilt on a resize.
fn card(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  height : (Mode) -> Float,
  grows~ : Bool = false,
  inline~ : () -> Bool = () => false,
) -> @signal.NodeHandle {
  let c = s.ui.surface(
    sc,
    parent,
    layout=card_layout(s.mode.peek(), height(s.mode.peek()), grows),
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
      border_color: p.border,
      radius: @nb.Corners::all(16.0),
    },
  )
  c.bind_layout(() => {
    let m = s.mode.get()
    if inline() {
      {
        ..card_layout(m, 52.0, false),
        direction: Row,
        align_items: Center,
        pad_t: 6.0,
        pad_b: 6.0,
      }
    } else {
      card_layout(m, height(m), grows)
    }
  })
  c
}

///|
/// Copy that the short layout drops; the branch is mounted and released as the mode changes.
fn when(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  cond : () -> Bool,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
) -> Unit {
  @signal.show_in(sc, parent, cond, bsc => {
    let w = s.ui.new_box(bsc, 0UL)
    build(bsc, w)
    w
  })
}

///|
fn dot(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  size : Float,
  color : (@widgets.Palette) -> @nb.Color,
) -> @signal.NodeHandle {
  s.ui.surface(
    sc,
    parent,
    layout=@engine.LayoutStyle::default().with_w(Pt(size)).with_h(Pt(size)),
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: color(p),
      radius: @nb.Corners::all(size / 2.0),
    },
  )
}

///|
fn buttons_card(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  let c = card(s, sc, parent, m => sizes_of(m).buttons)
  let head = s.ui.row(sc, c)
  head.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
  })
  label(s, sc, head, () => "Buttons", 20.0, primary_text) |> ignore
  s.ui.spacer(sc, head) |> ignore
  let badge = s.ui.surface(
    sc,
    head,
    layout={
      ..@engine.LayoutStyle::default(),
      pad_l: 6.0,
      pad_r: 6.0,
      pad_t: 6.0,
      pad_b: 6.0,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_selected,
      radius: @nb.Corners::all(7.0),
    },
  )
  let count_text = label(
    s,
    sc,
    badge,
    () => "Count: \{s.count.get()}",
    13.0,
    primary_text,
  )
  s.ui.driver.set_ax_role(count_text, Some(StaticText)) |> ignore
  let row = s.ui.row(sc, c, gap=10.0)
  s.ui.button(
    sc,
    row,
    key_add,
    () => "Add one",
    () => s.count.update(n => n + 1),
    primary=true,
    layout=l => { ..l, flex_grow: 1.0, },
  )
  |> ignore
  s.ui.button(
    sc,
    row,
    key_reset,
    () => "Reset",
    () => s.count.set(0),
    enabled=() => s.count.get() != 0,
    layout=l => { ..l, flex_grow: 1.0, },
  )
  |> ignore
  s.ui.button(
    sc,
    row,
    key_disabled,
    () => "Disabled",
    () => s.count.update(n => n + 1),
    enabled=() => false,
    layout=l => { ..l, flex_grow: 1.0, },
  )
  |> ignore
  when(s, sc, c, () => !s.mode.get().short, (bsc, w) => {
    label(s, bsc, w, () => "Add one to enable Reset.", 13.0, muted_text)
    |> ignore
  })
}

///|
fn fields_card(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  let c = card(s, sc, parent, m => sizes_of(m).fields)
  label(s, sc, c, () => "Text input", 20.0, primary_text) |> ignore
  let pair = s.ui.row(sc, c)
  pair.bind_layout(() => {
    let compact = s.mode.get().compact
    {
      ..@engine.LayoutStyle::default(),
      direction: if compact {
        Row
      } else {
        Column
      },
      gap: if compact {
        12.0
      } else {
        18.0
      },
    }
  })
  // Each field sits in a cell that follows the window mode; the field fills its cell and keeps
  // its own label, editor height and padding.
  let cell = (key : UInt64) => {
    let node = s.ui.column(sc, pair, key~)
    node.bind_layout(() => {
      if s.mode.get().compact {
        {
          ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
          direction: Column,
          flex_grow: 1.0,
        }
      } else {
        { ..@engine.LayoutStyle::default().with_w(Auto), direction: Column, }
      }
    })
    node
  }
  let fill = (l : @engine.LayoutStyle) => l.with_w(Pct(100.0))
  let form = @widgets.Form::new(sc, s.ui.driver)
  let name = form.field(s.input, @widgets.required("Enter a name"))
  let input = s.ui.text_input(
    sc,
    cell(0x46495431UL),
    key_name,
    s.input,
    label="Display name",
    input_h=36.0,
    error=() => name.error(),
    on_submit=text => if form.submit() { s.last.set_text(text) |> ignore },
    layout=fill,
  )
  name.bind(input) |> ignore
  s.ui.text_input(
    sc,
    cell(0x46495432UL),
    key_last,
    s.last,
    label="Last submitted",
    input_h=36.0,
    enabled=() => false,
    layout=fill,
  )
  |> ignore
  when(s, sc, c, () => !s.mode.get().short && name.error().is_empty(), (bsc, w) => {
    label(s, bsc, w, () => "Press Enter to submit the name.", 13.0, muted_text)
    |> ignore
  })
}

///|
fn color_list(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  let list_h = (m : Mode) => sizes_of(m).row * Float::from_int(m.visible_rows)
  let c = card(s, sc, parent, m => list_h(m) + sizes_of(m).list_frame)
  let head = s.ui.row(sc, c)
  head.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
  })
  label(s, sc, head, () => "Accent colors", 20.0, primary_text) |> ignore
  s.ui.spacer(sc, head) |> ignore
  s.ui.button(
    sc,
    head,
    key_sort,
    () => "Sort",
    () => {
      s.menu.set(
        @widgets.menu_update(s.menu.peek(), Open(sort_menu), sort_items(s)).0,
      )
    },
    layout=l => l.with_w(Pt(74.0)),
  )
  |> ignore
  s.ui.menu(
    sc,
    s.menu,
    sort_items(s),
    cmd => pick_sort(s, cmd),
    anchor_key=key_sort,
    placement=BottomEnd,
    width=188.0,
  )
  s.ui.divider(sc, c) |> ignore
  // Reversing mounts the list again: it starts over at the top, as the Elm Gallery's does.
  @signal.for_each_in(
    sc,
    c,
    () => [if s.reversed.get() { key_list_reversed } else { key_list }],
    (lsc, key) => {
      let reversed = key == key_list_reversed
      let wrap = s.ui.new_box(lsc, 0UL)
      let list = s.ui.list(
        lsc,
        wrap,
        key,
        () => colors.length(),
        viewport_h=list_h(s.mode.peek()).to_double(),
        active=s.active,
        selected=s.selected,
        label="Accent colors",
        enabled=() => !s.list_disabled.get(),
        fn(rsc, row, index, state) {
          let (name, color, hex) = swatch(index, reversed)
          row.bind_layout(() => {
            ..@engine.LayoutStyle::default().with_h(
              Pt(sizes_of(s.mode.peek()).row),
            ),
            direction: Row,
            align_items: Center,
            gap: 12.0,
            pad_l: 8.0,
            pad_r: 8.0,
            pad_t: 8.0,
            pad_b: 8.0,
            flex_shrink: 0.0,
          })
          row.bind_paint(() => {
            let p = s.ui.palette.get()
            Some({
              ..@engine.PaintStyle::default(),
              bg: if (state.active)() {
                p.bg_selected
              } else {
                p.bg_elevated
              },
              radius: @nb.Corners::all(8.0),
            })
          })
          row.bind_style_deltas(() => {
            let p = s.ui.palette.get()
            [
              {
                mask: @engine.StateMask::hover(),
                patch: @engine.patch().bg(
                  if (state.active)() {
                    p.bg_selected
                  } else {
                    p.bg_hover
                  },
                ),
              },
            ]
          })
          s.ui.surface(
            rsc,
            row,
            layout=@engine.LayoutStyle::default()
              .with_w(Pt(36.0))
              .with_h(Pt(22.0)),
            paint=_ => {
              ..@engine.PaintStyle::default(),
              bg: color,
              radius: @nb.Corners::all(6.0),
            },
          )
          |> ignore
          label(s, rsc, row, () => name, 14.0, primary_text) |> ignore
          s.ui.spacer(rsc, row) |> ignore
          label(
            s,
            rsc,
            row,
            () => if (state.selected)() { "✓  " + hex } else { hex },
            13.0,
            p => if (state.active)() { p.text_primary } else { p.text_muted },
          )
          |> ignore
          s.ui.driver.set_ax_label(row, name) |> ignore
        },
      )
      list
      .node()
      .bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          opacity: if s.list_disabled.get() {
            0.52
          } else {
            1.0
          },
        })
      })
      lsc.effect(() => {
        list.set_viewport_h(list_h(s.mode.get()).to_double()) |> ignore
      })
      wrap
    },
  )
  s.ui.divider(sc, c) |> ignore
  let foot = s.ui.row(sc, c, gap=8.0)
  foot.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 8.0,
  })
  dot(s, sc, foot, 12.0, p => p.accent) |> ignore
  let status = label(
    s,
    sc,
    foot,
    () => "Current: " + swatch(s.selected.get(), s.reversed.get()).0,
    14.0,
    primary_text,
  )
  s.ui.driver.set_ax_role(status, Some(StaticText)) |> ignore
  s.ui.spacer(sc, foot) |> ignore
  label(
    s,
    sc,
    foot,
    () => {
      if s.list_disabled.get() {
        "List disabled"
      } else {
        "\{colors.length()} swatches"
      }
    },
    13.0,
    muted_text,
  )
  |> ignore
}

///|
/// The Sort menu's rows; the last one names what it will do to the list.
fn sort_items(s : State) -> (UInt64) -> Array[@widgets.MenuItem] {
  _ => {
    [
      @widgets.menu_action(1UL, "Palette order", 1U),
      @widgets.menu_action(2UL, "Most used", 2U, disabled=true),
      @widgets.menu_action(3UL, "Reverse order", 3U),
      @widgets.menu_action(
        4UL,
        if s.list_disabled.get() {
          "Enable list"
        } else {
          "Disable list"
        },
        4U,
      ),
    ]
  }
}

///|
/// A Sort command: toggle the list, or change the order. The chosen colour stays chosen and
/// the keyboard starts over at the first row.
fn pick_sort(s : State, cmd : UInt32) -> Unit {
  if cmd == 4U {
    s.list_disabled.update(v => !v)
  } else if (cmd == 3U) != s.reversed.peek() {
    s.selected.set(colors.length() - 1 - s.selected.peek())
    s.active.set(0)
    s.reversed.update(v => !v)
  }
}

///|
fn choice_panels(
  s : State,
  sc : @signal.Scope,
  left : @signal.NodeHandle,
  right : @signal.NodeHandle,
) -> Unit {
  let channels = card(s, sc, left, m => pick(m, 198.0, 218.0, 326.0))
  let paused = () => !s.alerts.get()
  label(s, sc, channels, () => "Notifications", 20.0, primary_text) |> ignore
  s.ui.toggle_switch(
    sc,
    channels,
    key_alerts,
    "Enable alerts",
    () => s.alerts.get(),
    () => s.alerts.update(v => !v),
  )
  |> ignore
  s.ui.divider(sc, channels) |> ignore
  let col = s.ui.column(sc, channels)
  col.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: if s.mode.get().compact {
      2.0
    } else {
      8.0
    },
  })
  s.ui.checkbox(
    sc,
    col,
    key_email,
    "Email alerts",
    () => s.email.get(),
    () => s.email.update(v => !v),
    enabled=() => !paused(),
  )
  |> ignore
  s.ui.checkbox(
    sc,
    col,
    key_desktop,
    "Desktop alerts",
    () => s.desktop.get(),
    () => s.desktop.update(v => !v),
    enabled=() => !paused(),
  )
  |> ignore
  s.ui.toggle_switch(
    sc,
    col,
    key_sound,
    "Sound",
    () => false,
    () => s.alerts.update(v => !v),
    enabled=() => false,
  )
  |> ignore
  let delivery = card(s, sc, right, m => pick(m, 176.0, 202.0, 326.0))
  let heading = label(s, sc, delivery, () => "Delivery", 20.0, primary_text)
  s.ui.driver.set_ax_hidden(heading, true) |> ignore
  s.ui.segmented_control(
    sc,
    delivery,
    key_delivery,
    "Delivery",
    [
      @widgets.Choice::new(21UL, "Instant"),
      @widgets.Choice::new(22UL, "Hourly", disabled=true),
      @widgets.Choice::new(23UL, "Daily"),
    ],
    () => s.delivery.get(),
    k => s.delivery.set(k),
    enabled=() => !paused(),
  )
  |> ignore
  s.ui.divider(sc, delivery) |> ignore
  let foot = s.ui.row(sc, delivery, gap=8.0)
  foot.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 8.0,
  })
  dot(s, sc, foot, 10.0, p => {
    if paused() || (!s.email.get() && !s.desktop.get()) {
      p.text_disabled
    } else {
      p.accent
    }
  })
  |> ignore
  label(
    s,
    sc,
    foot,
    () => {
      if paused() {
        "Alerts paused"
      } else if !s.email.get() && !s.desktop.get() {
        "Choose a notification channel"
      } else {
        let frequency = if s.delivery.get() == 21UL {
          "Instant"
        } else {
          "Daily"
        }
        let channel = if s.email.get() && s.desktop.get() {
          "Email and desktop"
        } else if s.email.get() {
          "Email"
        } else {
          "Desktop"
        }
        frequency + " · " + channel
      }
    },
    14.0,
    primary_text,
  )
  |> ignore
}

///|
fn schedule_panels(
  s : State,
  sc : @signal.Scope,
  left : @signal.NodeHandle,
  right : @signal.NodeHandle,
) -> Unit {
  let width : Float = 264.0
  let settings = card(
    s,
    sc,
    left,
    m => pick(m, 196.0, 208.0, 272.0),
    grows=true,
  )
  label(s, sc, settings, () => "Preferences", 20.0, primary_text) |> ignore
  let zone_col = s.ui.column(sc, settings, gap=6.0)
  let caption = label(s, sc, zone_col, () => "Time zone", 14.0, muted_text)
  s.ui.driver.set_ax_hidden(caption, true) |> ignore
  s.ui.select(
    sc,
    zone_col,
    key_zone,
    "Time zone",
    zones,
    () => s.zone.get(),
    k => s.zone.set(k),
    s.picker,
    width~,
  )
  |> ignore
  let lang_col = s.ui.column(sc, settings, gap=6.0)
  let caption = label(s, sc, lang_col, () => "Language", 14.0, muted_text)
  s.ui.driver.set_ax_hidden(caption, true) |> ignore
  s.ui.select(
    sc,
    lang_col,
    key_language,
    "Language",
    [@widgets.SelectOption::new(41UL, "English")],
    () => 41UL,
    _ => (),
    sc.signal(@widgets.SelectModel::closed()),
    enabled=() => false,
    width~,
  )
  |> ignore
  // Keep Date mounted and in the focus traversal while the zone list is expanded.
  let inline = () => s.mode.get().compact && s.picker.get().open
  let preview = card(s, sc, right, m => pick(m, 150.0, 180.0, 272.0), inline~)
  let show_clock = () => !inline()
  when(s, sc, preview, show_clock, (bsc, w) => {
    label(s, bsc, w, () => "Daily digest", 20.0, primary_text) |> ignore
  })
  let time = s.ui.column(sc, preview, gap=4.0)
  when(s, sc, time, show_clock, (bsc, w) => {
    label(s, bsc, w, () => "09:00", 42.0, p => p.accent) |> ignore
  })
  label(
    s,
    sc,
    time,
    () => {
      let mut city = ""
      for opt in zones {
        if opt.key == s.zone.get() {
          city = opt.label
        }
      }
      city + " local time"
    },
    16.0,
    primary_text,
  )
  |> ignore
  when(s, sc, preview, show_clock, (bsc, w) => s.ui.divider(bsc, w) |> ignore)
  s.ui.date_picker(
    sc,
    preview,
    42UL,
    "Date",
    () => s.date.get(),
    d => s.date.set(d),
    width=136.0,
  )
  |> ignore
}

///|
fn layers_panels(
  s : State,
  sc : @signal.Scope,
  left : @signal.NodeHandle,
  right : @signal.NodeHandle,
) -> Unit {
  let h = (m : Mode) => pick(m, 132.0, 158.0, 216.0)
  let review = card(s, sc, left, h)
  label(s, sc, review, () => "Confirmation", 20.0, primary_text) |> ignore
  label(s, sc, review, () => "Review notification settings.", 14.0, muted_text)
  |> ignore
  let opener = s.ui.button(
    sc,
    review,
    key_review,
    () => "Review changes",
    () => {
      s.dialog_open.set(true)
      s.notice.set(None)
    },
    primary=true,
  )
  let feedback = card(s, sc, right, h)
  label(s, sc, feedback, () => "Notifications", 20.0, primary_text) |> ignore
  label(
    s,
    sc,
    feedback,
    () => "Show a message without moving focus.",
    14.0,
    muted_text,
  )
  |> ignore
  let row = s.ui.row(sc, feedback, gap=8.0)
  let grow = (l : @engine.LayoutStyle) => { ..l, flex_grow: 1.0, }
  s.ui.button(
    sc,
    row,
    key_show_toast,
    () => "Show toast",
    () => announce(s, "Preview ready"),
    layout=grow,
  )
  |> ignore
  s.ui.button(
    sc,
    row,
    key_dismiss_toast,
    () => "Dismiss toast",
    () => s.notice.set(None),
    enabled=() => s.notice.get() is Some(_),
    layout=grow,
  )
  |> ignore
  when(s, sc, feedback, () => !s.mode.get().compact, (scope, box) => {
    let open = scope.signal(false)
    let anchor = s.ui.button(scope, box, 58UL, () => "Preview message", () => {
      s.notice.set(None)
      open.update(v => !v)
    })
    s.ui.popover(
      scope,
      59UL,
      anchor,
      () => open.get(),
      (panel_scope, panel) => {
        for i, message in ["Sync complete", "No connection"] {
          s.ui.button(panel_scope, panel, 60UL + i.to_uint64(), () => message, () => {
            open.set(false)
            announce(s, message)
          })
          |> ignore
        }
      },
      _ => open.set(false),
      label="Sample notifications",
    )
    |> ignore
  })
  s.ui.dialog(
    sc,
    key_dialog,
    () => s.dialog_open.get(),
    "Save changes?",
    (bsc, panel) => {
      let body = s.ui.column(bsc, panel, gap=20.0)
      label(
        s,
        bsc,
        body,
        () => "Apply your notification settings?",
        14.0,
        muted_text,
      )
      |> ignore
      let actions = s.ui.row(bsc, body, gap=10.0)
      s.ui.spacer(bsc, actions) |> ignore
      s.ui.button(bsc, actions, key_dialog_cancel, () => "Cancel", () => {
        s.dialog_open.set(false)
      })
      |> ignore
      s.ui.button(
        bsc,
        actions,
        key_dialog_save,
        () => "Save",
        () => announce(s, "Changes saved"),
        primary=true,
      )
      |> ignore
    },
    _ => s.dialog_open.set(false),
    width=() => if s.mode.get().compact { 280.0 } else { 352.0 },
  )
  |> ignore
  s.ui.toast(
    sc,
    () => {
      if !s.dialog_open.get() && s.notice.get() is Some(_) {
        s.notice_key.get()
      } else {
        0UL
      }
    },
    () => s.notice.get().unwrap_or(""),
  )
  s.ui.tooltip(sc, key_tooltip, opener, () => "Preview before saving", when=() => {
    !s.dialog_open.get() && s.notice.get() is None
  })
}

///|
/// Closes the dialog and shows `text` as a new toast.
fn announce(s : State, text : String) -> Unit {
  s.dialog_open.set(false)
  s.notice.set(Some(text))
  s.notice_key.update(k => k + 1UL)
}

///|
fn hint(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : String,
  action : String,
) -> @signal.NodeHandle {
  let row = s.ui.row(sc, parent, gap=7.0)
  row.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 7.0,
  })
  let cap = s.ui.surface(
    sc,
    row,
    layout={
      ..@engine.LayoutStyle::default(),
      pad_l: 5.0,
      pad_r: 5.0,
      pad_t: 5.0,
      pad_b: 5.0,
      border_width: 1.0,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
      border_color: p.border,
      radius: @nb.Corners::all(5.0),
    },
  )
  label(s, sc, cap, () => key, 12.0, primary_text) |> ignore
  label(s, sc, row, () => action, 13.0, muted_text) |> ignore
  row
}

///|
fn heading_row(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> Unit {
  let head = s.ui.row(sc, parent)
  head.bind_layout(() => {
    let m = s.mode.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(sizes_of(m).heading)),
      direction: Row,
      align_items: Center,
      gap: if m.compact {
        8.0
      } else {
        16.0
      },
      flex_shrink: 0.0,
    }
  })
  let mark = s.ui.row(sc, head, gap=3.0)
  mark.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 3.0,
  })
  s.ui.driver.set_ax_hidden(mark, true) |> ignore
  for h in [(16.0 : Float), 30.0, 22.0] {
    s.ui.surface(
      sc,
      mark,
      layout=@engine.LayoutStyle::default().with_w(Pt(7.0)).with_h(Pt(h)),
      paint=p => {
        ..@engine.PaintStyle::default(),
        bg: p.accent,
        radius: @nb.Corners::all(3.5),
      },
    )
    |> ignore
  }
  let titles = s.ui.column(sc, head, gap=4.0)
  label(s, sc, titles, () => "NATIVEBIT", 12.0, muted_text) |> ignore
  when(s, sc, titles, () => s.mode.get().compact, (bsc, w) => {
    label(s, bsc, w, () => "Gallery", 19.0, primary_text) |> ignore
  })
  when(s, sc, titles, () => !s.mode.get().compact, (bsc, w) => {
    label(s, bsc, w, () => "Component gallery", 30.0, primary_text) |> ignore
  })
  s.ui.spacer(sc, head) |> ignore
  s.ui.button(
    sc,
    head,
    key_theme,
    () => if s.dark.get() { "Light theme" } else { "Dark theme" },
    () => s.dark.update(v => !v),
  )
  |> ignore
}

///|
fn shortcuts(
  s : State,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  compact : Bool,
  section : UInt64,
) -> Unit {
  let keys : Array[(String, String)] = if section == layers {
    [
      ("← →", "Change tab"),
      ("Tab", "Move focus"),
      ("Esc", "Dismiss"),
      ("Enter", "Activate"),
    ]
  } else if section == schedule {
    [
      ("← →", "Change tab"),
      ("↑ ↓", "Browse"),
      ("Enter", "Choose"),
      ("Esc", "Cancel"),
    ]
  } else if section == choices {
    [
      ("Tab", "Move focus"),
      ("Space", "Toggle"),
      ("← →", "Select"),
      ("Home / End", "First / last"),
    ]
  } else {
    [
      ("Tab", "Move focus"),
      ("Space / Enter", "Activate"),
      ("↑ ↓", "Navigate"),
      ("Esc", "Close menu"),
    ]
  }
  let place = (p : @signal.NodeHandle, ids : Array[Int32], spread : Bool) => {
    for i, id in ids {
      if spread && i == 1 {
        s.ui.spacer(sc, p) |> ignore
      }
      hint(s, sc, p, keys[id].0, keys[id].1) |> ignore
    }
  }
  if compact && section != schedule {
    let row = s.ui.row(sc, parent)
    place(row, [1, 2], true)
  } else if compact {
    let col = s.ui.column(sc, parent, gap=10.0)
    place(s.ui.row(sc, col), [0, 1], true)
    place(s.ui.row(sc, col), [2, 3], true)
  } else {
    let row = s.ui.row(sc, parent, gap=26.0)
    row.bind_layout(() => {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      gap: 26.0,
      align_items: Center,
      flex_shrink: 0.0,
    })
    place(row, [0, 1, 2, 3], false)
  }
}

///|
/// One section's two panels, in a row on a wide window and stacked on a narrow one.
fn build_section(
  s : State,
  sc : @signal.Scope,
  section : UInt64,
) -> @signal.NodeHandle {
  let side_gap = () => {
    let m = s.mode.get()
    if m.compact {
      sizes_of(m).gap
    } else {
      18.0
    }
  }
  let panels = s.ui.new_box(sc, 0UL)
  panels.bind_layout(() => {
    let m = s.mode.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: if m.compact {
        Column
      } else {
        Row
      },
      gap: if m.compact {
        side_gap()
      } else {
        20.0
      },
      flex_shrink: 0.0,
    }
  })
  let side = () => {
    let n = s.ui.column(sc, panels)
    n.bind_layout(() => {
      let base = {
        ..@engine.LayoutStyle::default(),
        direction: Column,
        gap: side_gap(),
      }
      if s.mode.get().compact {
        base
      } else {
        { ..base.with_w(Pt(0.0)), flex_grow: 1.0, }
      }
    })
    n
  }
  let left = side()
  let right = side()
  if section == layers {
    layers_panels(s, sc, left, right)
  } else if section == schedule {
    schedule_panels(s, sc, left, right)
  } else if section == choices {
    choice_panels(s, sc, left, right)
  } else {
    buttons_card(s, sc, left)
    fields_card(s, sc, left)
    color_list(s, sc, right)
  }
  panels
}

///|
/// Built once: the window mode only moves layout values and mounts or releases a few decorations.
fn build_page(s : State, sc : @signal.Scope) -> @signal.NodeHandle {
  let page = s.ui.new_box(sc, 0UL)
  page.bind_layout(() => {
    let sizes = sizes_of(s.mode.get())
    {
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      gap: sizes.gap,
      pad_l: sizes.edge,
      pad_r: sizes.edge,
      pad_t: sizes.edge,
      pad_b: sizes.edge,
      overflow: Clip,
    }
  })
  page.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: s.ui.palette.get().bg_surface,
      // The page dims behind the modal dialog.
      opacity: if s.dialog_open.get() {
        0.45
      } else {
        1.0
      },
    })
  })
  heading_row(s, sc, page)
  let panel = s.tab_ui.tabs(
    sc,
    page,
    key_tabs,
    "Sections",
    [
      @widgets.Choice::new(basics, "Basics"),
      @widgets.Choice::new(choices, "Choices"),
      @widgets.Choice::new(history, "History", disabled=true),
      @widgets.Choice::new(schedule, "Schedule"),
      @widgets.Choice::new(layers, "Layers"),
    ],
    () => s.section.get(),
    k => {
      if k != s.section.peek() {
        s.section.set(k)
        s.picker.set(@widgets.SelectModel::closed())
        s.menu.set(@widgets.MenuModel::closed())
        s.dialog_open.set(false)
        s.notice.set(None)
        s.active.set(0)
      }
    },
  )
  panel.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: sizes_of(s.mode.get()).gap,
    flex_shrink: 0.0,
  })
  @signal.for_each_in(sc, panel, () => [s.section.get()], (psc, section) => {
    build_section(s, psc, section)
  })
  // The hints belong to the section and to the stacked or wide arrangement.
  @signal.for_each_in(
    sc,
    page,
    () => {
      let m = s.mode.get()
      if m.short {
        []
      } else {
        [s.section.get() * 2UL + (if m.compact { 1UL } else { 0UL })]
      }
    },
    (hsc, key) => {
      let w = s.ui.new_box(hsc, 0UL)
      shortcuts(s, hsc, w, (key & 1UL) == 1UL, key >> 1)
      w
    },
  )
  page
}

///|
fn Gallery::build(
  self : Gallery,
  owner : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let d = self.host.driver()
  let (w, h) = d.viewport()
  let mode0 = layout_for(w, h)
  let (_, c0, _) = swatch(0, false)
  let metrics = {
    ..@widgets.Metrics::regular(),
    row_h_pt: wide.row.to_double(),
  }
  let ui = @widgets.Ui::new(
    d,
    owner,
    palette=gallery_palette(false, c0),
    metrics~,
  )
  let mode = owner.signal(mode0)
  let tab_ui = ui.with_theme(owner, () => {
    let t = ui.theme()
    if mode.get().compact {
      { ..t, metrics: { ..t.metrics, padding_pt: 2.0, font_size_pt: 12.0, }, }
    } else {
      t
    }
  })
  let s : State = {
    ui,
    tab_ui,
    dark: owner.signal(false),
    section: owner.signal(basics),
    mode,
    date: owner.signal(@widgets.CalendarDate::new(2026, 12, 22).unwrap()),
    zone: owner.signal(31UL),
    picker: owner.signal(@widgets.SelectModel::closed()),
    alerts: owner.signal(true),
    email: owner.signal(true),
    desktop: owner.signal(false),
    delivery: owner.signal(23UL),
    count: owner.signal(0),
    input: @signal.TextBuffer::new(owner, initial="Ada"),
    last: @signal.TextBuffer::new(owner),
    active: owner.signal(0),
    selected: owner.signal(0),
    menu: owner.signal(@widgets.MenuModel::closed()),
    reversed: owner.signal(false),
    list_disabled: owner.signal(false),
    dialog_open: owner.signal(false),
    notice: owner.signal(None),
    notice_key: owner.signal(5000UL),
  }
  self.state = Some(s)
  owner.effect(() => {
    let (_, color, _) = swatch(s.selected.get(), s.reversed.get())
    ui.set_palette(gallery_palette(s.dark.get(), color))
  })
  root.append(build_page(s, owner)) |> ignore
}

///|
impl @runtime_abi.BundlePort for Gallery with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Gallery with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  self.build(root.scope(), root)
  0
}

///|
impl @runtime_abi.BundlePort for Gallery with fn dispatch(_, _, _, _) {
  0
}

///|
/// Each frame the window size picks the layout; only a change of mode rebuilds the page.
impl @runtime_abi.BundlePort for Gallery with fn flush(self) {
  if self.state is Some(s) {
    let (w, h) = self.host.driver().viewport()
    s.mode.set_if_changed(layout_for(w, h)) |> ignore
  }
  0
}

///|
impl @runtime_abi.BundlePort for Gallery with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Gallery with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Gallery with fn close(_) {
  0
}

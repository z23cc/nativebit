///|
pub let contract_version : String = "signal-catalog@1"

///|
let key_nav : UInt64 = 1UL

///|
let key_theme : UInt64 = 2UL

///|
let key_picker : UInt64 = 3UL

///|
let key_frame : UInt64 = 0x4341544652414D45UL

///|
let sidebar_pt : Float = 190.0

///|
/// Below this width the page list becomes a select above the page.
let breakpoint : Float = 640.0

///|
/// What a page builder works with. `open` names an overlay that starts open.
priv struct Demo {
  spelling : @widgets.SpellPort
  uuid : () -> String?
  video : @signal.MediaPort
  web : (@signal.HostViews, (@signal.Scope) -> @signal.WebPort)?
  ui : @widgets.Ui
  open : String
  /// The chords of the page that is up, bound on the window's root: they answer wherever focus is.
  window_keys : Ref[() -> Array[(UInt32, () -> Unit)]]
}

///|
/// One page of the catalog: `slug` names it on a command line, `build` fills it.
priv struct Page {
  id : UInt64
  slug : String
  title : String
  build : (Demo, @signal.Scope, @signal.NodeHandle) -> Unit
}

///|
/// Every page in sidebar order. Ids are stable node keys: add new pages, do not renumber.
fn pages() -> Array[Page] {
  [
    { id: 101UL, slug: "buttons", title: "Buttons", build: buttons_page, },
    { id: 102UL, slug: "labels", title: "Labels", build: labels_page, },
    {
      id: 103UL,
      slug: "disclosure",
      title: "Disclosure",
      build: disclosure_page,
    },
    { id: 104UL, slug: "feedback", title: "Feedback", build: feedback_page, },
    { id: 105UL, slug: "inputs", title: "Inputs", build: inputs_page, },
    { id: 301UL, slug: "pickers", title: "Pickers", build: pickers_page, },
    { id: 201UL, slug: "overlays", title: "Overlays", build: overlays_page, },
    {
      id: 202UL,
      slug: "navigation",
      title: "Navigation",
      build: navigation_page,
    },
    { id: 106UL, slug: "data", title: "Data", build: data_page, },
    { id: 303UL, slug: "color", title: "Color", build: color_page, },
    {
      id: 306UL,
      slug: "backgrounds",
      title: "Backgrounds",
      build: backgrounds_page,
    },
    { id: 311UL, slug: "effects", title: "Effects", build: effects_page, },
    { id: 313UL, slug: "system", title: "System", build: system_page, },
    { id: 314UL, slug: "fonts", title: "Fonts", build: fonts_page, },
    { id: 302UL, slug: "charts", title: "Charts", build: charts_page, },
    { id: 310UL, slug: "web-page", title: "Web view", build: web_page, },
    { id: 309UL, slug: "video", title: "Video", build: video_page, },
    { id: 304UL, slug: "media", title: "Media", build: media_page, },
    { id: 307UL, slug: "svg", title: "SVG", build: svg_page, },
    { id: 312UL, slug: "turns", title: "Turns", build: turns_page, },
    { id: 305UL, slug: "timeline", title: "Timeline", build: timeline_page, },
    { id: 308UL, slug: "nodes", title: "Node graph", build: nodes_page, },
    { id: 401UL, slug: "text-view", title: "Text view", build: text_view_page, },
    {
      id: 404UL,
      slug: "rich-editor",
      title: "Rich editor",
      build: rich_editor_page,
    },
    { id: 402UL, slug: "diff", title: "Diff", build: diff_page, },
    { id: 403UL, slug: "log", title: "Log", build: log_page, },
  ]
}

///|
/// The catalog on a `RuntimeHost`, the app a desktop host runs.
struct Catalog {
  mut manager : @signal_desktop.SignalWindowManager?
  spelling : @widgets.SpellPort
  uuid : () -> String?
  video : @signal.MediaPort
  mut web : (@signal.HostViews, (@signal.Scope) -> @signal.WebPort)?
  host : @runtime_abi.RuntimeHost
  start : UInt64
  start_dark : Bool
  start_open : String
}

///|
/// Opens on the page `page` names by slug, or on the first one. `open` starts one of its overlays
/// open, for a snapshot: `menubar`, `menu`, `sheet`, `sheet-bottom`, `hover` or `toasts` on the
/// overlays page, `detail` on the navigation page, `emoji`, `swipe` or `swipe-leading` on the
/// pickers page, `viewer` or `zoom` on the media page, `large` on the nodes page, and `selection` on
/// the rich editor page, `tour` on the navigation page, and `update-offer`, `update-progress`,
/// `update-failed` or `update-ready` on the system page, after a language such as `ar-` if wanted.
pub fn Catalog::load(
  spelling? : (@signal.SceneDriver) -> @widgets.SpellPort,
  uuid~ : () -> String? = () => None,
  video~ : @signal.MediaPort = { base: Desktop("/"), open: (_, _, _) => None, },
  platform~ : String,
  width~ : Float = 960.0,
  height~ : Float = 720.0,
  page~ : String = "",
  dark~ : Bool = false,
  open~ : String = "",
) -> Catalog raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=width,
      viewport_h=height,
    ),
    @runtime_abi.HostConfig::new(contract_version~, platform~, mount_root=(
      d,
      owner,
      key,
      layout,
    ) => d.mount_layered_root_in(owner, key, layout~)),
  )
  let all = pages()
  let start = match
    all.iter().find_first(p => p.slug == page || p.id.to_string() == page) {
    Some(p) => p.id
    None => all[0].id
  }
  let app : Catalog = {
    manager: None,
    spelling: spelling.map_or(sample_spelling, make => make(host.driver())),
    uuid,
    web: None,
    video,
    host,
    start,
    start_dark: dark,
    start_open: open,
  }
  let rc = host.load_static(app)
  guard rc == 0 else { fail("catalog: load failed with \{rc}") }
  app
}

///|
pub fn Catalog::host(self : Catalog) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn Catalog::open(
  self : Catalog,
  manager : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  self.manager = Some(manager)
  manager.open(
    () => self.host,
    title="NativeBit Catalog",
    unified_titlebar=true,
    width=960,
    height=720,
  )
  |> ignore
}

///|
/// The slugs of all pages, in order.
pub fn page_slugs() -> Array[String] {
  pages().map(p => p.slug)
}

///|
/// A titled block of a page. The body stacks its children.
fn Demo::section(
  self : Demo,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  title : String,
  description : String,
  build : (@signal.NodeHandle) -> Unit,
) -> Unit {
  self.ui.card(sc, parent, build, title~, description~) |> ignore
}

///|
/// A row of small controls with the theme's spacing.
fn Demo::line(
  self : Demo,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle {
  self.ui.surface(sc, parent, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_wrap: true,
    align_items: Center,
    flex_shrink: 0.0,
    gap: 8.0,
  })
}

///|
fn Demo::note(
  self : Demo,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  text : () -> String,
) -> Unit {
  self.ui.text(sc, parent, text, size=13.0, color=p => p.text_muted, wrap=true)
  |> ignore
}

///|
fn Catalog::build(
  self : Catalog,
  owner : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let driver = self.host.driver()
  let ui = @widgets.Ui::new(driver, owner).with_words(
    @words.for_language(() => self.start_open),
  )
  let demo : Demo = {
    spelling: self.spelling,
    uuid: self.uuid,
    web: self.web,
    video: self.video,
    ui,
    open: self.start_open,
    window_keys: Ref(() => []),
  }
  driver.on_keys(root, () => (demo.window_keys.val)()) |> ignore
  let all = pages()
  let dark = owner.signal(self.start_dark)
  let current = owner.signal(self.start)
  let picker = owner.signal(@widgets.SelectModel::closed())
  owner.effect(() => {
    ui.set_palette(
      if dark.get() {
        @widgets.Palette::dark()
      } else {
        @widgets.Palette::light()
      },
    )
  })
  let narrow = owner.memo(() => ui.is_compact(breakpoint))
  let material = match self.manager {
    None => () => false
    Some(manager) =>
      manager.bind_material(driver.window_id(), owner, () => {
        let (_, h) = driver.watch_viewport()
        if narrow.get() || h <= 0 {
          return None
        }
        Some({
          mac: Sidebar,
          windows: Mica,
          dark: dark.get(),
          surface: ui.palette.get().bg_surface,
          region: Some(@nb.Rect::new(0, 0, sidebar_pt, h)),
        })
      })
  }
  ui.title_bar(owner, root, 0x434154424152UL, slots => {
    ui.text(owner, slots.center, () => "NativeBit Catalog", size=13.0, color=p => {
      p.text_primary
    })
    |> ignore
  })
  |> ignore
  let frame = ui.surface(owner, root, key=key_frame, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: if material() {
      @nb.Color::transparent()
    } else {
      p.bg_surface
    },
  })
  frame.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(0)),
    flex_grow: 1.0,
    direction: if narrow.get() {
      Column
    } else {
      Row
    },
    overflow: Clip,
  })
  let go = (id : UInt64) => {
    current.set_if_changed(id) |> ignore
    picker.set(@widgets.SelectModel::closed())
  }
  @signal.for_each_in(
    owner,
    frame,
    () => [if narrow.get() { 1UL } else { 0UL }],
    (sc, compact) => {
      let side = ui.new_box(sc, 0UL, layout={
        ..(if compact == 1UL {
          @engine.LayoutStyle::default()
        } else {
          @engine.LayoutStyle::default().with_w(Pt(sidebar_pt))
        }),
        direction: Column,
        gap: 8.0,
        flex_shrink: 0.0,
        pad_l: 12.0,
        pad_r: 12.0,
        pad_t: 12.0,
        pad_b: 12.0,
        overflow: if compact == 1UL {
          Visible
        } else {
          Clip
        },
      })
      if compact == 1UL {
        // The open list goes with the picker, so coming back must not find it open.
        sc.on_cleanup(() => picker.set(@widgets.SelectModel::closed()))
        ui.select(
          sc,
          side,
          key_picker,
          "Page",
          all.map(p => @widgets.SelectOption::new(p.id, p.title)),
          () => current.get(),
          go,
          picker,
        )
        |> ignore
      } else {
        ui.nav_list(
          sc,
          side,
          key_nav,
          "Components",
          all.map(p => @widgets.Choice::new(p.id, p.title)),
          () => current.get(),
          go,
        )
        |> ignore
        ui.spacer(sc, side) |> ignore
      }
      ui.toggle_switch(sc, side, key_theme, "Dark", () => dark.get(), () => {
        dark.update(d => !d)
      })
      |> ignore
      side
    },
  )
  @signal.for_each_in(owner, frame, () => [current.get()], (sc, id) => {
    let page = all.iter().find_first(p => p.id == id).unwrap()
    // The page scrolls: a clip box moves what does not fit.
    let body = ui.new_box(sc, 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_grow: 1.0,
      flex_shrink: 1.0,
      gap: 16.0,
      pad_l: 20.0,
      pad_r: 20.0,
      pad_t: 20.0,
      pad_b: 20.0,
      overflow: Clip,
    })
    if self.manager is Some(_) {
      body.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          bg: ui.palette.get().bg_surface,
        })
      })
    }
    driver.set_ax_role(body, Some(Group)) |> ignore
    driver.set_ax_label(body, page.title) |> ignore
    (page.build)(demo, sc, body)
    body
  })
}

///|
impl @runtime_abi.BundlePort for Catalog with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Catalog with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  self.build(root.scope(), root)
  0
}

///|
impl @runtime_abi.BundlePort for Catalog with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Catalog with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for Catalog with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Catalog with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Catalog with fn close(_) {
  0
}

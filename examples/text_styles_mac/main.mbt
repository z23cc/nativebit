///|
using @widgets {type RichRun}

///|
let page_w : Int32 = 900

///|
let page_h : Int32 = 770

///|
priv struct Page {
  host : @runtime_abi.RuntimeHost
}

///|
fn Page::load() -> Page raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(
      contract_version="text-styles@1",
      platform="macos",
      mount_root=(d, owner, key, layout) => {
        d.mount_layered_root_in(owner, key, layout~)
      },
    ),
  )
  let page : Page = { host, }
  let rc = host.load_static(page)
  guard rc == 0 else { fail("text_styles_mac: load failed with \{rc}") }
  page
}

///|
priv struct Ctx {
  ui : @widgets.Ui
  sc : @signal.Scope
  column : @signal.NodeHandle
}

///|
fn Ctx::heading(self : Ctx, text : String) -> Unit {
  self.ui.text(
    self.sc,
    self.column,
    () => text,
    size=12.0,
    color=p => p.text_muted,
    format=@engine.TextFormat::new(weight=Semibold),
  )
  |> ignore
}

///|
fn Ctx::rich(
  self : Ctx,
  runs : () -> Array[@widgets.RichRun],
  size~ : Float = 16.0,
  wrap~ : Bool = true,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
) -> Unit {
  self.ui.rich_text(
    self.sc,
    self.column,
    runs,
    size~,
    color=p => p.text_primary,
    wrap~,
    format~,
  )
  |> ignore
}

///|
/// `texts` side by side, each in its own box with a border.
fn Ctx::boxes(
  self : Ctx,
  texts : Array[(String, @engine.TextFormat)],
  wrap~ : Bool = true,
) -> Unit {
  let row = self.ui.row(self.sc, self.column, gap=12.0)
  for t in texts {
    let (text, format) = t
    let box = self.ui.surface(
      self.sc,
      row,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(0.0)),
        flex_grow: 1.0,
        border_width: 1.0,
        pad_l: 8.0,
        pad_r: 8.0,
        pad_t: 6.0,
        pad_b: 6.0,
      },
      paint=p => { ..@engine.PaintStyle::default(), border_color: p.border, },
    )
    self.ui.text(
      self.sc,
      box,
      () => text,
      size=15.0,
      color=p => p.text_primary,
      wrap~,
      format~,
    )
    |> ignore
  }
}

///|
let lorem : String = "NativeBit lays a paragraph out once and keeps its lines until the text, the font or the width changes."

///|
fn Page::build(
  self : Page,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let ui = @widgets.Ui::new(self.host.driver(), sc)
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_surface, })
  })
  let column = ui.surface(sc, root, layout={
    ..@engine.LayoutStyle::default(),
    gap: 7.0,
    pad_l: 24.0,
    pad_r: 24.0,
    pad_t: 18.0,
    pad_b: 18.0,
  })
  let page : Ctx = { ui, sc, column, }
  let amber = @nb.Color::rgb(253, 230, 138)
  let red = @nb.Color::rgb(220, 38, 38)
  let green = @nb.Color::rgb(21, 128, 61)
  page.heading("Weights, slants and families")
  page.rich(() => {
    [
      RichRun::new("Regular  "),
      RichRun::new("Medium  ", weight=Medium),
      RichRun::new("Semibold  ", weight=Semibold),
      RichRun::new("Bold  ", weight=Bold),
      RichRun::new("Italic  ", italic=true),
      RichRun::new("Bold italic", weight=Bold, italic=true),
    ]
  })
  page.rich(() => {
    [
      RichRun::new("mono 0O 1lI  ", family=Mono),
      RichRun::new("mono bold  ", family=Mono, weight=Bold),
      RichRun::new("mono italic  ", family=Mono, italic=true),
      RichRun::new("mono bold italic", family=Mono, weight=Bold, italic=true),
    ]
  })
  page.heading("Mixed sizes share one baseline")
  page.rich(() => {
    [
      RichRun::new("Small ", scale=0.7),
      RichRun::new("normal "),
      RichRun::new("large ", scale=1.6),
      RichRun::new("huge ", scale=2.4, weight=Bold),
      RichRun::new("and code ", family=Mono),
      RichRun::new("x²", scale=0.7, color=red),
    ]
  })
  page.heading("Lines, backgrounds and links")
  page.rich(() => {
    [
      RichRun::new("underlined jpgqy", underline=true),
      RichRun::new("  "),
      RichRun::new("struck out", strikethrough=true),
      RichRun::new("  "),
      RichRun::new("highlighted", background=amber),
      RichRun::new("  "),
      RichRun::new(
        "all of it",
        underline=true,
        strikethrough=true,
        background=amber,
        color=red,
      ),
      RichRun::new("  "),
      RichRun::new(
        "inline code",
        family=Mono,
        background=@nb.Color::rgb(226, 232, 240),
      ),
      RichRun::new("  "),
      RichRun::new("a link", on_press=() => println("link pressed")),
    ]
  })
  page.rich(() => {
    [
      RichRun::new("A background, "),
      RichRun::new(
        "an underline and a highlight that starts here and wraps onto the next line of the paragraph without a gap between the rows",
        background=amber,
        underline=true,
      ),
      RichRun::new(", then plain text again."),
    ]
  })
  page.heading("Start, center and end")
  page.boxes([
    (lorem, @engine.TextFormat::new(align=Start)),
    (lorem, @engine.TextFormat::new(align=Center)),
    (lorem, @engine.TextFormat::new(align=End)),
  ])
  page.heading("Line height: natural, 1.0, 1.4 and 1.8")
  page.boxes([
    (lorem, @engine.TextFormat::plain()),
    (lorem, @engine.TextFormat::new(line_height=1.0)),
    (lorem, @engine.TextFormat::new(line_height=1.4)),
    (lorem, @engine.TextFormat::new(line_height=1.8)),
  ])
  page.heading(
    "Two lines with an ellipsis, two without, and one line that does not wrap",
  )
  page.boxes([
    (lorem, @engine.TextFormat::new(max_lines=2, ellipsis=true)),
    (lorem, @engine.TextFormat::new(max_lines=2)),
    (
      "这一段中文超过两行时会在字符边界截断，并且在最后一行的末尾显示省略号，而不会切开任何一个字。",
      @engine.TextFormat::new(max_lines=2, ellipsis=true, align=Center),
    ),
  ])
  page.boxes(wrap=false, [
    (lorem, @engine.TextFormat::new(ellipsis=true)),
    (lorem, @engine.TextFormat::new(ellipsis=true, weight=Bold, align=End)),
    ("Fits", @engine.TextFormat::new(ellipsis=true, align=End)),
  ])
  page.heading("Chinese, Arabic, Latin and emoji")
  page.rich(() => {
    [
      RichRun::new("中文 "),
      RichRun::new("粗体中文 ", weight=Bold),
      RichRun::new("mixed with ", italic=true),
      RichRun::new("مرحبا بالعالم", color=green, underline=true),
      RichRun::new(" and "),
      RichRun::new(
        "العربية العريضة",
        weight=Bold,
        background=amber,
      ),
      RichRun::new(" and emoji "),
      RichRun::new("👩‍👩‍👧‍👦 🇯🇵 👍🏽", scale=1.3),
      RichRun::new(" 结束。", color=red),
    ]
  })
  page.rich(
    () => {
      [
        RichRun::new("Centered 中文 with "),
        RichRun::new("عربي في الوسط", underline=true, color=green),
        RichRun::new(" over two lines, some more words before a "),
        RichRun::new(
          "link that starts on the first line and wraps onto the second one",
          on_press=() => println("second link pressed"),
        ),
        RichRun::new(" and 🎉 an emoji before the end."),
      ]
    },
    format=@engine.TextFormat::new(align=Center, line_height=1.5),
  )
}

///|
impl @runtime_abi.BundlePort for Page with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Page with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  self.build(root.scope(), root)
  0
}

///|
impl @runtime_abi.BundlePort for Page with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Page with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for Page with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Page with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Page with fn close(_) {
  0
}

///|
fn main {
  let start = () => {
    let page = Page::load()
    @mac.run_signal(
      page.host,
      title="NativeBit text",
      width=page_w,
      height=page_h,
    )
  }
  start() catch {
    e => {
      println("text_styles_mac: \{e}")
      @env.exit(1)
    }
  }
}

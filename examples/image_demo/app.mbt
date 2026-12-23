///|
pub let width_pt : Int32 = 720

///|
pub let height_pt : Int32 = 460

///|
struct ImageDemo {
  host : @runtime_abi.RuntimeHost
}

///|
/// A host loaded with the demo, ready for `run_signal`. `platform` only labels the host config.
pub fn ImageDemo::load(platform~ : String) -> ImageDemo raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="image-demo@1", platform~),
  )
  let app : ImageDemo = { host, }
  let rc = host.load_static(app)
  guard rc == 0 else { fail("image_demo: load failed with \{rc}") }
  app
}

///|
pub fn ImageDemo::host(self : ImageDemo) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
fn channel(v : Float) -> Int32 {
  (v * 255.0 + 0.5).to_int()
}

///|
/// A gradient written by hand: red grows to the right, green downwards, and a soft disc is cut
/// out of it so that the page shows through.
fn gradient(size : @signal.CanvasSize) -> @engine.PixelBuffer {
  let out = size.buffer()
  let w = Float::from_int(size.width_px())
  let h = Float::from_int(size.height_px())
  let r = w.min(h) * 0.3
  let soft = size.scale() * 24.0
  for y in 0..<size.height_px() {
    for x in 0..<size.width_px() {
      let fx = Float::from_int(x) + 0.5
      let fy = Float::from_int(y) + 0.5
      let (dx, dy) = (fx - w * 0.5, fy - h * 0.5)
      let away = ((dx * dx + dy * dy).sqrt() - r) / soft
      let alpha = away.clamp(min=0.0, max=1.0)
      out.set(
        x,
        y,
        @nb.Color::rgba(channel(fx / w), channel(fy / h), 160, channel(alpha)),
      )
    }
  }
  out
}

///|
fn ImageDemo::build(
  self : ImageDemo,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let ui = @widgets.Ui::new(self.host.driver(), sc)
  let page = ui.surface(
    sc,
    root,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      gap: 12.0,
      pad_t: 20.0,
      pad_r: 20.0,
      pad_b: 20.0,
      pad_l: 20.0,
    },
    paint=p => { ..@engine.PaintStyle::default(), bg: p.bg_surface, },
  )
  let cells = ui.grid(sc, page, 8, columns=4, gap=16.0)
  let tile = @engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(150.0))
  let caption = fn(i : Int32, text : String) {
    ui.text(
      sc,
      cells[i],
      () => text,
      size=12.0,
      color=p => p.text_muted,
      layout=@engine.LayoutStyle::default().with_h(Pt(36.0)),
    )
    |> ignore
  }
  ui.canvas(sc, cells[0], gradient, alt="A gradient with a hole", layout=tile)
  |> ignore
  caption(0, "Canvas")
  let show = fn(
    i : Int32,
    text : String,
    source : @signal.ImageSource,
    alt : String,
    fit : @widgets.ImageFit,
    radius : Float,
  ) {
    ui.image(sc, cells[i], () => source, alt~, fit~, radius~, layout=tile)
    |> ignore
    caption(i, text)
  }
  let landscape = @signal.ImageSource::Data("landscape", landscape_jpeg)
  let hill = "A hill under the sun"
  show(1, "PNG with alpha", Data("disc", soft_disc_png), "A disc", Contain, 0.0)
  show(2, "JPEG, Contain", landscape, hill, Contain, 0.0)
  show(3, "JPEG, Cover, rounded", landscape, hill, Cover, 24.0)
  show(4, "JPEG, Fill", landscape, hill, Fill, 0.0)
  show(5, "JPEG, Natural", landscape, hill, Natural, 0.0)
  show(6, "Animated GIF", Data("squares", squares_gif), "Squares", Contain, 8.0)
  show(
    7,
    "Not an image",
    Data("broken", b"not an image"),
    "Shown when it fails",
    Contain,
    8.0,
  )
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  self.build(root.scope(), root)
  0
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ImageDemo with fn close(_) {
  0
}

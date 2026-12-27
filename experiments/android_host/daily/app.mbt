///|
struct App {
  driver : @signal.SceneDriver
  mut layout : @engine.LayoutStyle
  mut ui : Mounted?
}

///|
fn page_layout() -> @engine.LayoutStyle {
  { ..@engine.LayoutStyle::default().with_h(Pt(0.0)), flex_grow: 1.0, }
}

///|
pub fn load() -> (App, @runtime_abi.RuntimeHost)? {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let app : App = { driver, layout: page_layout(), ui: None, }
  let runtime = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="daily@1", platform="android"),
  )
  guard runtime.load_static(app) == 0 else { return None }
  Some((app, runtime))
}

///|
pub fn App::driver(self : App) -> @signal.SceneDriver {
  self.driver
}

///|
pub fn App::insets(
  self : App,
  width_px~ : Int32,
  scale : Float,
  left : Int32,
  top : Int32,
  right : Int32,
  bottom : Int32,
) -> Unit {
  // The keyboard changes the bottom clip, never the page's horizontal budget.
  let margin = (Float::from_int(width_px) / scale / 50.0).clamp(
    min=4.0,
    max=12.0,
  )
  self.layout = {
    ..page_layout(),
    pad_l: Float::from_int(left) / scale + margin,
    pad_r: Float::from_int(right) / scale + margin,
    pad_t: Float::from_int(top) / scale + margin,
    pad_b: Float::from_int(bottom) / scale + margin,
  }
  if self.ui is Some(ui) {
    ui.page.write_layout(self.layout) |> ignore
  }
}

///|
pub fn App::scroll(self : App, delta_pt : Float) -> Bool {
  guard self.ui is Some(ui) else { return false }
  let view = ui.viewport
  let scene = view.scene()
  guard scene.scroll_offset_d(view.id()) is Some((_, y)) else { return false }
  scene.apply_scroll_request(view.id(), 0.0, y + delta_pt.to_double()) |> ignore
  true
}

///|
pub fn App::increment(self : App) -> Bool {
  guard self.ui is Some(ui) else { return false }
  ui.count.set(ui.count.get() + 1)
  true
}

///|
impl @runtime_abi.BundlePort for App with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispose(self, _) {
  self.ui = None
  0
}

///|
impl @runtime_abi.BundlePort for App with fn close(self) {
  self.ui = None
  0
}

///|
impl @runtime_abi.BundlePort for App with fn mount(self, _, _) {
  self.ui = mount_page(self.driver, self.layout)
  if self.ui is Some(_) {
    0
  } else {
    -1
  }
}

///|
pub fn App::scroll_view(self : App) -> @engine.StableId? {
  self.ui.map(ui => ui.viewport.id())
}

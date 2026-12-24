///|
/// One image in a browser. bench/web/verify_svg_images.mjs gives it files and reads the canvas
/// behind its surface.
let driver : @signal.SceneDriver = @signal.SceneDriver::new(
  @signal.Graph::new(),
  viewport_w=2000.0,
  viewport_h=2000.0,
)

///|
let root : @signal.NodeHandle = driver.mount_root(1UL).unwrap()

///|
let shown : @signal.Signal[(String, Bytes, Float)] = root
  .scope()
  .signal(("", b"", 1.0))

///|
let shaper : @engine.DeterministicMetricsShaper = @engine.DeterministicMetricsShaper::new()

///|
/// As the page does it when a web font has loaded.
#export_name("fonts_changed")
pub fn fonts_changed() -> Unit {
  ignore(shaper.bump_font_epoch())
}

///|
let status : () -> @signal.ImageStatus = {
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @web_core.WebPixelPort::new(),
        images=@web_core.WebImagePort::new(),
        outlines=@web_core.web_outlines,
      ),
    ),
  )
  let node = @signal.NodeHandle::box(root.scope(), driver.scene(), 2UL)
  root.append(node) |> ignore
  node.bind_layout(() => {
    let side = shown.get().2
    @engine.LayoutStyle::default().with_w(Pt(side)).with_h(Pt(side))
  })
  driver.bind_image(node, () => Data(shown.get().0, shown.get().1))
}

///|
#export_name("install")
pub fn install() -> Unit {
  @graphics.install_svg(driver) |> ignore
}

///|
#export_name("show")
pub fn show(name : String, file : String, side : Int32) -> Unit {
  shown.set((name, @utf8.encode(file), Float::from_int(side)))
}

///|
/// Draws a frame. 0 while there is something to do, then 1 for shown, 2 for too complex, 3 for not
/// installed and 4 for other failures.
#export_name("step")
pub fn step(ms : Int32) -> Int32 {
  driver.set_frame_time(ms.to_uint64())
  if driver.begin_frame_ext(
      2000.0,
      2000.0,
      1.0,
      @nb.Color::rgb(0, 0, 0),
      shaper,
    )
    is Staged(_) {
    driver.on_submit_result_ext(Accepted)
  }
  match status() {
    _ if driver.ext_needs_frame() || driver.needs_frame() => 0
    Loading(_) => 0
    Shown(_) => 1
    Failed(TooComplex(_)) => 2
    Failed(NotLoaded(_)) => 3
    Failed(_) => 4
  }
}

///|
#export_name("unsupported")
pub fn unsupported(file : String) -> String {
  @graphics.read_svg(driver, file).unsupported.join(",") catch {
    _ => "error"
  }
}

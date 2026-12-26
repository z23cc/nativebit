///|
let driver : @signal.SceneDriver = @signal.SceneDriver::new(
  @signal.Graph::new(),
)

///|
let ext : @signal.WorkbenchExt = @signal.WorkbenchExt::new(
  driver,
  host_caps=@web_core.web_host_caps,
  metrics_gen=() => 1U,
)

///|
let views : @signal.HostViews = ext
  .install_host_views(session=42UL, window=1UL)
  .unwrap()

///|
let root : @signal.NodeHandle = driver.mount_root(1UL).unwrap()

///|
let sc : @signal.Scope = root.scope().child()

///|
let pages : @web_signal.WebPages = @web_signal.WebPages::new()

///|
let page : @signal.WebPage = {
  let p = @signal.WebPage::new(sc, pages.web_port(sc), allow=(url, _) => {
    url.has_suffix("/home") || url.has_suffix("/jump")
  }).unwrap()
  views.host_view(
    sc,
    root,
    2UL,
    p.factory(),
    label="Help",
    layout=@engine.LayoutStyle::default().with_w(Pt(320)).with_h(Pt(220)),
  )
  |> ignore
  p
}

///|
/// A page of its own that runs no script.
let still : @signal.WebPage = {
  let p = @signal.WebPage::new(sc, pages.web_port(sc), scripts=false, allow=(
    _,
    _,
  ) => true).unwrap()
  views.host_view(
    sc,
    root,
    3UL,
    p.factory(),
    label="Still",
    layout=@engine.LayoutStyle::default().with_w(Pt(320)).with_h(Pt(10)),
  )
  |> ignore
  p
}

///|
#export_name("load_still")
pub fn load_still(url : String) -> Int32 {
  still.load(url).to_int()
}

///|
#export_name("loading_still")
pub fn loading_still() -> Int32 {
  still.state().loading.to_int()
}

///|
#export_name("load")
pub fn load(url : String) -> Int32 {
  page.load(url).to_int()
}

///|
#export_name("inline")
pub fn inline_doc(html : String) -> Int32 {
  page.inline_html(html).to_int()
}

///|
#export_name("unsupported")
pub fn unsupported() -> Int32 {
  let port = pages.web_port(sc)
  let caps = port.capabilities
  (!caps.controls_navigation &&
  !caps.reports_blocked_actions &&
  !caps.document_messages &&
  @signal.WebPage::new(sc, port, swipe=true) is Err(Unsupported) &&
  @signal.WebPage::new(sc, port, messages=true) is Err(Unsupported)).to_int()
}

///|
#export_name("nb_wb_web_loaded")
pub fn loaded(id : Int32, n : Int32) -> Unit {
  pages.loaded(id, n)
}

///|
#export_name("loading")
pub fn loading() -> Int32 {
  page.state().loading.to_int()
}

///|
#export_name("close")
pub fn close() -> Unit {
  sc.dispose()
}

///|
#export_name("step")
pub fn step() -> Int32 {
  guard driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=360,
      viewport_h=240,
      clear_color=@nb.Color::rgb(227, 238, 247),
      submit=_ => {
        let packet = driver.staged_ext_packet().unwrap()
        @web_signal.stage_host_views(views)
        @web_core.submit_frame(packet.base, packet.sidecar.unwrap_or([]))
      },
    )
    is Staged(result) else {
    return -1
  }
  @web_core.submit_code(Some(result))
}

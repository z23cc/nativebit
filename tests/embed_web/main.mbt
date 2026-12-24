///|
priv struct App {
  host : @runtime_abi.RuntimeHost
  ext : @signal.WorkbenchExt
  views : @signal.HostViews
  mut content : @signal.NodeHandle?
  mut buttons : Array[@signal.NodeHandle]
}

///|
let entry : @web_signal.SignalWebExtEntry[App] = {
  let e : @web_signal.SignalWebExtEntry[App] = @web_signal.SignalWebExtEntry::new(
    a => a.host,
    a => a.ext,
  )
  e.bind_host_views(a => a.views)
  e
}

///|
fn load_app() -> App raise {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    d,
    @runtime_abi.HostConfig::new(contract_version="views@1", platform="web"),
  )
  let ext = @signal.WorkbenchExt::new(d)
  let views = ext.install_host_views(session=1UL, window=1UL).unwrap()
  let app = { host, ext, views, content: None, buttons: [], }
  guard host.load_static(app) == 0 else { fail("mount failed") }
  app
}

///|
impl @runtime_abi.BundlePort for App with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  let sc = root.scope().child()
  let palette = if dark.val {
    @widgets.Palette::dark()
  } else {
    @widgets.Palette::light()
  }
  let ui = @widgets.Ui::new(self.host.driver(), sc, palette~)
  let card = ui.new_box(sc, 98UL, layout={
    ..@engine.LayoutStyle::default(),
    pad_l: 16,
    pad_r: 16,
    pad_t: 14,
    pad_b: 14,
    gap: 8,
    flex_shrink: 0,
  })
  card.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: palette.bg_elevated, })
  })
  root.append(card) |> ignore
  self.content = Some(card)
  let n = sc.signal(0)
  ui.text(
    sc,
    card,
    () => "How many days would you stay?",
    size=18,
    color=p => p.text_primary,
    wrap=true,
  )
  |> ignore
  let first = ui.button(
    sc,
    card,
    100UL,
    () => "Add a day",
    () => n.set(n.peek() + 1),
    primary=true,
  )
  let last = ui.button(sc, card, 101UL, () => "Reset", () => n.set(0))
  self.buttons = [first, last]
  ui.text(
    sc,
    card,
    () => {
      if n.get() == 0 {
        "Choose a length of stay."
      } else {
        "Days: " +
        n.get().to_string() +
        " · Pick a trail for each day, and leave an afternoon for the lake."
      }
    },
    size=16,
    color=p => p.text_primary,
    wrap=true,
  )
  |> ignore
  if requested.val != "" {
    ui.web_image(
      sc,
      card,
      Browser(self.views, @web_signal.web_image_factory),
      requested.val,
      alt="Shoreline",
      fit=Cover,
      layout=@engine.LayoutStyle::default().with_w(Pt(124)),
      placeholder=(scope, status) => {
        state.val = if status is Failed(_) { -1 } else { 1 }
        scope.on_cleanup(() => if state.val == 1 { state.val = 2 })
        ui.new_box(scope, 0UL)
      },
    )
    |> ignore
  }
  0
}

///|
let requested : Ref[String] = Ref("")

///|
let state : Ref[Int32] = Ref(0)

///|
#export_name("request")
pub fn request(url : String) -> Unit {
  requested.val = url
}

///|
#export_name("state")
pub fn state_now() -> Int32 {
  state.val
}

///|
let cycle : Ref[Bool] = Ref(false)

///|
#export_name("cycle")
pub fn oscillate() -> Unit {
  cycle.val = true
}

///|
#export_name("nb_wb_content_height")
pub fn height() -> Float {
  let node = entry.entry().app().unwrap().content.unwrap()
  if cycle.val {
    let (_, h) = entry.entry().app().unwrap().host.driver().viewport()
    return h + 12
  }
  node.scene().layout_rect(node.id()).unwrap().h
}

///|
#export_name("nb_wb_push_scroll")
pub fn wheel(
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Int32 {
  entry.entry().try_scroll(x, y, dx, dy, precise, phase, momentum, mods)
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
impl @runtime_abi.BundlePort for App with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn close(_) {
  0
}

///|
let dark : Ref[Bool] = Ref(false)

///|
#export_name("nb_wb_init")
pub fn nb_wb_init(
  w : Float,
  h : Float,
  scale : Float,
  mods : Int32,
  caps : Int32,
  theme : Int32,
) -> Int32 {
  dark.val = theme == 1
  entry.init(w, h, scale, mods, caps, load_app)
}

///|
#export_name("focused")
pub fn focused() -> Int32 {
  let a = entry.entry().app().unwrap()
  a.buttons
  .search_by(b => b.id() == a.host.driver().scene().focused_id())
  .unwrap_or(-1)
}

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  entry.entry().protocol_version(index)
}

///|
#export_name("nb_wb_input_settled")
pub fn nb_wb_input_settled() -> Int32 {
  entry.entry().input_settled()
}

///|
#export_name("nb_wb_sync_input")
pub fn nb_wb_sync_input(now_ms : Double) -> Int32 {
  entry.entry().sync_input(now_ms)
}

///|
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  entry.step(now_ms, vw, vh, dpr)
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  entry.needs_frame()
}

///|
#export_name("nb_wb_dispose")
pub fn nb_wb_dispose() -> Int32 {
  entry.dispose()
}

///|
#export_name("nb_wb_push_window_focus")
pub fn nb_wb_push_window_focus(focused : Int32) -> Unit {
  entry.entry().push_window_focus(focused != 0)
}

///|
let presses : Ref[Int32] = Ref(0)

///|
#export_name("downs")
pub fn downs() -> Int32 {
  presses.val
}

///|
#export_name("nb_wb_push_pointer")
pub fn nb_wb_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Unit {
  if phase == 0 {
    presses.val += 1
  }
  entry.entry().push_pointer(x, y, phase, button, mods, seq)
}

///|
#export_name("nb_wb_push_key")
pub fn nb_wb_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  entry
  .entry()
  .push_key(vk, mods, phase, composing, unmod_text, insert_text, id_lo, id_hi)
}

///|
#export_name("nb_wb_push_ax_action")
pub fn nb_wb_push_ax_action(
  action_kind : Int32,
  ax_rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  entry.entry().push_ax_action(action_kind, ax_rev, id_lo, id_hi, value)
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  entry.entry().font_ready()
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  entry.stat(kind)
}

///|
#export_name("nb_wb_view_input")
pub fn nb_wb_view_input(
  instance : UInt64,
  kind : Int32,
  x : Float,
  y : Float,
) -> Unit {
  if entry.entry().app() is Some(a) {
    a.views.native_input(instance, kind, x, y)
  }
}

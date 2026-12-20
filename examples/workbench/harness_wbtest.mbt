///|
/// A mounted workbench for a window of `width` by `height` points.
fn wbt_load(
  width~ : Float = 1080.0,
  height~ : Float = 700.0,
  host_caps~ : UInt32 = 0U,
  icon_port? : &@engine.IconPort,
  var_vl~ : Bool = false,
  unified_titlebar~ : Bool = true,
) -> Workbench raise {
  let wb = Workbench::load(
    platform="macos",
    width~,
    height~,
    host_caps~,
    icon_port?,
    var_vl~,
    unified_titlebar~,
  )
  wb_mount(wb.host())
  wb
}

///|
/// One frame of `wb` whose packets nobody draws.
fn[T : @engine.TextLayoutPort] wbt_frame(
  wb : Workbench,
  shaper : T,
  now_ns : UInt64,
  width~ : Float = 1080.0,
  height~ : Float = 700.0,
  scale~ : Float = 1.0,
) -> @engine.SubmitResult? {
  wb_submitted(
    wb_frame(
      wb.host(),
      shaper,
      now_ns,
      width,
      height,
      scale,
      submit=_ => Accepted,
      submit_ext=(_, _) => Accepted,
    ),
  )
}

///|
/// One frame of `wb` drawn into `target`.
fn[T : @engine.TextLayoutPort] wbt_gpu_frame(
  wb : Workbench,
  shaper : T,
  target : @macos_host.OffscreenTarget,
  now_ns : UInt64,
  width~ : Float = 1080.0,
  height~ : Float = 700.0,
  scale~ : Float = 2.0,
) -> @engine.SubmitResult? {
  wb_submitted(
    wb_offscreen_frame(wb.host(), shaper, target, now_ns, width, height, scale),
  )
}

///|
/// The IME discards the host was asked for since the last call (the `discard_ime` a window
/// carries out).
fn wbt_take_discards(wb : Workbench) -> Int32 {
  let mut n = 0
  for a in wb.host().take_platform_actions() {
    if a is DiscardIme(_) {
      n = n + 1
    }
  }
  n
}

///|
fn wbt_key(
  wb : Workbench,
  code : UInt32,
  mods~ : UInt32 = 0U,
  chars~ : String = "",
) -> Unit {
  wb.driver().push_host_key(Window, code, mods, chars~)
}

///|
fn wbt_click(
  wb : Workbench,
  x : Float,
  y : Float,
  now_ns : UInt64,
  seq : UInt32,
) -> Unit {
  let d = wb.driver()
  d.push_pointer(x, y, Down, now_ns~, seq_id=seq)
  d.push_pointer(x, y, Up, now_ns=now_ns + 1_000UL, seq_id=seq)
}

///|
/// Clicks the centre of the node keyed `key`.
fn wbt_click_key(
  wb : Workbench,
  key : UInt64,
  now_ns : UInt64,
  seq : UInt32,
) -> Unit raise {
  let scene = wb.driver().scene()
  guard scene.abs_rect(scene.find_unique_by_key(key)) is Some(r) else {
    fail("no laid-out node for key \{key}")
  }
  wbt_click(wb, r.x + r.w / 2.0, r.y + r.h / 2.0, now_ns, seq)
}

///|
fn wbt_needs_frame(wb : Workbench) -> Bool {
  let d = wb.driver()
  d.needs_frame() || d.ext_needs_frame()
}

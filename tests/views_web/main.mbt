///|
let driver : @signal.SceneDriver = @signal.SceneDriver::new(
  @signal.Graph::new(),
  viewport_w=480,
  viewport_h=300,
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
let root : @signal.NodeHandle = driver
  .mount_root(1UL, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    pad_l: 40,
    pad_t: 46,
  })
  .unwrap()

///|
fn size(w : Float, h : Float) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    flex_shrink: 0,
  }
}

///|
let sc : @signal.Scope = root.scope().child()

///|
let clip : @signal.NodeHandle = {
  let box = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    2UL,
    layout={ ..size(400, 200), overflow: Clip, direction: Column, },
    paint={ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(24), },
  )
  root.append(box) |> ignore
  driver.scene().set_control_flags(box.id(), @engine.ctrl_clip_rounded)
  |> ignore
  views.host_view(
    sc,
    box,
    3UL,
    @web_signal.web_view_factory(sc, "station"),
    label="Tide",
    layout=size(400, 400),
    radius=24,
  )
  |> ignore
  let menu = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    4UL,
    layout={ ..size(156, 108), direction: Column, },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgba(255, 255, 255, 210),
      radius: @nb.Corners::all(14),
    },
  )
  root.append(menu) |> ignore
  ext.bind_zoom(menu, () => (1, 220, -174))
  driver.on_drag(menu, _ => ()) |> ignore
  for i in 0..<3 {
    let bar = @signal.NodeHandle::box(
      sc,
      driver.scene(),
      5UL + i.to_uint64(),
      layout={
        ..size(if i == 0 { 76 } else { 105 }, 7),
        margin_l: 18,
        margin_t: 21,
      },
      paint={
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(23, 59, 87),
        radius: @nb.Corners::all(3),
      },
    )
    menu.append(bar) |> ignore
  }
  box
}

///|
fn publish(p : String, n : Int32) = "host" "publish_ax_snapshot"

///|
#export_name("step")
pub fn step(dpr : Float, offset : Float) -> Int32 {
  driver.scene().set_scroll_offset(clip.id(), 0, offset)
  // Simulate a caret blink without moving the host or its blockers.
  driver.scene().mark_dirty(@engine.dirty_paint)
  guard driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480,
      viewport_h=300,
      scale=dpr,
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
  if result is Accepted && driver.encode_ax_packet_v7(1U) is Some(ax) {
    publish(@web_core.pack_bytes_u16(ax), ax.length())
    driver.ax_published()
  }
  @web_core.submit_code(Some(result))
}

///|
#export_name("tab")
pub fn tab(back : Int32) -> Unit {
  views.tab(if back == 0 { Forward } else { Backward })
}

///|
#export_name("unmount")
pub fn unmount() -> Unit {
  sc.dispose()
}

///|
#export_name("hide")
pub fn hide(value : Int32) -> Unit {
  driver.set_occluded(value != 0)
}

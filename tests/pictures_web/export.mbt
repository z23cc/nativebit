///|
let driver : @signal.SceneDriver = @signal.SceneDriver::new(
  @signal.Graph::new(),
  viewport_w=100.0,
  viewport_h=80.0,
)

///|
let shaper : @web_core.WebTextShaper = @web_core.WebTextShaper::new()

///|
let root : @signal.NodeHandle = driver
  .mount_root(
    1UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(80)),
  )
  .unwrap()

///|
let changed : @signal.Signal[Bool] = root.scope().signal(false)

///|
fn at(x : Float, y : Float, w : Float, h : Float) -> @engine.LayoutStyle {
  @engine.LayoutStyle::default()
  .with_absolute(left=Pt(x), top=Pt(y))
  .with_w(Pt(w))
  .with_h(Pt(h))
}

///|
fn add(
  to : @signal.NodeHandle,
  key : UInt64,
  layout : @engine.LayoutStyle,
  bg : @nb.Color,
  radius~ : Float = 0,
  shadows~ : ReadOnlyArray[@engine.Shadow] = [],
) -> @signal.NodeHandle {
  let node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    key,
    layout~,
    paint={
      ..@engine.PaintStyle::default(),
      bg,
      radius: @nb.Corners::all(radius),
      shadows,
    },
  )
  to.append(node) |> ignore
  node
}

///|
/// 60 by 50 at (10, 10): a square with a shadow, a red one cut to a circle, a
/// half transparent picture, an icon and a line of text. A bar of the window
/// lies on its lower edge.
let card : @signal.NodeHandle = {
  let icons = @web_core.WebIconPort::new()
  // The left half.
  icons.register_raw_r8(
    7UL,
    12,
    12,
    Bytes::makei(144, i => if i % 12 < 6 { b'\xff' } else { b'\x00' }),
  )
  |> ignore
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@web_core.WebPixelPort::new(), icons~)),
  )
  let none = @nb.Color::transparent()
  let black = @nb.Color::rgb(0, 0, 0)
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(255, 255, 255), })
  })
  let card = add(root, 2UL, at(10, 10, 60, 50), none)
  add(card, 3UL, at(6, 4, 16, 16), @nb.Color::rgb(0, 160, 0), shadows=[
    @engine.Shadow::new(black, blur_pt=6.0),
  ])
  |> ignore
  let circle = add(
    card,
    4UL,
    { ..at(32, 4, 20, 20), overflow: Clip, },
    none,
    radius=10,
  )
  circle.bind_control_flags(() => @engine.ctrl_clip_rounded)
  let red = add(circle, 5UL, at(0, 0, 20, 20), none)
  red.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: if changed.get() {
        @nb.Color::rgb(255, 200, 0)
      } else {
        @nb.Color::rgb(255, 0, 0)
      },
    })
  })
  let picture = add(card, 6UL, at(6, 28, 12, 12), none)
  driver.bind_canvas(picture, size => {
    let out = size.buffer()
    for y in 0..<size.height_px() {
      for x in 0..<size.width_px() {
        out.set(x, y, @nb.Color::rgba(0, 0, 255, 128))
      }
    }
    out
  })
  let icon = add(card, 7UL, at(22, 28, 12, 12), none)
  driver.surface_ext().bind_icon(icon, () => Some((RawR8(7UL), black)))
  let text = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    8UL,
    "\u{2588}",
    style={
      ..@engine.TextStyle::default(),
      font_size_pt: 14,
      color: @nb.Color::rgb(160, 0, 200),
    },
    layout=at(38, 26, 20, 18),
  )
  card.append(text) |> ignore
  driver.bind_text_shadows(text, () => {
    [@engine.Shadow::new(@nb.Color::rgb(0, 0, 255), offset_x_pt=-5.0)]
  })
  |> ignore
  add(root, 9UL, at(0, 56, 100, 8), black) |> ignore
  card
}

///|
/// Draws a frame of the window, 0 when it is on the page.
#export_name("step")
pub fn step(change : Bool) -> Int32 {
  changed.set(change)
  driver.scene().mark_dirty(@engine.dirty_paint)
  guard driver.begin_frame_ext(
      100.0,
      80.0,
      1.0,
      @nb.Color::rgb(255, 255, 255),
      shaper,
    )
    is Staged(_) else {
    return -1
  }
  let result = match driver.staged_ext_packet() {
    Some({ base, sidecar, .. }) =>
      @web_core.submit_frame(base, sidecar.unwrap_or([]))
    None => @web_core.submit_frame(driver.staged_packet().unwrap(), [])
  }
  driver.on_submit_result_ext(result)
  if result is Accepted {
    0
  } else {
    1
  }
}

///|
/// The card as premultiplied BGRA, or the error.
#export_name("export")
pub fn export_card(scale : Float) -> String {
  match
    card.capture(
      reader=@web_core.node_reader(caps=driver.surface_ext().effective_caps()),
      scale~,
    ) {
    Ok(p) => @web_core.pack_bytes_u16(p.pixels)
    Err(error) => @debug.to_string(error)
  }
}

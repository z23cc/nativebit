///|
fn picture_group(
  backend : @signal_desktop.HeadlessWindows,
) -> @signal_desktop.SignalWindowGroup {
  @signal_desktop.SignalWindowGroup::new(create=req => backend.create(req), cancel_quit=_ => {
    ()
  })
}

///|
test "a plain headless window sends only base packets and stays idle" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = picture_group(backend)
  group.turn(m => {
    let id = m.open(one_text)
    let win = backend.window(id).unwrap()
    let host = m.host(id).unwrap()
    let count = win.submits()
    assert_true(count > 0)
    for _ in 0..<5 {
      group.step_all()
    }
    assert_eq(win.submits(), count)
    assert_eq(win.ext_submits(), 0)
    assert_false(win.frame_demand())
    assert_false(host.needs_frame())
    assert_true(host.host().driver().frame_ext_hook() is None)
    assert_true(m.close(id))
  })
  group.flush()
}

///|
test "ordinary windows can bind icons and draw canvases, then close with a decode pending" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = picture_group(backend)
  let icons = backend.icons()
  assert_true(icons.register_raw_r8(7UL, 4, 4, Bytes::make(16, b'\xff')))
  group.turn(m => {
    let id = m.open(one_text)
    let driver = m.host(id).unwrap().host().driver()
    let root = driver.root().unwrap()
    let layout = @engine.LayoutStyle::default()
      .with_w(Pt(16.0))
      .with_h(Pt(16.0))
    let icon = @signal.NodeHandle::box(
      root.scope(),
      driver.scene(),
      20UL,
      layout~,
    )
    assert_true(root.append(icon))
    driver
    .surface_ext()
    .bind_icon(icon, () => Some((RawR8(7UL), @nb.Color::rgb(255, 0, 0))))
    group.step_all()
    assert_true(backend.window(id).unwrap().ext_submits() > 0)
    assert_eq(icons.live_icon_count(), 1)
    let canvas = driver.canvas(
      root.scope(),
      21UL,
      size => size.buffer(),
      layout~,
    )
    assert_true(root.append(canvas))
    let image = @signal.NodeHandle::box(
      root.scope(),
      driver.scene(),
      22UL,
      layout~,
    )
    assert_true(root.append(image))
    backend.images().hold()
    driver.bind_image(image, () => Data("pending", window_png)) |> ignore
    group.step_all()
    assert_eq(
      (backend.pixels().live_count(), backend.images().open_count()),
      (1, 1),
    )
    assert_true(m.close(id))
  })
  group.flush()
  assert_eq(
    (backend.pixels().live_count(), backend.images().open_count()),
    (0, 0),
  )
  assert_eq(icons.live_icon_count(), 0)
}

///|
let window_png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x08\x00\x00\x00\x04"

///|
test "either window can close first while a shared picture remains usable and replaceable" {
  for close_first in [0, 1] {
    let backend = @signal_desktop.HeadlessWindows::new()
    let group = picture_group(backend)
    let cache = @signal.ImageCache::new()
    cache.put("logo", window_png)
    let ids = []
    let surfaces : Array[() -> @engine.SurfaceRef] = []
    let statuses : Array[() -> @signal.ImageStatus] = []
    backend.images().hold()
    group.turn(m => {
      for _ in 0..<2 {
        let id = m.open(one_text)
        ids.push(id)
        let driver = m.host(id).unwrap().host().driver()
        let root = driver.root().unwrap()
        let node = @signal.NodeHandle::box(
          root.scope(),
          driver.scene(),
          21UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(32.0))
            .with_h(Pt(16.0)),
        )
        assert_true(root.append(node))
        statuses.push(driver.bind_image(node, () => Key("logo"), cache~))
        surfaces.push(() => {
          driver.scene().node_surface(node.id()).unwrap().surface
        })
      }
    })
    group.step_all()
    assert_eq(
      (backend.images().decode_count(), backend.images().open_count()),
      (1, 1),
    )
    backend.images().finish()
    for _ in 0..<3 {
      group.step_all()
    }
    assert_eq(backend.images().decode_count(), 1)
    assert_eq(backend.pixels().live_count(), 1)
    assert_eq(surfaces[0](), surfaces[1]())
    let original = surfaces[0]()
    let remaining = 1 - close_first
    group.turn(m => assert_true(m.close(ids[close_first])))
    group.flush()
    group.step_all()
    assert_eq(group.live_count(), 1)
    assert_eq(surfaces[remaining](), original)
    assert_true(backend.pixels().pixel(original, 0, 0) is Some(_))
    cache.put("logo", window_png[:23].to_owned() + b"\x06")
    for _ in 0..<3 {
      group.step_all()
    }
    assert_eq(
      statuses[remaining](),
      Shown({ width_px: 8, height_px: 6, frames: 1, }),
    )
    assert_eq(backend.images().decode_count(), 2)
    assert_eq(backend.pixels().live_count(), 1)
    assert_true(backend.pixels().pixel(surfaces[remaining](), 7, 5) is Some(_))
    group.turn(m => assert_true(m.close(ids[remaining])))
    group.flush()
    assert_eq(
      (backend.images().open_count(), backend.pixels().live_count()),
      (0, 0),
    )
  }
}

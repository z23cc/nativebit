///|
test "qr and bar codes expose only the app's label to the screen reader" {
  let f = fx()
  f.ui.qr_code(
    f.scope,
    f.root,
    () => "https://example.org/nativebit",
    label="Link to the NativeBit page",
  )
  |> ignore
  let bars = @codes.ean13("590123412345") catch {
    _ => @codes.code128("5901234123457") catch { _ => abort("known-good code") }
  }
  f.ui.bar_code(f.scope, f.root, () => bars, label="Article number") |> ignore
  let labels = f.ax().map(r => r.label).filter(s => !s.is_empty())
  assert_eq(labels, ["Link to the NativeBit page", "Article number"])
}

///|
test "qr code follows its text" {
  let f = fx()
  let text = f.scope.signal("HELLO")
  let node = f.ui.qr_code(
    f.scope,
    f.root,
    () => text.get(),
    label="Code",
    key=7UL,
  )
  text.set("HELLO WORLD, THIS IS LONGER")
  let labels = f.ax().map(r => r.label).filter(s => !s.is_empty())
  assert_eq(labels, ["Code"])
  ignore(node)
}

///|
test "codes are dark on a light ground in both themes" {
  for palette in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    let f = fx(palette~)
    let pixels = @engine.MockPixelPort::new(scale=1.0)
    f.driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
    let node = f.ui.qr_code(
      f.scope,
      f.root,
      () => "HELLO WORLD",
      label="Code",
      key=11UL,
    )
    let bars = @codes.ean13("590123412345") catch {
      _ => abort("known-good code")
    }
    let bar_node = f.ui.bar_code(
      f.scope,
      f.root,
      () => bars,
      label="Article",
      key=12UL,
    )
    f.picture_frames()
    let qr_surface = f.scene().node_surface(node.id()).unwrap().surface
    // The quiet zone is light and a finder module is dark, in both.
    let (r, g, b, _) = pixels.pixel(qr_surface, 2, 2).unwrap()
    assert_true(r.to_int() > 200 && g.to_int() > 200 && b.to_int() > 200)
    let mut dark_seen = false
    for y in 20..<60 {
      for x in 20..<60 {
        if pixels.pixel(qr_surface, x, y) is Some((r, _, _, _)) &&
          r.to_int() < 60 {
          dark_seen = true
        }
      }
    }
    assert_true(dark_seen)
    // Bars run the whole height: dark near the top, too.
    let bar_surface = f.scene().node_surface(bar_node.id()).unwrap().surface
    let mut top_dark = false
    for x in 0..<400 {
      if pixels.pixel(bar_surface, x, 2) is Some((r, _, _, _)) &&
        r.to_int() < 60 {
        top_dark = true
      }
    }
    assert_true(top_dark)
  }
}

///|
test "a box too small for one pixel per module shows the ground only" {
  let f = fx()
  let pixels = @engine.MockPixelPort::new(scale=1.0)
  f.driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let node = f.ui.qr_code(
    f.scope,
    f.root,
    () => "HELLO WORLD, THIS NEEDS ROOM",
    label="Code",
    size_pt=20.0,
    key=13UL,
  )
  f.picture_frames()
  let surface = f.scene().node_surface(node.id()).unwrap().surface
  for y in 0..<20 {
    for x in 0..<20 {
      let (r, _, _, _) = pixels.pixel(surface, x, y).unwrap()
      assert_true(r.to_int() > 200)
    }
  }
}

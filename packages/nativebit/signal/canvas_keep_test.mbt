///|
test "a clipped canvas only redraws and replaces its buffer when keep is false" {
  for keep in [false, true] {
    let (driver, root, pixels) = canvas_window()
    driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
    let clip = picture_scroller(driver, root)
    let node = @signal.NodeHandle::box(root.scope(), driver.scene(), 12UL, layout={
      ..canvas_box(40.0, 20.0),
      flex_shrink: 0.0,
    })
    let buffers = []
    let paint = root.scope().signal(0)
    driver.bind_canvas(
      node,
      size => {
        paint.get() |> ignore
        let b = size.buffer()
        buffers.push(b.pixels)
        b
      },
      keep~,
    )
    assert_true(clip.append(node))
    let scroll = y => {
      driver.scene().set_scroll_offset(clip.id(), 0.0, y)
      canvas_frame(driver) |> ignore
      canvas_frame(driver) |> ignore
    }
    canvas_frame(driver) |> ignore
    scroll(20.0)
    assert_eq(pixels.live_count(), 1)
    assert_eq(buffers.length(), 1)
    scroll(0.0)
    assert_eq(pixels.live_count(), if keep { 1 } else { 0 })
    scroll(20.0)
    assert_eq(buffers.length(), if keep { 1 } else { 2 })
    if keep {
      paint.set(1)
      canvas_frame(driver) |> ignore
    }
    assert_eq(pixels.upload_count(), 2)
    assert_eq(physical_equal(buffers[0], buffers[1]), keep)
  }
}

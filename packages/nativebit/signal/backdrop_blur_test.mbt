///|
test "a system set to less transparency gets the flat box, for as long as it is set" {
  let (driver, root, port) = canvas_window()
  let less = Ref(false)
  let asked = Ref(0)
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(port, caps=383U, reduced_transparency=() => {
        asked.val += 1
        less.val
      }),
    ),
  )
  let ext = driver.surface_ext()
  let node = @signal.NodeHandle::box(root.scope().child(), root.scene(), 12UL)
  assert_true(root.append(node))
  let paint = root
    .scope()
    .signal({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(9, 9, 9), })
  node.bind_paint(() => Some(paint.get()))
  node.bind_layout(() => canvas_box(40, 20))
  let caps = () => {
    assert_true(canvas_frame(driver) is Staged(_))
    ext.last_accepted().unwrap().2
  }
  canvas_frame(driver) |> ignore
  // A window without a blur never asks the system.
  assert_eq(asked.val, 0)
  paint.set({ ..paint.get(), backdrop_blur_pt: 4, })
  assert_eq(caps(), 64U)
  assert_eq(driver.blur_cost().drawn, 1)
  // An idle window stays idle.
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
  // The setting alone asks for the one frame it changes.
  for case in [(true, 0U, 0), (false, 64U, 1)] {
    let (setting, needed, drawn) = case
    less.val = setting
    assert_true(driver.ext_needs_frame())
    assert_eq(caps(), needed)
    assert_eq(driver.blur_cost().drawn, drawn)
    assert_false(driver.needs_frame() || driver.ext_needs_frame())
  }
  assert_eq(ext.effective_caps(), 383U)
  // Nor does it keep a window awake whose last blur is gone.
  less.val = true
  assert_eq(caps(), 0U)
  paint.set({ ..paint.get(), backdrop_blur_pt: 0, })
  assert_true(canvas_frame(driver) is Staged(_))
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
}

///|
/// The pixels of a picture are written after the frame that names it is encoded.
test "a picture that moves behind a blur has it drawn in the frame that shows the new pixels" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, caps=383U)))
  let box = (key : UInt64) => {
    @signal.NodeHandle::box(
      root.scope(),
      root.scene(),
      key,
      layout=canvas_box(40, 20),
    )
  }
  let (picture, panel) = (box(7UL), box(8UL))
  assert_true(root.append(picture))
  assert_true(picture.append(panel))
  let tint = root.scope().signal(@nb.Color::rgba(255, 255, 255, 99))
  panel.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      backdrop_blur_pt: 4,
      backdrop_tint: tint.get(),
    })
  })
  driver.bind_canvas(picture, size => size.buffer(), loop_ms=1000UL)
  loop_at(driver, 1000UL) |> ignore
  let mut uploads = port.upload_count()
  for i in 1UL..<=30UL {
    loop_at(driver, 1000UL + 40UL * i) |> ignore
    assert_true(port.upload_count() > uploads)
    uploads = port.upload_count()
    assert_eq((driver.blur_cost().drawn, driver.blur_cost().reused), (1, 0))
    // Between two steps of the loop the pixels stay, and so does the blur.
    tint.set(@nb.Color::rgba(255, 255, 255, 100 + i.to_int()))
    loop_at(driver, 1000UL + 40UL * i) |> ignore
    assert_eq(port.upload_count(), uploads)
    assert_eq((driver.blur_cost().drawn, driver.blur_cost().reused), (0, 1))
  }
}

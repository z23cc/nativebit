///|
fn blur_card(root : @signal.NodeHandle) -> @signal.NodeHandle raise {
  let node = @signal.NodeHandle::box(
    root.scope().child(),
    root.scene(),
    13UL,
    layout=canvas_box(40, 20),
    paint={ ..@engine.PaintStyle::default(), backdrop_blur_pt: 4, },
  )
  assert_true(root.append(node))
  node
}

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
/// Only a surface host answers the setting of the system.
test "a window without a surface host does not blur" {
  let (driver, root, port) = canvas_window()
  let ext = @signal.WorkbenchExt::new(driver, host_caps=383U)
  assert_true(ext.install())
  blur_card(root) |> ignore
  let caps = () => {
    assert_true(canvas_frame(driver) is Staged(_))
    ext.last_accepted().unwrap().2
  }
  assert_eq(caps(), 0U)
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  assert_eq(caps(), 64U)
}

///|
test "a window whose device was replaced takes what the new one can do" {
  let (driver, root, port) = canvas_window()
  let now = Ref(383U)
  let asked = Ref(0)
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(port, caps=383U, caps_now=() => {
        asked.val += 1
        now.val
      }),
    ),
  )
  let ext = driver.surface_ext()
  canvas_frame(driver) |> ignore
  assert_eq(asked.val, 0)
  blur_card(root) |> ignore
  // No capability at all is a device that is gone, not another kind of one.
  for case in [(383U, 383U), (319U, 319U), (0U, 319U), (383U, 383U)] {
    let (answer, caps) = case
    now.val = answer
    assert_true(
      driver.needs_frame() || driver.ext_needs_frame() || answer == 0U,
    )
    canvas_frame(driver) |> ignore
    assert_eq(ext.effective_caps(), caps)
    assert_eq(ext.last_accepted().unwrap().2, caps & 64U)
    assert_false(driver.needs_frame() || driver.ext_needs_frame())
  }
}

///|
/// Something else that moves asks for the frame, so nobody looks at the surface for one.
test "a surface behind a blur is read when the frame is made" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let ext = driver.surface_ext()
  let surface = @engine.PixelPort::create(port, 40, 20).unwrap()
  let picture = @signal.NodeHandle::box(
    root.scope(),
    root.scene(),
    2UL,
    layout=canvas_box(40, 20),
  )
  assert_true(root.append(picture))
  ext.bind_surface(picture, () => {
    Some({ surface, fit: Stretch, straight_alpha: true, })
  })
  blur_card(picture) |> ignore
  let fill = moving_card(root)
  assert_true(ext.loop_fill_phase(fill, from=0, to=1, period_ms=1000UL))
  canvas_frame(driver) |> ignore
  for i in 1UL..<=6UL {
    driver.set_frame_time_ns(10_000_000UL * i)
    let moved = i % 2UL == 1UL
    if moved {
      let pixel : FixedArray[Byte] = [
        i.to_int().to_byte(),
        b'\x00',
        b'\x00',
        b'\xFF',
      ]
      assert_true(
        @engine.PixelPort::upload(
          port,
          surface,
          { x: 0, y: 0, w: 1, h: 1, },
          pixel,
          offset=0,
          stride=4,
        ),
      )
    }
    assert_true(driver.ext_needs_frame())
    assert_true(canvas_frame(driver) is Staged(_))
    assert_eq(driver.blur_cost().drawn, moved.to_int())
  }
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

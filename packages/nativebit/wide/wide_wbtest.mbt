///|
test "Display P3 red, negative lobes, subnormal, extended and nonfinite" {
  let red = LinearColor::p3(1, 0, 0)
  assert_true((red.r - 1.22494).abs() < 0.00001 && red.g < 0 && red.b < 0)
  for x in ([0.0, 4.0, -0.25, 65504, 0.000000059604644775390625] : Array[Float]) {
    assert_eq(unhalf(half(x)), x)
  }
  assert_eq(half(0.0F / 0.0F), 0)
  assert_true(Pixels::new(4096, 4097) is None)
  let p = Pixels::new(1, 1).unwrap()
  p.set(0, 0, LinearColor::linear(4, -1, 2, alpha=0.25))
  assert_eq(p.data, [0x3c00, 0xb400, 0x3800, 0x3400])
}

///|
test "probe moves, throttles and restores, missing values and dispose" {
  let graph = @signal.Graph::new()
  let d = @signal.SceneDriver::new(graph)
  let sc = d.root_scope().child()
  let mode = sc.signal(Mode::Hdr)
  let mut level = 4.0F
  let mut requested = 0
  let f : @signal.WidePort = {
    probe: m => {
      requested = m
      [Float::from_int(m), 1, level, 4, -1, 1, 0]
    },
    upload: (_, _, _) => 0UL,
  }
  d.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), wide=f)),
  )
  let display = request(d, sc, () => mode.get())
  graph.flush() |> ignore
  assert_eq(display().active, Hdr)
  assert_eq(display().headroom, Some(4.0F))
  assert_true(display().white_nits is None)
  for v in ([1, 4] : Array[Float]) {
    level = v
    mode.set(if v == 1 { Wide } else { Hdr })
    graph.flush() |> ignore
    assert_eq(display().headroom, Some(v))
  }
  sc.dispose()
  assert_eq(requested, 0)
  assert_eq(report(Hdr, FixedArray::make(7, -1.0F)).gamut, Unknown)
}

///|
test "upload after mount, SDR fallback, reuse, device loss, detach" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=32,
    viewport_h=32,
  )
  let parent = d.mount_root(1UL).unwrap()
  let root = @signal.NodeHandle::box(
    parent.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(20)).with_h(Pt(20)),
  )
  assert_true(parent.append(root))
  let p = @engine.MockPixelPort::new()
  fill(d, root, () => LinearColor::p3(1, 0, 0))
  d.set_surface_host(Some(@signal.SurfaceHost::new(p)))
  fn frame() {
    if d.begin_frame_ext(
        32,
        32,
        1,
        @nb.Color::rgb(0, 0, 0),
        @engine.DeterministicMetricsShaper::new(),
      )
      is Staged(_) {
      d.on_submit_result_ext(Accepted)
    }
  }
  frame()
  let spec = d.scene().node_surface(root.id()).unwrap()
  assert_true(spec.straight_alpha)
  assert_eq(
    p.pixel(spec.surface, 0, 0),
    Some((b'\x00', b'\x00', b'\xff', b'\xff')),
  )
  frame()
  assert_eq(p.create_count(), 1)
  p.lose_device()
  d.scene().mark_dirty(@engine.dirty_paint)
  frame()
  assert_eq(p.create_count(), 2)
  d.set_surface_host(None)
  assert_eq(p.live_count(), 0)
}

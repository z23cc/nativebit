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

///|
test "decode slices, publish once between turns, cancel before and during decode" {
  let bytes = @base64.decode_lossy(
    "di8xAQIAAABjaGFubmVscwBjaGxpc3QANwAAAEIAAQAAAAAAAAABAAAAAQAAAEcAAQAAAAAAAAABAAAAAQAAAFIAAQAAAAAAAAABAAAAAQAAAABjb21wcmVzc2lvbgBjb21wcmVzc2lvbgABAAAAA2RhdGFXaW5kb3cAYm94MmkAEAAAAAAAAAAAAAAAfwAAAC8AAABkaXNwbGF5V2luZG93AGJveDJpABAAAAAAAAAAAAAAAH8AAAAvAAAAbGluZU9yZGVyAGxpbmVPcmRlcgABAAAAAHBpeGVsQXNwZWN0UmF0aW8AZmxvYXQABAAAAAAAgD9zY3JlZW5XaW5kb3dDZW50ZXIAdjJmAAgAAAAAAAAAAAAAAHNjcmVlbldpbmRvd1dpZHRoAGZsb2F0AAQAAAAAAIA/AFEBAAAAAAAA5gEAAAAAAAB7AgAAAAAAAAAAAACNAAAAeF7t0rENAkEUQ0GKpARKoAACyqBYYm/ixCLgZrInOdmvvb0AAAAAAIB/8zn6/eN+HN32634e3fbrvh/d9ut2/9T263b/1Pbrdv/U9ut2/9T263b/1Pbrdv/U9ut2/9T263b/1Pbrdv/U9ut2/9T263b/1Pbrvvr7/b/U9ut2/9T263b/1Pbr/gJhhgEhEAAAAI0AAAB4Xu3SsQ0CMBRDQYZkBEZgAArGYFhqp3FjgQR33ZPc5CuXBwAAAAAA8GteRz8/3Pej237d16Pbft23o9t+3e6f2n7d7p/aft3un9p+3e6f2n7d7p/aft3un9p+3f9+/39/v/+X2n7d7p/aft3un9p+3e6f2n7d7p/aft3un9p+3e6f2n7d377/G2GGASEgAAAAjAAAAHhe7dCxCUJBFERRi7QES7AAA8uxSOPZZJLBD3JOdmHgsXt7AQAAAAAA/+Zz9PvHfT+67df9OLrt1/08uu3X7f9T26/b/6e2X7f/T22/7qvf735q+3W7n9p+3e6ntl+3+6nt1+1+avt1u5/aft3up7Zft/up7dftfmr7dbuf2n7d7qe2X/fV978hlQEx",
  )
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=80,
    viewport_h=80,
  )
  let root = d.mount_root(1UL).unwrap()
  d.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
  )
  fn tick() {
    if d.begin_frame_ext(
        80,
        80,
        1,
        @nb.Color::rgb(0, 0, 0),
        @engine.DeterministicMetricsShaper::new(),
      )
      is Staged(_) {
      d.on_submit_result_ext(Accepted)
    }
  }
  let mut clock = 0.0
  let mut result = None
  let mut count = 0
  fn schedule(sc : @signal.Scope) {
    load_exr(
      d,
      sc,
      bytes,
      v => {
        count += 1
        result = Some(v)
      },
      now_us=() => {
        clock += 2000
        clock
      },
    )
  }
  let gone = root.scope().child()
  schedule(gone)
  gone.dispose()
  schedule(gone)
  let stop = root.scope().child()
  schedule(stop)
  tick()
  stop.dispose()
  schedule(root.scope())
  tick()
  assert_eq(count, 0)
  let mut n = 0
  while count == 0 && n < 100 {
    assert_true(d.ext_needs_frame())
    tick()
    n += 1
  }
  tick()
  assert_true(n >= 6)
  assert_eq(count, 1)
  guard result is Some(Ok(f)) else { fail("no image") }
  assert_eq(f.image.pixel(127, 0), Some((8.0F, 0.5F, 0.5F, 1.0F)))
  assert_eq(unhalf(f.pixels.data[127 * 4]), 8.0F)
  assert_eq(f.image.pixel(128, 0), None)
  assert_eq(f.image.pixel(0, 47), Some((0.0625F, 0.0625F, 0.0625F, 1.0F)))
}

///|
test "P3 primaries become extended linear sRGB; singular primaries fail" {
  let m = primaries([0.68, 0.32, 0.265, 0.69, 0.15, 0.06, 0.3127, 0.329])
  let red = LinearColor::p3(1, 0, 0)
  assert_true((m[0] - red.r).abs() < 0.00001 && (m[1] - red.g).abs() < 0.00001)
  assert_true(
    (Some(primaries(FixedArray::make(8, 0.0F))) catch { _ => None }) is None,
  )
}

///|
test "tone animates one resident surface between smoothing and picture filters" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=64,
    viewport_h=64,
  )
  let root = d.mount_root(1UL).unwrap()
  let scene = d.scene()
  let node = @signal.NodeHandle::box(
    root.scope(),
    scene,
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(20)).with_h(Pt(20)),
  )
  assert_true(root.append(node))
  let p = @engine.MockPixelPort::new()
  d.set_surface_host(Some(@signal.SurfaceHost::new(p)))
  fill(d, node, () => LinearColor::linear(4, 4, 4))
  assert_true(scene.set_corner_smoothing(node.id(), 0.5))
  assert_true(
    scene.set_group(node.id(), @engine.Group::new(filters=[Invert(0.25)])),
  )
  assert_false(scene.set_tone(node.id(), 25, Raw))
  assert_false(scene.set_tone(node.id(), 0.0F / 0.0F, Aces))
  for gain in ([-4.0F, 1.0F, 24.0F] : Array[Float]) {
    assert_true(scene.set_tone(node.id(), gain, Reinhard))
    assert_true(
      d.begin_frame_ext(
        64,
        64,
        1,
        @nb.Color::rgb(0, 0, 0),
        @engine.DeterministicMetricsShaper::new(),
      )
      is Staged(_),
    )
    let packet = d.staged_ext_packet().unwrap()
    let side = packet.sidecar.unwrap()
    ignore(@engine.decode_sidecar_ext(packet.base, side, packet.required_caps))
    let end = side.length()
    assert_eq(side[end - 92], b'\x02')
    assert_eq(side[end - 60], b'\x09')
    assert_eq(side[end - 56], b'\x01')
    assert_eq(side[end - 28], b'\x03')
    for swap in [true, false] {
      let bad = side.copy()
      if swap {
        for i in (end - 32)..<end {
          bad[i] = side[i - 32]
          bad[i - 32] = side[i]
        }
      } else {
        bad[end - 41] = b'\x7f'
      }
      assert_true(
        (Some(
          @engine.decode_sidecar_ext(packet.base, bad, packet.required_caps),
        ) catch {
          _ => None
        })
        is None,
      )
    }
    d.on_submit_result_ext(Accepted)
  }
  assert_eq(p.create_count(), 1)
}

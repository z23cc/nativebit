///|
test "a revision key goes with its surface, though nobody polls" {
  let d = SceneDriver::new(Graph::new(), viewport_w=300, viewport_h=200)
  let root = d.mount_root(1UL).unwrap()
  let port = @engine.MockPixelPort::new()
  d.set_surface_host(Some(SurfaceHost::new(port)))
  let ext = d.surface_ext()
  let layout = @engine.LayoutStyle::default().with_w(Pt(12)).with_h(Pt(12))
  let show = root.scope().signal(true)
  for key in [2UL, 3UL] {
    let node = NodeHandle::box(root.scope(), d.scene(), key, layout~)
    assert_true(root.append(node))
    d.bind_canvas(node, size => size.buffer(), loop_ms=1000UL, keep=key == 2UL)
    if key == 3UL {
      node.bind_paint(() => {
        Some({
          ..@engine.PaintStyle::default(),
          opacity: if show.get() {
            1.0
          } else {
            0.0
          },
        })
      })
    }
  }
  let frame = (i : Int32) => {
    show.set(i % 2 == 1)
    d.set_frame_time_ns(i.to_uint64() * 40_000_000UL)
    // One reason for a frame is enough: a page then asks for no other.
    let shaper = @engine.DeterministicMetricsShaper::new()
    let clear = @nb.Color::rgb(0, 0, 0)
    if d.begin_frame_ext(300, 200, 1, clear, shaper) is Staged(_) {
      d.on_submit_result_ext(Accepted)
    }
  }
  for i in 1..<=200 {
    frame(i)
    assert_eq(ext.surface_revs.length(), port.live_count())
  }
  assert_eq(port.live_count(), 1)
  // A lost device has every surface made again.
  port.lose_device()
  frame(201)
  assert_eq((ext.surface_revs.length(), port.live_count()), (2, 2))
  d.set_surface_host(None)
  assert_eq((ext.surface_revs.length(), port.live_count()), (0, 0))
}

///|
test "a node that stops showing a shared image leaves the other one's key" {
  let d = SceneDriver::new(Graph::new(), viewport_w=300, viewport_h=200)
  let root = d.mount_root(1UL).unwrap()
  let port = @engine.MockPixelPort::new()
  let images = @engine.MockImagePort::new()
  d.set_surface_host(Some(SurfaceHost::new(port, images~)))
  let ext = d.surface_ext()
  let cache = ImageCache::new(budget_bytes=0L)
  let frame = b"\x2c\x00\x00\x00\x00\x02\x00\x01\x00\x00\x02\x02\x04\x0a\x00"
  let gif = b"GIF89a\x02\x00\x01\x00\x00\x00\x00" + frame + b"\x3b"
  let layout = @engine.LayoutStyle::default().with_w(Pt(8)).with_h(Pt(4))
  let scopes = [2UL, 3UL].map(key => {
    let scope = root.scope().child()
    let node = NodeHandle::box(scope, d.scene(), key, layout~)
    root.append(node) |> ignore
    d.bind_image(node, () => Data("gif", gif), cache~) |> ignore
    scope
  })
  let settle = () => {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let mut frames = 0
    while frames < 9 && (d.needs_frame() || d.ext_needs_frame()) {
      if d.begin_frame_ext(300, 200, 1, @nb.Color::rgb(0, 0, 0), shaper)
        is Staged(_) {
        d.on_submit_result_ext(Accepted)
      }
      frames += 1
    }
    frames
  }
  assert_true(settle() < 9)
  assert_eq((ext.surface_revs.length(), port.live_count()), (1, 1))
  scopes[0].dispose()
  assert_eq(settle(), 1)
  assert_eq((ext.surface_revs.length(), port.live_count()), (1, 1))
  scopes[1].dispose()
  assert_true(settle() < 9)
  assert_eq((ext.surface_revs.length(), port.live_count()), (0, 0))
}

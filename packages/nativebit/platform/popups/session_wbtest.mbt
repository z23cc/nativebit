///|
test "only a failed popup stage moves the menu back inside the owner" {
  for staging_ok in [false, true] {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let scene = d.scene()
    let main = d.mount_layered_root(1UL).unwrap()
    let sc = d.root_scope()
    let style = @engine.LayoutStyle::default().with_w(Pt(90.0)).with_h(Pt(30.0))
    assert_true(
      main.append(@signal.NodeHandle::box(sc, scene, 2UL, layout=style)),
    )
    assert_true(
      d.show_layer(
        sc,
        () => true,
        @signal.LayerSpec::new(3UL, placement=ViewportOffset(200.0, 40.0)),
        (s, m) => {
          let row = @signal.NodeHandle::box(s, scene, 4UL, layout=style)
          m.append(row) |> ignore
          scene.set_paint(
            row.id(),
            Some({
              ..@engine.PaintStyle::default(),
              bg: @nb.Color::rgb(34, 56, 78),
            }),
          )
          |> ignore
        },
      ),
    )
    let host : @engine.PopupHost = {
      owner: () => { x: 0.0, y: 0.0, scale: 1.0, },
      screen: (_, _) => {
        work: @nb.Rect::new(-100.0, -100.0, 640.0, 480.0),
        scale: 2.0,
      },
    }
    scene.set_popup_host(Some(host), screen_points=true)
    let finishes : Array[Int32] = []
    let session : Session = {
      handle: 0L,
      screen_points: true,
      driver: d,
      host,
      shown: [],
      failed: [],
      stage: (_, _) => staging_ok,
      finish: n => finishes.push(n),
    }
    let shaper = @engine.DeterministicMetricsShaper::new()
    fn stage() -> @engine.DecodedPacket raise {
      assert_true(
        d.begin_frame(140.0, 100.0, 1.0, @nb.Color::transparent(), shaper)
        is Staged(_),
      )
      @engine.decode_packet(d.staged_packet().unwrap())
    }
    assert_true(stage().quads.is_empty())
    let packet = scene.popup_packets()[0]
    assert_eq(@engine.decode_packet(packet.base).header.scale_factor, 2.0)
    assert_eq(packet.map.point(200.0, 40.0), (200.0F, 40.0F))
    let result = session.submit(() => Retry)
    if staging_ok {
      assert_true(result is Retry)
      d.on_submit_result(result)
      assert_true(finishes.is_empty())
      assert_true(session.submit(() => Accepted) is Accepted)
      d.on_submit_result(Accepted)
      assert_true(finishes == [1])
      assert_true(session.shown[0].id == packet.id)
      assert_true(session.shown[0].bounds == packet.bounds)
      assert_true(session.submit(() => NeedReshape) is NeedReshape)
      assert_true(finishes == [1])
      assert_true(session.failed.is_empty())
      continue
    }
    assert_true(result is NeedFull)
    d.on_submit_result(result)
    assert_true(finishes == [0])
    let inline = stage()
    assert_true(scene.popup_packets().is_empty())
    assert_eq(inline.quads.length(), 1)
    let q = inline.quads[0]
    assert_true(q.x >= 0.0 && q.x + q.w <= 140.0)
    assert_true(session.submit(() => Accepted) is Accepted)
    d.on_submit_result(Accepted)
    assert_true(finishes == [0])
    assert_true(scene.is_valid(packet.id))
  }
}

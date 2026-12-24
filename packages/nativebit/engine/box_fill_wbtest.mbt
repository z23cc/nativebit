///|
test "a sidecar too large for an array has no size" {
  assert_eq(sidecar_bytes(1, 0), Some(80))
  assert_eq(sidecar_bytes(2, 10), Some(208))
  // Boxes with eight stops each, up to where the size no longer fits.
  let most = 19_173_960
  assert_eq(sidecar_bytes(most, 8 * most), Some(2_147_483_552))
  assert_eq(sidecar_bytes(most + 1, 8 * (most + 1)), None)
  assert_eq(sidecar_bytes(2 * most, 0), Some(1_840_700_192))
  assert_eq(sidecar_bytes(5 * most, 0), None)
}

///|
test "a queued fill keeps the stops it was given" {
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let given : Array[(Float, @nb.Color)] = [(0, blue), (0.5, red), (1, blue)]
  let packet = (edit : (Array[(Float, @nb.Color)]) -> Unit) => {
    let stops = given.copy()
    let enc = SidecarEncoder::new(1U, 0U)
    enc.push_fill(0U, 0U, Linear(0.5, 0.02, 0), stops)
    enc.push_fill(0U, 1U, Stripes(0, 3, 8), [(0, blue), (1, red)])
    edit(stops)
    enc.finish()
  }
  let kept = packet(_ => ())
  assert_eq(kept.length(), 32 + 2 * 48 + 5 * 8)
  // Shrinking comes first: growing wrote past the end when the length was cached.
  assert_eq(packet(stops => stops.pop() |> ignore), kept)
  assert_eq(packet(stops => stops[1] = (0.25, blue)), kept)
  assert_eq(packet(stops => stops.push((2, red))), kept)
}

///|
test "the selection, the caret and underlines over filled text stay flat" {
  let ink = @nb.Color::rgb(0, 0, 255)
  let mark = @nb.Color::rgb(255, 0, 0)
  let frame = (fill : BoxFill) => {
    let scene = Scene::new()
    let style = TextStyle::{ ..TextStyle::default(), color: ink, }.with_runs([
      TextRun::new(0, 3, underline=true),
    ])
    let node = scene.create_text(1UL, LayoutStyle::default(), "ink", style, paint={
      ..PaintStyle::default(),
      fill,
    })
    scene.set_root_node(node) |> ignore
    scene.layout(200, 100, DeterministicMetricsShaper::new())
    let shaped = scene.shaped_paragraph(node).unwrap()
    let at = @nb.Rect::new(2, 1, 20, 12)
    scene.text_overlays[node.idx] = {
      shape_id: shaped.shape_id,
      font_epoch: shaped.font_epoch,
      selection_rects: [{ rect: at, color: mark, }],
      marked_underlines: [{ rect: at, color: mark, }],
      caret_rect: Some(at),
      caret_color: mark,
    }
    let (base, side, _) = scene.encode_ext(200, 100, 2, ink, host_cap_all)
    decode_sidecar_ext(base, side, host_cap_all)
  }
  let (flat, none) = frame(BoxFill::none())
  let (packet, some) = frame(BoxFill::stripes(2, 3, mark).on_text())
  assert_true(none is None)
  assert_eq(packet, flat)
  // The selection, the run's underline, the marked one and the caret.
  assert_eq(packet.quads.map(q => q.fill), [mark, ink, mark, mark])
  assert_true(
    some is Some({ entries: [FillText(ord, _, _)], .. }) &&
    packet.cmds[ord.reinterpret_as_int()] is DrawShape(_, _, _, _, _, _, _, _),
  )
}

///|
test "both staging paths drop the fill motion of a freed node" {
  let paint = {
    ..PaintStyle::default(),
    fill: BoxFill::stripes(3, 5, @nb.Color::rgb(128, 20, 5)),
  }
  let motion : FillMotion = { from: 0, to: 1, period_ns: 100UL, }
  let motions = (scene : Scene) => {
    match scene.cold {
      Some({ ext: Some(ext), .. }) => ext.fill_motions.length()
      _ => 0
    }
  }
  let scene = Scene::new()
  let arena = FrameArena::new()
  for _ in 0..<3 {
    arena.set_root(
      arena.push_box(-1, 1UL, LayoutStyle::default(), Some(paint), -1, -1),
    )
    scene.reconcile_with_springs(arena)
    assert_true(scene.set_fill_motion(scene.root_id(), Some(motion)))
    scene.reconcile_with_springs(arena)
    assert_eq(motions(scene), 1)
    arena.clear()
    scene.reconcile_with_springs(arena)
    assert_eq(motions(scene), 0)
    assert_false(scene.has_fill_loops())
  }
  let direct = Scene::new()
  let node = direct.create_box(1UL, LayoutStyle::default(), paint~)
  direct.set_root_node(node) |> ignore
  assert_true(direct.set_fill_motion(node, Some(motion)))
  direct.prune_direct_ext()
  assert_eq(motions(direct), 1)
  assert_true(direct.remove_subtree(node))
  direct.prune_direct_ext()
  assert_eq(motions(direct), 0)
}

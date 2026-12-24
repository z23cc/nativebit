///|
fn p34_write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off + 0] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
fn p34_clone_bytes(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let out = FixedArray::make(src.length(), b'\x00')
  for i = 0; i < src.length(); i = i + 1 {
    out[i] = src[i]
  }
  out
}

///|
test "a tile needs a bit of its own, and a host without it gets the background" {
  let layout = @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(60))
  let blue = @nb.Color::rgb(0, 0, 255)
  let scene = @engine.Scene::new()
  let node = scene.create_box(1UL, layout, paint={
    ..@engine.PaintStyle::default(),
    bg: blue,
  })
  scene.set_root_node(node) |> ignore
  let surface = @engine.SurfaceRef::{ id: 7U, gen: 3U, }
  scene.set_node_surface(
    node,
    Some({ surface, fit: Tile, straight_alpha: true, }),
  )
  |> ignore
  scene.layout(80, 60, @engine.DeterministicMetricsShaper::new())
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let both = @engine.host_cap_offscreen_surface | @engine.host_cap_surface_tile
  for caps in [@engine.host_cap_all, both, 31U, @engine.host_cap_surface_tile] {
    let known = (caps & both) == both
    let (base, side, need) = scene.encode_ext(
      80,
      60,
      1,
      @nb.Color::rgb(0, 0, 0),
      caps,
    )
    assert_eq(need, if known { both } else { 0U })
    let (packet, ext) = @engine.decode_sidecar_ext(base, side, caps)
    assert_true(packet.quads.iter().any(q => q.fill == blue))
    guard known else {
      assert_true(ext is None)
      continue
    }
    assert_true(
      ext.unwrap().entries is [SurfaceQuad(_, 7U, 3U, 65535U, 0x102U)],
    )
    // The flag and the bit go together.
    for (at, word) in [(12, both & 4U), (32 + 20, 0x100U), (32 + 20, 0x103U)] {
      let bad = side.copy()
      bad.unsafe_write_uint32_le(at, word)
      let result = try {
        @engine.decode_sidecar_ext(base, bad, caps) |> ignore
        @engine.SubmitResult::Accepted
      } catch {
        e => e.to_submit_result()
      }
      assert_eq(result, Retry)
    }
  }
}

///|
test "a box that shows a surface keeps its border and its shadow, above the picture" {
  let layout = @engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(30))
  let clear = @nb.Color::transparent()
  let plain = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(0, 0, 255),
    radius: @nb.Corners::all(6),
  }
  let framed = {
    ..plain,
    border_color: @nb.Color::rgb(255, 0, 0),
    shadows: [
      @engine.Shadow::new(@nb.Color::rgb(0, 0, 0), blur_pt=4, offset_y_pt=2),
    ],
  }
  let quads = (paint, border_width : Float, shows) => {
    let scene = @engine.Scene::new()
    let node = scene.create_box(1UL, { ..layout, border_width, }, paint~)
    scene.set_root_node(node) |> ignore
    if shows {
      let surface = @engine.SurfaceRef::{ id: 7U, gen: 3U, }
      scene.set_node_surface(
        node,
        Some({ surface, fit: Stretch, straight_alpha: true, }),
      )
      |> ignore
    }
    scene.layout(80, 60, @engine.DeterministicMetricsShaper::new())
    scene.evaluate_springs_and_xforms(0UL) |> ignore
    let (base, _, _) = scene.encode_ext(80, 60, 2, clear, @engine.host_cap_all)
    @engine.decode_packet(base).quads
  }
  guard quads(framed, 3, false) is [whole] else { fail("one box is one quad") }
  guard quads(framed, 3, true) is [picture, frame] else { fail("no frame") }
  assert_eq(frame, { ..whole, fill: clear, })
  assert_eq(whole, {
    ..picture,
    border: whole.border,
    border_width: 6,
    shadow: whole.shadow,
    shadow_blur: 8,
    shadow_offset_y: 4,
  })
  // Nothing to draw, nothing sent.
  assert_eq(quads(plain, 3, true).length(), 1)
}

///|
test "p34_push_surface_quad_transparent_not_culled_and_kind3_validation" {
  // 1. PacketEncoder::push_surface_quad MUST NOT cull transparent placeholder bg,
  //    while culling empty_clip_depth > 0, w/h <= 0, and opacity <= 0.
  let enc = @engine.PacketEncoder::new(
    1U,
    200,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let sc = @engine.SidecarEncoder::new(1U, 99U) // icon_epoch 99 MUST serialize as 0 for surface-only!
  let transparent_q : @engine.NbQuad = {
    x: 10.0,
    y: 12.0,
    w: 80.0,
    h: 60.0,
    r_tl: 8.0,
    r_tr: 8.0,
    r_br: 8.0,
    r_bl: 8.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  // Opacity 0 and zero-size MUST cull
  assert_eq(enc.push_surface_quad(transparent_q, 0.0), -1)
  assert_eq(enc.push_surface_quad({ ..transparent_q, w: 0.0, }, 1.0), -1)
  // Empty clip MUST cull
  enc.push_clip(0, 0, 0, 0)
  assert_eq(enc.push_surface_quad(transparent_q, 1.0), -1)
  enc.pop_clip()

  // Transparent placeholder with positive dims & opacity MUST emit isolated DrawQuadRange(first, 1)
  let ord = enc.push_surface_quad(transparent_q, 0.5)
  assert_true(ord >= 0)
  sc.push_surface_quad(
    ord.reinterpret_as_uint(),
    7U,
    3U,
    32768U,
    TopLeft1to1,
    straight_alpha=true,
  )
  let base_b = enc.finish()
  let sc_b = sc.finish()

  // Decode cleanly with host_cap_all; verify icon_epoch == 0U on surface-only frame!
  let (_, dec_opt) = @engine.decode_sidecar_ext(
    base_b, sc_b, @engine.host_cap_all,
  )
  let dec = dec_opt.unwrap()
  assert_eq(dec.header.required_caps, @engine.host_cap_offscreen_surface)
  assert_eq(dec.header.icon_epoch, 0U)
  assert_eq(dec.entries.length(), 1)
  assert_eq(
    dec.entries[0],
    @engine.SidecarEntry::SurfaceQuad(
      ord.reinterpret_as_uint(),
      7U,
      3U,
      32768U,
      0x101U,
    ),
  )

  // Missing host_cap_offscreen_surface -> UnsupportedCaps -> UnsupportedFeature
  let mut got_unsup = false
  try {
    let _ = @engine.decode_sidecar_ext(
      base_b,
      sc_b,
      @engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
    )
  } catch {
    err => {
      assert_eq(
        err.to_submit_result(),
        @engine.SubmitResult::UnsupportedFeature,
      )
      got_unsup = true
    }
  }
  assert_true(got_unsup)

  // Non-zero icon_epoch on surface-only frame -> InvalidIconEpoch -> Retry
  let bad_ep = p34_clone_bytes(sc_b)
  p34_write_u32_le(bad_ep, 16, 1U)
  let mut got_bad_ep = false
  try {
    let _ = @engine.decode_sidecar_ext(base_b, bad_ep, @engine.host_cap_all)
  } catch {
    InvalidIconEpoch(_, _) as e => {
      assert_eq(e.to_submit_result(), @engine.SubmitResult::Retry)
      got_bad_ep = true
    }
    _ => fail("expected InvalidIconEpoch")
  }
  assert_true(got_bad_ep)

  // Invalid p3 reserved bits (2U, 0x400U), surface_id=0, surface_gen=0, p2 high bits, p4!=0 -> InvalidEntryPayload -> Retry
  let bad_cases : Array[(Int32, UInt32)] = [
    (32 + 8, 0U), // surface_id = 0
    (32 + 12, 0U), // surface_gen = 0
    (32 + 16, 0x10000U), // opacity_u16 high bits non-zero
    (32 + 20, 3U), // invalid fit enum
    (32 + 20, 0x400U), // invalid p3 reserved bit
    (32 + 24, 1U), // p4 non-zero
    (32 + 44, 1U), // p9 non-zero
  ]
  for bc in bad_cases {
    let (byte_off, val) = bc
    let mutated = p34_clone_bytes(sc_b)
    p34_write_u32_le(mutated, byte_off, val)
    let mut caught = false
    try {
      let _ = @engine.decode_sidecar_ext(base_b, mutated, @engine.host_cap_all)
    } catch {
      InvalidEntryPayload(_) as e => {
        assert_eq(e.to_submit_result(), @engine.SubmitResult::Retry)
        caught = true
      }
      _ => fail("expected InvalidEntryPayload")
    }
    assert_true(caught)
  }

  // Deterministic SVG output for SurfaceQuad
  let svg = @engine.nbfp_to_svg_ext(base_b, sc_b, @engine.host_cap_all)
  assert_true(svg.contains("data-surface-id=\"7\""))
  assert_true(svg.contains("data-surface-gen=\"3\""))
  assert_true(svg.contains("data-fit=\"top_left_1to1\""))
  assert_true(svg.contains("data-opacity=\"32768\""))
  assert_true(svg.contains("data-straight-alpha=\"1\""))
}

///|
test "p34_scene_surface_encode_svg_inspector_and_mock_surface_port" {
  let port = @engine.MockSurfacePort::new()
  let sref = port.create(64, 48)
  assert_true(sref.is_valid())
  assert_true(port.is_alive(sref))
  assert_eq(port.size_px(sref), Some((64, 48)))
  assert_eq(port.revision(sref), 1UL)
  assert_true(port.publish(sref))
  assert_eq(port.revision(sref), 2UL)
  assert_true(port.resize(sref, 128, 96))
  assert_eq(port.size_px(sref), Some((128, 96)))
  assert_eq(port.revision(sref), 3UL)

  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(10, 12, 16), }),
    0,
    -1,
  )
  arena.set_root(root)
  // Build icon -> surface -> icon sequence to verify mixed DrawQuadRange sidecar ordinals!
  let ic1 = arena.push_box(
    root,
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
    None,
    0,
    -1,
  )
  arena.set_icon(
    ic1,
    SfSymbol("sparkles", 16.0, 0),
    @nb.Color::rgb(255, 255, 255),
  )
  let sf = arena.push_box(
    root,
    3UL,
    @engine.LayoutStyle::default().with_w(Pt(64.0)).with_h(Pt(48.0)),
    None, // transparent placeholder bg!
    0,
    -1,
  )
  arena.set_surface(sf, { surface: sref, fit: Stretch, straight_alpha: false, })
  let ic2 = arena.push_box(
    root,
    4UL,
    @engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
    None,
    0,
    -1,
  )
  arena.set_icon(ic2, SfSymbol("star", 16.0, 0), @nb.Color::rgb(255, 200, 0))

  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  scene.sync_springs_after_reconcile(arena)
  assert_eq(scene.ext_node_count(), 3)
  assert_eq(scene.active_surface_refs().length(), 1)

  let shaper = @engine.DeterministicMetricsShaper::new()
  scene.layout(200.0, 100.0, shaper)
  let id1 = scene.find_unique_by_key(2UL)
  let id2 = scene.find_unique_by_key(4UL)
  let resolved : Map[UInt64, UInt32] = Map([])
  resolved[(id1.gen.to_uint64() << 32) |
  id1.idx.reinterpret_as_uint().to_uint64()] = 11U
  resolved[(id2.gen.to_uint64() << 32) |
  id2.idx.reinterpret_as_uint().to_uint64()] = 12U
  scene.set_resolved_icons(resolved, 5U)

  let (base_b, sc_b, req_caps) = scene.encode_ext(
    200.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  assert_eq(
    req_caps,
    @engine.host_cap_r8_icon_atlas | @engine.host_cap_offscreen_surface,
  )
  let (_, dec_opt) = @engine.decode_sidecar_ext(
    base_b, sc_b, @engine.host_cap_all,
  )
  let dec = dec_opt.unwrap()
  assert_eq(dec.entries.length(), 3)
  assert_true(dec.entries[0] is IconQuad(_, 11U, _, _))
  assert_true(dec.entries[1] is SurfaceQuad(_, _, _, _, 0U))
  assert_true(dec.entries[2] is IconQuad(_, 12U, _, _))

  scene.on_submit_result_presented(Accepted, 200.0, 100.0)
  let rep = @engine.audit_scene_ext(scene, base_b, sc_b, @engine.host_cap_all)
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)

  let snap = scene.capture_inspector_snapshot(
    base_b, sc_b, @engine.host_cap_all,
  )
  let mut saw_surface = false
  for n in snap.nodes {
    if n.key == 3UL {
      assert_true(n.has_surface)
      assert_true(!n.has_icon)
      saw_surface = true
    }
  }
  assert_true(saw_surface)

  // Destroy surface via release -> is_alive == false, revision == 0UL
  port.release(sref)
  assert_true(!port.is_alive(sref))
  assert_eq(port.size_px(sref), None)
  assert_eq(port.revision(sref), 0UL)
  assert_eq(port.release_count(), 1)
}

///|
test "p34_push_surface_quad_culls_against_current_top_until_clip_stack_is_empty" {
  let enc = @engine.PacketEncoder::new(1U, 64, 64, 1.0, @nb.Color::rgb(0, 0, 0))
  enc.push_clip(0, 0, 32, 32)
  enc.push_clip(0, 0, 8, 8)
  let disjoint_q : @engine.NbQuad = {
    x: 20.0,
    y: 20.0,
    w: 4.0,
    h: 4.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  assert_eq(enc.push_surface_quad(disjoint_q, 1.0), -1)
  let visible_q = { ..disjoint_q, x: 6.0, y: 6.0, }
  assert_eq(enc.push_surface_quad(visible_q, 1.0), 2)
  enc.pop_clip()
  assert_eq(enc.push_surface_quad(disjoint_q, 1.0), 4)
  let outside_q = { ..disjoint_q, x: 40.0, y: 40.0, }
  assert_eq(enc.push_surface_quad(outside_q, 1.0), -1)
  enc.pop_clip()
  assert_eq(enc.push_surface_quad(outside_q, 1.0), 6)
  let dec = @engine.decode_packet(enc.finish())
  assert_eq(dec.quads, [visible_q, disjoint_q, outside_q])
}

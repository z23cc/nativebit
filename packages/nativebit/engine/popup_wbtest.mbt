///|
test "screen conversions for input, AX and the IME return within half a physical pixel" {
  for scale in [1.0F, 1.25F, 2.0F] {
    for
      (ox, oy) in [
        (-4096.25F, -2160.5F),
        (-1920.5F, 560.0F),
        (1024.0F, -768.25F),
        (0.0F, 0.0F),
      ] {
      let map : PopupMap = { x: ox, y: oy, scale, }
      for i in 0..<4096 {
        let px = ox + Float::from_int(i * 7919 % 19200) / 10.0
        let py = oy + Float::from_int(i * 5077 % 10800) / 10.0
        let (x, y) = map.point(px, py, inverse=true)
        let (sx, sy) = map.point(x, y)
        assert_true((sx - px).abs() <= 0.5 && (sy - py).abs() <= 0.5)
      }
    }
  }
}

///|
fn popup_fixture(flags~ : UInt32 = 0U, nested~ : Bool = false) -> Scene {
  let scene = Scene::new()
  let arena = FrameArena::new()
  let owner = LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0))
  let root = arena.push_box(-1, 1UL, owner, None, -1, -1)
  arena.set_layer_stack_root(root)
  let main = arena.push_box(root, 2UL, owner, None, -1, -1)
  arena.push_box(main, 3UL, owner.with_w(Pt(20.0)).with_h(Pt(10.0)), None, 0, 0)
  |> ignore
  let menu = arena.push_box(
    root,
    4UL,
    owner.with_w(Pt(180.0)).with_h(Pt(100.0)),
    Some({
      ..PaintStyle::default(),
      bg: @nb.Color::rgb(1, 2, 3),
      backdrop_blur_pt: 8.0,
      backdrop_tint: @nb.Color::rgba(34, 56, 78, 90),
    }),
    0,
    1,
  )
  arena.set_overlay_layer(menu, layer_flag_layer | flags, 0UL, {
    ..AnchorSpec::centered(),
    placement: BottomStart,
    anchor_key: 3UL,
  })
  if nested {
    let next = arena.push_box(root, 5UL, owner, None, 0, 2)
    arena.set_overlay_layer(next, layer_flag_layer, 4UL, {
      ..AnchorSpec::centered(),
      placement: RightStart,
      anchor_key: 4UL,
    })
  }
  arena.set_root(root)
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, StableId::invalid())
  scene
}

///|
fn popup_draw(
  scene : Scene,
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise {
  let shaper = DeterministicMetricsShaper::new()
  scene.layout_layer_stack(100.0, 80.0, shaper)
  assert_true(scene.place_overlay_layers(100.0, 80.0, shaper).is_empty())
  scene.encode_ext(
    100.0,
    80.0,
    1.0,
    @nb.Color::rgb(255, 255, 255),
    host_cap_backdrop_blur,
  )
}

///|
fn popup_test_host() -> PopupHost {
  {
    owner: () => { x: -500.0, y: -260.0, scale: 1.0, },
    screen: (_, _) => {
      work: @nb.Rect::new(-1280.0, -800.0, 1280.0, 800.0),
      scale: 2.0,
    },
  }
}

///|
test "owner bytes do not change with an idle or disabled capability" {
  for flags in [0U, layer_flag_modal] {
    let plain = popup_fixture(flags~)
    let with_host = popup_fixture(flags~)
    if flags == 0U {
      with_host.set_popups_enabled(false)
    }
    with_host.set_popup_host(Some(popup_test_host()))
    let a = popup_draw(plain)
    let b = popup_draw(with_host)
    assert_true(a == b)
    assert_true(with_host.popup_packets().is_empty())
    let clear = @nb.Color::transparent()
    assert_true(
      plain.encode(100.0, 80.0, 1.0, clear) ==
      with_host.encode(100.0, 80.0, 1.0, clear),
    )
  }
}

///|
#cfg(target="native")
test "popup paints once in screen pixels and publishes hits only with the accepted owner" {
  let scene = popup_fixture()
  scene.set_popup_host(Some(popup_test_host()))
  let packet = popup_draw(scene)
  assert_eq(decode_packet(packet.0).quads.length(), 0)
  let items = scene.popup_packets()
  assert_eq(items.length(), 1)
  let menu = items[0]
  let frame = decode_packet(menu.base)
  assert_eq(frame.header.scale_factor, 2.0)
  assert_eq(frame.header.frame_id, decode_packet(packet.0).header.frame_id)
  assert_eq(frame.header.clear_color.a(), 0)
  assert_eq(frame.quads.length(), 1)
  // No popup texture read is needed, even when the owner supports blur.
  decode_sidecar_ext(menu.base, menu.sidecar, 0U) |> ignore
  assert_true(frame.quads[0].fill == @nb.Color::rgb(34, 56, 78))
  assert_eq(frame.quads[0].w, 360.0)
  assert_eq(menu.map.point(10.0, 5.0), (-490.0F, -255.0F))
  scene.on_submit_result_presented(Accepted, 100.0, 80.0)
  assert_eq(scene.hit_test_accepted_ext(150.0, 90.0), menu.id)
  scene.set_popups_enabled(false)
  popup_draw(scene) |> ignore
  assert_true(scene.popup_packets().is_empty())
  scene.on_submit_result_presented(Retry, 100.0, 80.0)
  assert_eq(scene.hit_test_accepted_ext(150.0, 90.0), menu.id)
  popup_draw(scene) |> ignore
  scene.on_submit_result_presented(Accepted, 100.0, 80.0)
  assert_false(scene.hit_test_accepted_ext(150.0, 90.0).is_present())
}

///|
#cfg(target="native")
test "nested menu anchors select screens through the parent popup and flip above the owner" {
  let scene = popup_fixture(nested=true)
  let queries = []
  scene.set_popup_host(
    Some({
      owner: () => { x: -500.0, y: -20.0, scale: 1.0, },
      screen: (x, y) => {
        queries.push((x, y))
        {
          work: @nb.Rect::new(-1280.0, -800.0, 1280.0, 800.0),
          scale: if queries.length() == 1 {
            2.0
          } else {
            1.25
          },
        }
      },
    }),
  )
  popup_draw(scene) |> ignore
  let frames = scene.popup_packets()
  assert_eq(frames.length(), 2)
  let r = scene.window_rect(frames[0].id).unwrap()
  assert_true(r.y < -90.0)
  assert_eq(queries[1], frames[0].map.point(r.x + r.w * 0.5, r.y + r.h * 0.5))
  assert_eq(frames[1].map.point(r.x + r.w * 0.5, r.y + r.h * 0.5), queries[1])
  assert_eq(decode_packet(frames[1].base).header.scale_factor, 1.25)
  scene.on_submit_result_presented(Accepted, 100.0, 80.0)
  assert_eq(scene.hit_test_accepted_ext(100.0, -50.0), frames[0].id)
}

///|
test "an installed display capability leaves a plain owner and its sidecar byte-identical" {
  let a = Scene::new()
  let b = Scene::new()
  for s in [a, b] {
    let id = s.create_box(
      1UL,
      LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(80.0)),
      paint={ ..PaintStyle::default(), bg: @nb.Color::rgb(30, 40, 50), },
    )
    assert_true(s.set_root_node(id))
  }
  b.set_popup_host(Some(popup_test_host()))
  assert_true(popup_draw(a) == popup_draw(b))
  let c = @nb.Color::rgb(255, 255, 255)
  assert_true(a.encode(100.0, 80.0, 2.0, c) == b.encode(100.0, 80.0, 2.0, c))
  assert_true(b.popup_packets().is_empty())
}

///|
test "invalid monitor metrics keep a layer in its owner" {
  let a = popup_fixture()
  let b = popup_fixture()
  b.set_popup_host(
    Some({
      ..popup_test_host(),
      screen: (_, _) => { work: @nb.Rect::zero(), scale: 0.0, },
    }),
  )
  assert_true(popup_draw(a) == popup_draw(b))
  assert_true(b.popup_packets().is_empty())
}

///|
#cfg(target="native")
test "a passive popup cannot intercept a pointer over the scene" {
  let s = popup_fixture(flags=layer_flag_passive)
  s.set_popup_host(Some(popup_test_host()))
  popup_draw(s) |> ignore
  assert_true(s.popup_packets()[0].passive)
  s.on_submit_result_presented(Accepted, 100.0, 80.0)
  assert_eq(s.hit_test_accepted_ext(30.0, 30.0), s.find_by_key(2UL))
}

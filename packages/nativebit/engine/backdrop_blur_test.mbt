///|
const BLUR_CAPS : UInt32 = 383U

///|
let blur_ink : @nb.Color = @nb.Color::rgb(20, 40, 60)

///|
let blur_tint : @nb.Color = @nb.Color::rgba(255, 255, 255, 128)

///|
let blur_paint : @engine.PaintStyle = {
  ..@engine.PaintStyle::default(),
  bg: @nb.Color::rgb(230, 230, 230),
  backdrop_blur_pt: 10.0,
  backdrop_tint: blur_tint,
}

///|
fn blur_box(x : Float, y : Float, w : Float, h : Float) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    flex_shrink: 0,
    margin_l: x,
    margin_t: y,
  }
}

///|
/// A window of 400 by 300 points with `boxes` in order, each where `blur_box` puts it: margins
/// take back the height of the boxes before it. Answers their ids too.
fn blur_scene(
  boxes : Array[(@engine.LayoutStyle, @engine.PaintStyle)],
) -> (@engine.Scene, Array[@engine.StableId]) {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, blur_box(0, 0, 400, 300))
  scene.set_root_node(root) |> ignore
  let mut end : Float = 0
  let ids = boxes.mapi((i, b) => {
    let top = b.0.margin_t
    let layout = { ..b.0, margin_t: top - end, }
    end = top + b.0.h_val
    scene.create_box(2UL + i.to_uint64(), layout, paint=b.1)
  })
  scene.replace_children(root, ids) |> ignore
  (scene, ids)
}

///|
fn blur_packet(
  scene : @engine.Scene,
  caps~ : UInt32 = BLUR_CAPS,
  surface_revs~ : Map[UInt64, UInt64] = Map([]),
  clear~ : @nb.Color = @nb.Color::rgb(255, 255, 255),
) -> (FixedArray[Byte], FixedArray[Byte]) raise {
  scene.prune_direct_ext()
  scene.layout(400, 300, @engine.DeterministicMetricsShaper::new())
  let (base, side, _) = scene.encode_ext(
    400,
    300,
    2,
    clear,
    caps,
    surface_revs~,
  )
  (base, side)
}

///|
fn blurs_of(
  packet : (FixedArray[Byte], FixedArray[Byte]),
) -> Array[@engine.BackdropBlur] raise {
  let (_, side) = @engine.decode_sidecar_ext(packet.0, packet.1, BLUR_CAPS)
  guard side is Some(side) else { return [] }
  side.entries.filter_map(e => {
    if e is BackdropBlur(_, blur) {
      Some(blur)
    } else {
      None
    }
  })
}

///|
/// Encodes a frame, has the window take it and answers `(drawn, reused, refused)`.
fn blur_counts(
  scene : @engine.Scene,
  surface_revs~ : Map[UInt64, UInt64] = Map([]),
) -> (Int32, Int32, Int32) raise {
  blur_packet(scene, surface_revs~) |> ignore
  scene.on_submit_result_presented(Accepted, 400, 300)
  let c = scene.blur_cost()
  (c.drawn, c.reused, c.refused)
}

///|
let page_box : (@engine.LayoutStyle, @engine.PaintStyle) = (
  blur_box(0, 0, 400, 300),
  { ..@engine.PaintStyle::default(), bg: blur_ink, },
)

///|
test "a blurred box names its source, step, opacity and tint" {
  let (scene, _) = blur_scene([
    page_box,
    (
      blur_box(101, 61, 80, 40),
      { ..blur_paint, opacity: 0.5, bg: @nb.Color::transparent(), },
    ),
  ])
  let packet = blur_packet(scene)
  let (base, side) = @engine.decode_sidecar_ext(packet.0, packet.1, BLUR_CAPS)
  guard side is Some({ entries: [BackdropBlur(ord, blur)], header, }) else {
    fail("one blur")
  }
  assert_eq(header.required_caps, 64U)
  assert_eq(ord, 1U)
  // A body with a transparent `bg` is drawn all the same.
  assert_true(
    base.quads[1] is { x: 202, y: 122, w: 160, h: 80, fill, .. } &&
    fill.a() == 0,
  )
  // 10 pt at 2x, 60 px to each side, out to the next multiple of 8.
  assert_eq(blur, {
    sigma_px: 20,
    x: 136,
    y: 56,
    w: 288,
    h: 208,
    step: 8,
    opacity_u16: 32768U,
    tint: blur_tint,
    key: blur.key,
  })
  assert_true(blur.key != 0UL)
}

///|
test "the source ends at the window and at the clip around the box" {
  let source = (outer : @engine.LayoutStyle, x : Float, y : Float) => {
    let (scene, ids) = blur_scene([
      ({ ..outer, overflow: Clip, }, @engine.PaintStyle::default()),
    ])
    let id = scene.create_box(9UL, blur_box(x, y, 100, 100), paint=blur_paint)
    scene.replace_children(ids[0], [id]) |> ignore
    guard blurs_of(blur_packet(scene)) is [b] else { fail("one blur") }
    (b.x, b.y, b.w, b.h)
  }
  // Half outside the window at the left, and past its lower edge.
  assert_eq(source(blur_box(0, 0, 400, 300), -50, 250), (0, 440, 160, 160))
  // Only the 20 points inside the clip count.
  assert_eq(source(blur_box(100, 100, 40, 40), 20, 20), (176, 176, 168, 168))
  // Nothing in view, so no entry.
  let (scene, _) = blur_scene([(blur_box(500, 0, 50, 50), blur_paint)])
  assert_eq(blurs_of(blur_packet(scene)), [])
}

///|
test "the step follows the deviation" {
  for
    row in [
      ((0.25 : Float), (0.5 : Float), 1),
      (2, 4, 1),
      (2.5, 5, 2),
      (8, 16, 4),
      (16, 32, 8),
      (40, 80, 16),
      (500, 128, 16),
    ] {
    let (pt, sigma, step) = row
    let (scene, _) = blur_scene([
      page_box,
      (blur_box(100, 100, 50, 50), { ..blur_paint, backdrop_blur_pt: pt, }),
    ])
    guard blurs_of(blur_packet(scene)) is [b] else { fail("one blur") }
    assert_eq((b.sigma_px, b.step), (sigma, step))
  }
}

///|
test "a box without a usable blur is a flat box" {
  let flat = (paint : @engine.PaintStyle, caps : UInt32) => {
    let (scene, _) = blur_scene([page_box, (blur_box(10, 10, 50, 50), paint)])
    blur_packet(scene, caps~)
  }
  let nan = Float::from_double(0.0 / 0.0)
  let plain = flat({ ..blur_paint, backdrop_blur_pt: 0, }, BLUR_CAPS)
  assert_eq(plain.1.length(), 0)
  assert_eq(flat(blur_paint, 63U), plain)
  assert_eq(flat({ ..blur_paint, backdrop_blur_pt: -3, }, BLUR_CAPS), plain)
  assert_eq(flat({ ..blur_paint, backdrop_blur_pt: nan, }, BLUR_CAPS), plain)
  // The fill of a box wins over its blur.
  let fill = @engine.BoxFill::stripes(3, 5, blur_ink)
  let filled = flat({ ..blur_paint, fill, }, BLUR_CAPS)
  assert_eq(blurs_of(filled), [])
  assert_eq(
    filled,
    flat({ ..blur_paint, fill, backdrop_blur_pt: 0, }, BLUR_CAPS),
  )
}

///|
test "a blur is drawn again only when something behind it changed" {
  let above : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: blur_ink,
  }
  let (scene, ids) = blur_scene([
    page_box,
    (blur_box(0, 0, 5, 5), { ..above, fill: @engine.BoxFill::none(), }),
    (blur_box(100, 100, 50, 50), blur_paint),
    (blur_box(110, 110, 5, 5), above),
  ])
  assert_eq(blur_counts(scene), (1, 0, 0))
  assert_eq(scene.blur_cost().source_px, 224L * 224L)
  assert_eq(blur_counts(scene), (0, 1, 0))
  assert_eq(scene.blur_cost().source_px, 0L)
  let set = (i : Int32, paint : @engine.PaintStyle) => {
    scene.set_paint(ids[i], Some(paint)) |> ignore
    blur_counts(scene)
  }
  let red = @nb.Color::rgb(255, 0, 0)
  // Above it, and the box itself: its opacity, tint and flat colour.
  assert_eq(set(3, { ..above, bg: red, }), (0, 1, 0))
  assert_eq(set(2, { ..blur_paint, opacity: 0.5, }), (0, 1, 0))
  assert_eq(set(2, { ..blur_paint, backdrop_tint: red, bg: red, }), (0, 1, 0))
  // Its deviation, and a box behind it wherever it is.
  assert_eq(set(2, { ..blur_paint, backdrop_blur_pt: 5, }), (1, 0, 0))
  assert_eq(set(1, { ..above, bg: red, }), (1, 0, 0))
  // The stops of a fill are not in the quad, and only the last bit of one changes here.
  let lines = (b : Int32) => {
    ..above,
    fill: @engine.BoxFill::stripes(3, 5, @nb.Color::rgb(255, 0, b)),
  }
  assert_eq(set(1, lines(0)), (1, 0, 0))
  assert_eq(set(1, lines(1)), (1, 0, 0))
  assert_eq(set(1, lines(1)), (0, 1, 0))
}

///|
test "a surface behind a blur counts with its revision" {
  let (scene, ids) = blur_scene([page_box, (blur_box(0, 0, 50, 50), blur_paint)])
  let surface : @engine.SurfaceRef = { id: 7U, gen: 3U, }
  scene.set_node_surface(
    ids[0],
    Some({ surface, fit: Stretch, straight_alpha: true, }),
  )
  |> ignore
  let at = (rev : UInt64) => {
    blur_counts(scene, surface_revs=Map([(surface.pack(), rev)]))
  }
  assert_eq(at(1UL), (1, 0, 0))
  assert_eq(at(1UL), (0, 1, 0))
  assert_eq(at(2UL), (1, 0, 0))
  assert_eq(at(2UL | (1UL << 32)), (1, 0, 0))
  // A caller that does not know the revision cannot say that the pixels stayed.
  assert_eq(blur_counts(scene), (1, 0, 0))
  assert_eq(blur_counts(scene), (1, 0, 0))
}

///|
test "a window that shows through has no ground to blur" {
  let (scene, _) = blur_scene([(blur_box(9, 9, 50, 50), blur_paint)])
  let clear = @nb.Color::rgba(255, 255, 255, 254)
  assert_eq(blur_packet(scene, clear~).1.length(), 0)
  scene.on_submit_result_presented(Accepted, 400, 300)
  assert_eq(scene.blur_cost().refused, 1)
  // Nor does a host take a packet that asks for one.
  let (base, side) = blur_packet(scene)
  base[15] = b'\xFE'
  assert_eq(@engine.decode_packet(base).header.clear_color, clear)
  try @engine.decode_sidecar_ext(base, side, BLUR_CAPS) |> ignore catch {
    e => assert_true(e.to_submit_result() is UnsupportedFeature)
  } noraise {
    _ => fail("taken")
  }
}

///|
test "a scene knows its blurs without looking for them" {
  let (scene, ids) = blur_scene([
    page_box,
    (blur_box(0, 0, 50, 50), blur_paint),
    (blur_box(60, 0, 50, 50), blur_paint),
  ])
  assert_true(scene.has_backdrop_blur())
  scene.set_paint(ids[1], Some({ ..blur_paint, backdrop_blur_pt: 0, }))
  |> ignore
  assert_true(scene.has_backdrop_blur())
  scene.set_paint(ids[2], None) |> ignore
  assert_false(scene.has_backdrop_blur())
  scene.set_paint(ids[2], Some(blur_paint)) |> ignore
  scene.set_paint(ids[2], Some({ ..blur_paint, backdrop_blur_pt: 3, }))
  |> ignore
  assert_true(scene.has_backdrop_blur())
  // Its slot is used again.
  scene.remove_subtree(ids[2]) |> ignore
  assert_false(scene.has_backdrop_blur())
  scene.create_box(9UL, blur_box(0, 0, 5, 5)) |> ignore
  assert_false(scene.has_backdrop_blur())
}

///|
test "strokes behind a blur count, and so does a fill after them in the same table" {
  let lines = (b : Int32) => {
    ..@engine.PaintStyle::default(),
    fill: @engine.BoxFill::stripes(3, 5, @nb.Color::rgb(255, 0, b)),
  }
  let (scene, ids) = blur_scene([
    page_box,
    (blur_box(0, 0, 90, 90), @engine.PaintStyle::default()),
    (blur_box(100, 0, 50, 50), lines(0)),
    (blur_box(0, 0, 50, 50), blur_paint),
  ])
  let draw = (b : Int32) => {
    let color = @nb.Color::rgb(0, 200, b)
    scene.set_strokes(ids[1], [
      @engine.Stroke::line(5, 5, 60, 60, width=3, color~),
      @engine.Stroke::line(60, 5, 5, 60, width=3, color~),
    ])
    |> ignore
    blur_counts(scene)
  }
  assert_eq(draw(0), (1, 0, 0))
  assert_eq(draw(0), (0, 1, 0))
  assert_eq(draw(1), (1, 0, 0))
  scene.set_paint(ids[2], Some(lines(1))) |> ignore
  assert_eq(blur_counts(scene), (1, 0, 0))
  assert_eq(blur_counts(scene), (0, 1, 0))
}

///|
test "a blur over another counts with it" {
  let (scene, ids) = blur_scene([
    page_box,
    (blur_box(20, 20, 100, 100), blur_paint),
    (blur_box(60, 60, 100, 100), blur_paint),
  ])
  assert_eq(blur_counts(scene), (2, 0, 0))
  assert_eq(blur_counts(scene), (0, 2, 0))
  scene.set_paint(ids[1], Some({ ..blur_paint, backdrop_tint: blur_ink, }))
  |> ignore
  assert_eq(blur_counts(scene), (1, 1, 0))
}

///|
test "only an accepted frame counts" {
  let (scene, _) = blur_scene([page_box, (blur_box(9, 9, 50, 50), blur_paint)])
  blur_packet(scene) |> ignore
  scene.discard_presented_on_refusal(UnsupportedFeature)
  assert_eq(scene.blur_cost().drawn, 0)
  assert_eq(blur_counts(scene), (1, 0, 0))
  assert_eq(blur_counts(scene), (0, 1, 0))
  // A frame without the blur leaves the host none to keep.
  blur_packet(scene, caps=63U) |> ignore
  scene.on_submit_result_presented(Accepted, 400, 300)
  assert_eq(scene.blur_cost(), {
    drawn: 0,
    reused: 0,
    refused: 0,
    source_px: 0L,
  })
  assert_eq(blur_counts(scene), (1, 0, 0))
}

///|
test "boxes over the limits of a packet are flat and counted" {
  let five = Array::makei(5, i => {
    (blur_box(Float::from_int(i * 70), 100, 50, 50), blur_paint)
  })
  let (scene, _) = blur_scene([page_box, ..five])
  assert_eq(blurs_of(blur_packet(scene)).length(), 4)
  assert_eq(blur_counts(scene), (4, 0, 1))
  // Three as large as the window: the third would read a third window area.
  let three = Array::make(3, (blur_box(0, 0, 400, 300), blur_paint))
  let (scene, _) = blur_scene([page_box, ..three])
  assert_eq(blur_counts(scene), (2, 0, 1))
  assert_eq(scene.blur_cost().source_px, 2L * 800L * 600L)
}

///|
test "a packet with a broken blur is unsupported" {
  let (scene, _) = blur_scene([
    page_box,
    (blur_box(100, 100, 50, 50), blur_paint),
  ])
  let (base, side) = blur_packet(scene)
  let answer = (caps : UInt32, edits : Array[(Int32, UInt32)]) => {
    try {
      let bytes = side.copy()
      for edit in edits {
        let (word, v) = edit
        for i in 0..<4 {
          bytes[32 + 4 * word + i] = ((v >> (8 * i)) & 0xFFU).to_byte()
        }
      }
      @engine.decode_sidecar_ext(base, bytes, caps) |> ignore
      @engine.SubmitResult::Accepted
    } catch {
      e => e.to_submit_result()
    }
  }
  let bits = (v : Float) => v.reinterpret_as_uint()
  assert_eq(answer(BLUR_CAPS, []), Accepted)
  assert_eq(answer(63U, []), UnsupportedFeature)
  for
    edit in [
      [(2, bits(0))],
      [(2, bits(-1))],
      [(2, bits(129))],
      [(2, 0x7FC00000U)],
      // More than eight texels at this step, and less than half of one.
      [(2, bits(65))],
      [(2, bits(3.9))],
      [(3, 0xFFFFFFF8U)],
      [(3, 3U)],
      [(5, 0U)],
      [(5, 801U)],
      [(5, 0x7FFFFFF8U)],
      [(6, 0x80000000U)],
      [(7, 0U)],
      [(7, 3U)],
      [(7, 32U)],
      [(11, 1U)],
      // The page is no single quad here, but a clip and text are no quad at all.
      [(1, 6U)],
    ] {
    assert_eq(answer(BLUR_CAPS, edit), UnsupportedFeature)
  }
  // Any opacity, tint and key will do.
  assert_eq(
    answer(BLUR_CAPS, [(7, 8U), (8, 0U), (9, 0U), (10, 0xFFFFFFFFU)]),
    Accepted,
  )
}

///|
test "an export states the blur" {
  let (scene, _) = blur_scene([
    page_box,
    (blur_box(100, 100, 50, 50), blur_paint),
  ])
  let (base, side) = blur_packet(scene)
  let svg = @engine.nbfp_to_svg_ext(base, side, BLUR_CAPS)
  assert_true(
    svg.contains(
      "<g data-backdrop-blur-bits=\"41a00000\" data-source=\"136,136,224,224\" data-step=\"8\" data-opacity=\"65535\" data-tint=\"",
    ),
  )
  assert_true(
    @engine.audit_scene_ext(scene, base, side, BLUR_CAPS).packet_status is Pass,
  )
}

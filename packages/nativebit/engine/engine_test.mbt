///|
fn read_u16_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() | (buf[off + 1].to_uint() << 8)
}

///|
fn read_u32_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() |
  (buf[off + 1].to_uint() << 8) |
  (buf[off + 2].to_uint() << 16) |
  (buf[off + 3].to_uint() << 24)
}

///|
test "immutable LayoutStyle packs 6 Dim kinds in logical pt" {
  let s = @engine.LayoutStyle::default()
    .with_w(Pt(320.0))
    .with_h(Pct(50.0))
    .with_min_w(Pt(100.0))
    .with_max_h(Pct(90.0))
  assert_eq(s.w(), Pt(320.0))
  assert_eq(s.h(), Pct(50.0))
  assert_eq(s.min_w(), Pt(100.0))
  assert_eq(s.min_h(), Auto)
  assert_eq(s.max_w(), Auto)
  assert_eq(s.max_h(), Pct(90.0))
  let s2 = s.with_w(Auto)
  assert_eq(s.w(), Pt(320.0)) // original value is immutable
  assert_eq(s2.w(), Auto)
  assert_eq(s2.h(), Pct(50.0))
}

///|
test "Scene::reconcile preserves keyed StableId, handles duplicates, mixed keys, kind change, and scroll" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()

  let r0 = arena.push_box(-1, 1UL, @engine.LayoutStyle::default(), None, -1, -1)
  let _ = arena.push_box(r0, 10UL, @engine.LayoutStyle::default(), None, 0, 0)
  let _ = arena.push_box(r0, 20UL, @engine.LayoutStyle::default(), None, 0, 1)
  arena.set_root(r0)
  scene.reconcile(arena)

  let kids0 = scene.children_ids(scene.root_id())
  assert_eq(kids0.length(), 2)
  let id10 = kids0[0]
  let id20 = kids0[1]
  scene.set_scroll_offset(id20, 0.0, 42.0)

  // Frame 2: swap order of keyed children (20 before 10) -> StableIds and scroll stay intact
  arena.clear()
  let r1 = arena.push_box(-1, 1UL, @engine.LayoutStyle::default(), None, -1, -1)
  let _ = arena.push_box(r1, 20UL, @engine.LayoutStyle::default(), None, 0, 1)
  let _ = arena.push_box(r1, 10UL, @engine.LayoutStyle::default(), None, 0, 0)
  arena.set_root(r1)
  scene.reconcile(arena)

  let kids1 = scene.children_ids(scene.root_id())
  assert_eq(kids1[0], id20)
  assert_eq(kids1[1], id10)
  assert_eq(scene.scroll_offset(id20), Some((0.0, 42.0)))

  // Frame 3: remove key 10, change key 20 Box->Text, add duplicate keys and unkeyed
  arena.clear()
  let r2 = arena.push_box(-1, 1UL, @engine.LayoutStyle::default(), None, -1, -1)
  let _ = arena.push_text(
    r2,
    20UL,
    @engine.LayoutStyle::default(),
    None,
    "line1\n\"quoted\" 🚀",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let _ = arena.push_box(r2, 30UL, @engine.LayoutStyle::default(), None, 0, 2)
  let _ = arena.push_box(r2, 30UL, @engine.LayoutStyle::default(), None, 0, 3)
  let _ = arena.push_box(r2, 0UL, @engine.LayoutStyle::default(), None, -1, -1)
  arena.set_root(r2)
  scene.reconcile(arena)

  assert_false(scene.is_valid(id10))
  assert_false(scene.is_valid(id20)) // kind changed Box -> Text
  let kids2 = scene.children_ids(scene.root_id())
  assert_eq(kids2.length(), 4)
  assert_true(kids2[0].gen > id20.gen || kids2[0].idx != id20.idx)
  // dump_tree escapes newlines and quotes so each node stays on one line
  let dump = scene.dump_tree()
  assert_true(dump.contains("text=\"line1\\n\\\"quoted\\\" 🚀\""))
}

///|
test "Scene::set_layout_rect sanitizes NaN/Inf and abs_rect subtracts scroll" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let clip_root : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    overflow: Clip,
  }
  let r = arena.push_box(-1, 1UL, clip_root, None, -1, -1)
  let _ = arena.push_box(r, 2UL, @engine.LayoutStyle::default(), None, -1, -1)
  arena.set_root(r)
  scene.reconcile(arena)

  let root = scene.root_id()
  let child = scene.children_ids(root)[0]
  let nan = Float::from_double(0.0 / 0.0)
  let inf = Float::from_double(1.0 / 0.0)
  scene.set_layout_rect(root, {
    x: nan,
    y: inf,
    w: 200.0,
    h: 100.0,
    content_w: 200.0,
    content_h: 500.0,
  })
  assert_eq(
    scene.layout_rect(root),
    Some({
      x: 0.0,
      y: 0.0,
      w: 200.0,
      h: 100.0,
      content_w: 200.0,
      content_h: 500.0,
    }),
  )
  scene.set_layout_rect(child, {
    x: 5.0,
    y: 80.0,
    w: 190.0,
    h: 40.0,
    content_w: 190.0,
    content_h: 40.0,
  })
  scene.set_scroll_offset(root, nan, 35.0)
  assert_eq(scene.abs_rect(child), Some(@nb.Rect::new(5.0, 45.0, 190.0, 40.0)))
}

///|
test "DeterministicMetricsShaper keeps UTF-16 surrogate pairs indivisible across wraps" {
  let s1 = @engine.DeterministicMetricsShaper::new()
  let s2 = @engine.DeterministicMetricsShaper::new()
  let p1 = s1.shape_paragraph("Hello 你好\nWorld", 16.0, 100.0)
  let p2 = s2.shape_paragraph("Hello 你好\nWorld", 16.0, 100.0)
  assert_eq(p1, p2)
  assert_eq(p1.shape_id, 1U)
  assert_eq(p1.lines.length(), 2)

  // Narrow width (< 1em) MUST NOT split a single Emoji surrogate pair (2 UTF-16 code units)
  let p_emoji = s1.shape_paragraph("🚀", 14.0, 10.0)
  assert_eq(p_emoji.shape_id, 2U)
  assert_eq(p_emoji.lines.length(), 1)
  assert_eq(p_emoji.lines[0].utf16_start, 0)
  assert_eq(p_emoji.lines[0].utf16_len, 2)

  // Wrap right before Emoji so "ab" is line 0 (len 2) and "🚀" stays intact on line 1 (start 2, len 2)
  let p_mix = s1.shape_paragraph("ab🚀", 14.0, 25.0)
  assert_eq(p_mix.lines.length(), 2)
  assert_eq(p_mix.lines[0].utf16_start, 0)
  assert_eq(p_mix.lines[0].utf16_len, 2)
  assert_eq(p_mix.lines[1].utf16_start, 2)
  assert_eq(p_mix.lines[1].utf16_len, 2)
}

///|
test "PacketEncoder prevents Int32 clip overflow and reports clip stack errors" {
  let enc = @engine.PacketEncoder::new(
    1U,
    100,
    100,
    1.0,
    @nb.Color::transparent(),
  )
  // Int32 overflow regression: 1 + 2147483647 must clamp to 100 -> width 99 (not 0)
  enc.push_clip(1, 0, 2147483647, 1)
  let q : @engine.NbQuad = {
    x: 2.0,
    y: 0.0,
    w: 10.0,
    h: 1.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::rgb(255, 0, 0),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  enc.push_quad(q, 1.0)
  // Unclosed clip stack MUST error on finish
  let unclosed = Ok(enc.finish()) catch { e => Err(e) }
  assert_true(unclosed is Err(UnclosedClipStack(1)))

  enc.pop_clip()
  let pkt = enc.finish()
  // PushClip at offset 64: x=1, y=0, w=99, h=1
  assert_eq(read_u32_le(pkt, 64 + 4), 1U)
  assert_eq(read_u32_le(pkt, 64 + 12), 99U)
  assert_eq(read_u32_le(pkt, 32), 1U) // quad survived

  // Underflow check
  let enc2 = @engine.PacketEncoder::new(
    2U,
    100,
    100,
    1.0,
    @nb.Color::transparent(),
  )
  let underflow = Ok(enc2.pop_clip()) catch { e => Err(e) }
  assert_true(underflow is Err(ClipStackUnderflow))

  // Overflow check
  for i = 0; i < @engine.max_clip_depth; i = i + 1 {
    enc2.push_clip(0, 0, 100, 100)
  }
  let overflow = Ok(enc2.push_clip(0, 0, 100, 100)) catch { e => Err(e) }
  assert_true(overflow is Err(ClipStackOverflow(64)))
  for i = 0; i < @engine.max_clip_depth; i = i + 1 {
    enc2.pop_clip()
  }
  let recovered = @engine.decode_packet(enc2.finish())
  assert_eq(recovered.cmds.length(), 2 * @engine.max_clip_depth)
}

///|
test "PacketEncoder uses the current parent and restores drawing when reusing clip depths" {
  let enc = @engine.PacketEncoder::new(
    1U,
    64,
    64,
    1.0,
    @nb.Color::transparent(),
  )
  let quad : @engine.NbQuad = {
    x: 35.0,
    y: 35.0,
    w: 2.0,
    h: 2.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::rgb(255, 0, 0),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  enc.push_clip(0, 0, 20, 20)
  enc.push_clip(2, 2, 12, 12)
  enc.push_clip(4, 4, 4, 4)
  enc.pop_clip()
  enc.pop_clip()
  enc.pop_clip()

  enc.push_clip(30, 30, 20, 20)
  enc.push_clip(45, 40, 15, 15)
  enc.pop_clip()
  enc.push_clip(50, 35, 5, 5)
  enc.push_quad(quad, 1.0)
  enc.pop_clip()
  enc.push_quad(quad, 1.0)
  enc.pop_clip()

  let frame = @engine.decode_packet(enc.finish())
  assert_eq(frame.cmds, [
    PushClip(0, 0, 20, 20, 0U),
    PushClip(2, 2, 12, 12, 0U),
    PushClip(4, 4, 4, 4, 0U),
    PopClip,
    PopClip,
    PopClip,
    PushClip(30, 30, 20, 20, 0U),
    PushClip(45, 40, 5, 10, 0U),
    PopClip,
    PushClip(50, 35, 0, 5, 0U),
    PopClip,
    DrawQuadRange(0U, 1U),
    PopClip,
  ])
  assert_eq(frame.quads.length(), 1)
}

///|
test "PacketEncoder writes 64B header, 32B opcodes, 64B quads, empty clip, and shadow exemption" {
  let enc = @engine.PacketEncoder::new(
    7U,
    1600,
    1000,
    2.0,
    @nb.Color::rgb(12, 14, 18),
  )
  let shadow_only : @engine.NbQuad = {
    x: 100.0,
    y: 100.0,
    w: 200.0,
    h: 80.0,
    r_tl: 12.0,
    r_tr: 12.0,
    r_br: 12.0,
    r_bl: 12.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 10.0,
    shadow: @nb.Color::rgba(0, 0, 0, 120),
    shadow_offset_y: 8.0,
    shadow_offset_x: -4.0,
  }
  assert_false(@engine.quad_is_fully_transparent(shadow_only))
  let bounds = @engine.quad_paint_bounds_px(shadow_only)
  assert_eq(bounds, @nb.Rect::new(65.0, 77.0, 262.0, 142.0))

  enc.push_clip(0, 0, 800, 600)
  enc.push_quad(shadow_only, 0.5)
  enc.push_shape(3U, 0U, 2U, 120.0, 140.0, @nb.Color::rgb(255, 255, 255), 0.5)
  // Empty clip intersection MUST still push/pop balanced opcodes and skip enclosed draws
  enc.push_clip(900, 900, 100, 100)
  enc.push_quad(shadow_only, 1.0)
  enc.push_shape(4U, 0U, 1U, 0.0, 0.0, @nb.Color::rgb(255, 255, 255), 1.0)
  enc.pop_clip()
  enc.pop_clip()

  let pkt = enc.finish()
  assert_eq(read_u32_le(pkt, 0), 0x5046424EU)
  assert_eq(read_u16_le(pkt, 4), 1U)
  assert_eq(read_u32_le(pkt, 8), 7U)
  assert_eq(read_u32_le(pkt, 28), 6U)
  assert_eq(read_u32_le(pkt, 32), 1U)
  assert_eq(read_u32_le(pkt, 36), 64U)
  assert_eq(read_u32_le(pkt, 40), 256U)
  assert_eq(read_u32_le(pkt, 44), 320U)
  assert_eq(read_u32_le(pkt, 48), 0U)
  assert_eq(read_u32_le(pkt, 52), 0U)
  assert_eq(pkt.length(), 320)

  assert_eq(read_u32_le(pkt, 128), 3U)
  assert_eq(read_u32_le(pkt, 132), 3U)
  assert_eq(read_u16_le(pkt, 156), 32768U)
  assert_eq(read_u16_le(pkt, 158), 0U)

  assert_eq(read_u32_le(pkt, 256 + 48), @nb.Color::rgba(0, 0, 0, 60).to_uint())
  assert_eq(read_u32_le(pkt, 256 + 52), (8.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(pkt, 256 + 56), (-4.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(pkt, 256 + 60), 0U)

  // Zero-area quads (w <= 0 or h <= 0) must produce empty bounds and be skipped on encode
  let zero_w : @engine.NbQuad = {
    ..shadow_only,
    x: 8.5,
    y: 0.0,
    w: 0.0,
    h: 12.0,
    fill: @nb.Color::rgb(255, 255, 255),
  }
  assert_eq(
    @engine.quad_paint_bounds_px(zero_w),
    @nb.Rect::new(8.5, 0.0, 0.0, 0.0),
  )
  let enc_z = @engine.PacketEncoder::new(
    8U,
    100,
    100,
    1.0,
    @nb.Color::transparent(),
  )
  enc_z.push_quad(zero_w, 1.0)
  let pkt_z = enc_z.finish()
  assert_eq(read_u32_le(pkt_z, 32), 0U)
}

///|
test "reconcile matches the suffix by key occurrence and unkeyed ordinal" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default()
  fn update(
    keys : Array[UInt64],
    text_index : Int32,
  ) -> Array[@engine.StableId] {
    arena.clear()
    let root = arena.push_box(-1, 1UL, layout, None, -1, -1)
    arena.set_root(root)
    for i, key in keys {
      if i == text_index {
        let t = arena.push_text(
          root,
          key,
          layout,
          None,
          "t",
          @engine.TextStyle::default(),
          0,
          i,
        )
        arena.set_text_target(root, t)
      } else {
        let _ = arena.push_box(root, key, layout, None, 0, i)
      }
    }
    scene.clear_dirty(@engine.dirty_layout)
    scene.reconcile(arena)
    scene.children_ids(scene.root_id())
  }
  let ids = update([7, 0, 7, 9, 0, 7], 3)
  assert_eq(update([7, 0, 7, 9, 0, 7], 3), ids)
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)
  let moved = update([7, 0, 9, 7, 7, 0], 2)
  assert_eq(moved, [ids[0], ids[1], ids[3], ids[2], ids[5], ids[4]])
  assert_eq(scene.text_slot_of(scene.root_id()), ids[3])
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, @engine.dirty_layout)
  let trimmed = update([7, 0, 9], 2)
  assert_eq(trimmed, [ids[0], ids[1], ids[3]])
  assert_false(scene.is_valid(ids[2]))
  assert_false(scene.is_valid(ids[4]))
  assert_false(scene.is_valid(ids[5]))
  let grown = update([7, 0, 9, 7], 1)
  assert_eq(grown[0], ids[0])
  assert_false(scene.is_valid(ids[1]))
  assert_false(scene.is_valid(ids[3]))
  assert_eq(scene.text_slot_of(scene.root_id()), grown[1])
  assert_eq(update([], -1), [])
  assert_false(scene.text_slot_of(scene.root_id()).is_present())
}

///|
test "scene encoders agree on post-opacity shadow culling and quad batching" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default()
  let root = arena.push_box(-1, 1UL, layout, None, -1, -1)
  arena.set_root(root)
  for alpha in [200, 0, 100] {
    let paint = @engine.PaintStyle::{
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(100, 120, 130),
      shadows: [
        @engine.Shadow::new(
          @nb.Color::rgba(10, 20, 30, alpha),
          offset_x_pt=-30.0,
        ),
      ],
      opacity: 0.5,
    }
    let _ = arena.push_box(root, 0UL, layout, Some(paint), -1, -1)
  }
  scene.reconcile(arena)
  for id in scene.children_ids(scene.root_id()) {
    scene.set_layout_rect(id, {
      ..@engine.LayoutRect::zero(),
      x: 40.0,
      w: 8.0,
      h: 8.0,
    })
  }
  let clear = @nb.Color::transparent()
  let base = scene.encode(32.0, 32.0, 1.0, clear)
  let presented = scene.encode_presented(32.0, 32.0, 1.0, clear)
  let (ext, _, _) = scene.encode_ext(32.0, 32.0, 1.0, clear, 0U)
  for packet in [base, presented, ext] {
    let frame = @engine.decode_packet(packet)
    assert_eq(frame.header.cmd_count, 1U)
    assert_eq(frame.quads.length(), 2)
    assert_eq(frame.quads[0].fill.a(), 128)
    assert_eq(frame.quads[0].shadow.a(), 100)
    assert_eq(frame.quads[1].shadow.a(), 50)
  }
}

///|
test "nested scissors cull children and restore the parent clip for siblings" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default()
  let clipped = { ..layout, overflow: Clip, }
  let paint = @engine.PaintStyle::{
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(10, 20, 30),
  }
  let root = arena.push_box(-1, 1UL, clipped, None, -1, -1)
  let inner = arena.push_box(root, 2UL, clipped, None, -1, -1)
  let _ = arena.push_box(inner, 3UL, layout, Some(paint), -1, -1)
  let _ = arena.push_box(root, 4UL, layout, Some(paint), -1, -1)
  arena.set_root(root)
  scene.reconcile(arena)
  let children = scene.children_ids(scene.root_id())
  let leaf = scene.children_ids(children[0])[0]
  let rect = @engine.LayoutRect::zero()
  scene.set_layout_rect(scene.root_id(), {
    ..rect,
    x: 5.0,
    y: 4.0,
    w: 30.0,
    h: 10.0,
  })
  scene.set_layout_rect(children[0], {
    ..rect,
    x: 5.0,
    y: -3.0,
    w: 12.0,
    h: 20.0,
  })
  scene.set_layout_rect(leaf, { ..rect, x: 15.0, y: 4.0, w: 4.0, h: 4.0, })
  scene.set_layout_rect(children[1], {
    ..rect,
    x: 20.0,
    y: 1.0,
    w: 4.0,
    h: 4.0,
  })
  let clear = @nb.Color::transparent()
  let base = scene.encode(32.0, 32.0, 1.0, clear)
  let presented = scene.encode_presented(32.0, 32.0, 1.0, clear)
  let (ext, _, _) = scene.encode_ext(32.0, 32.0, 1.0, clear, 0U)
  for packet in [base, presented, ext] {
    let frame = @engine.decode_packet(packet)
    assert_eq(frame.cmds, [
      PushClip(5, 4, 27, 10, 0U),
      PushClip(10, 4, 12, 10, 0U),
      PopClip,
      DrawQuadRange(0U, 1U),
      PopClip,
    ])
  }
}

///|
test "base and extended packets inherit opacity without dimming siblings" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default()
  let half = { ..@engine.PaintStyle::default(), opacity: 0.5, }
  let ink = { ..half, bg: @nb.Color::rgb(100, 120, 130), }
  let root = arena.push_box(-1, 1UL, layout, None, -1, -1)
  arena.set_root(root)
  let parent = arena.push_box(root, 2UL, layout, Some(half), -1, -1)
  let _ = arena.push_box(parent, 3UL, layout, Some(ink), -1, -1)
  let _ = arena.push_box(root, 4UL, layout, Some(ink), -1, -1)
  scene.reconcile(arena)
  let children = scene.children_ids(scene.root_id())
  let leaf = scene.children_ids(children[0])[0]
  let rect = { ..@engine.LayoutRect::zero(), w: 8.0, h: 8.0, }
  scene.set_layout_rect(leaf, rect)
  scene.set_layout_rect(children[1], { ..rect, x: 8.0, })
  let clear = @nb.Color::transparent()
  let base = scene.encode(32.0, 32.0, 1.0, clear)
  let (extended, _, _) = scene.encode_ext(32.0, 32.0, 1.0, clear, 0U)
  for packet in [base, extended] {
    let frame = @engine.decode_packet(packet)
    assert_eq(frame.quads.length(), 2)
    assert_eq(frame.quads[0].fill.a(), 64)
    assert_eq(frame.quads[1].fill.a(), 128)
  }
}

///|
fn ev_w16(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push((v & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
}

///|
fn ev_w32(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push((v & 0xFFU).to_byte())
  buf.push(((v >> 8) & 0xFFU).to_byte())
  buf.push(((v >> 16) & 0xFFU).to_byte())
  buf.push(((v >> 24) & 0xFFU).to_byte())
}

///|
fn ev_w64(buf : Array[Byte], v : UInt64) -> Unit {
  ev_w32(buf, (v & 0xFFFF_FFFFUL).to_uint())
  ev_w32(buf, ((v >> 32) & 0xFFFF_FFFFUL).to_uint())
}

///|
fn ev_wf32(buf : Array[Byte], v : Float) -> Unit {
  ev_w32(buf, v.reinterpret_as_uint())
}

///|
fn ev_pad4(buf : Array[Byte]) -> Unit {
  while buf.length() % 4 != 0 {
    buf.push(b'\x00')
  }
}

///|
fn ev_write_utf16(buf : Array[Byte], s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    ev_w16(buf, s.code_unit_at(i).to_int().reinterpret_as_uint())
  }
}

///|
fn to_fixed_bytes(arr : Array[Byte]) -> FixedArray[Byte] {
  let out = FixedArray::make(arr.length(), b'\x00')
  for i = 0; i < arr.length(); i = i + 1 {
    out[i] = arr[i]
  }
  out
}

///|
fn count_opcode(pkt : FixedArray[Byte], tag : UInt32) -> Int32 {
  let cmd_count = read_u32_le(pkt, 28).reinterpret_as_int()
  let cmd_off = read_u32_le(pkt, 36).reinterpret_as_int()
  let mut hits = 0
  for i = 0; i < cmd_count; i = i + 1 {
    if read_u32_le(pkt, cmd_off + i * 32) == tag {
      hits = hits + 1
    }
  }
  hits
}

///|
test "Flexbox border-box Row layout with padding, gap, flex_grow, and AlignItems::Center" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()

  let root_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(100.0)),
    direction: Row,
    align_items: Center,
    gap: 10.0,
    pad_l: 10.0,
    pad_r: 10.0,
    pad_t: 10.0,
    pad_b: 10.0,
    border_width: 2.0,
  }
  let c0_st = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(36.0))
  let c1_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_h(Pt(20.0)),
    flex_grow: 1.0,
  }
  let c2_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
    flex_grow: 2.0,
  }
  let r = arena.push_box(-1, 1UL, root_st, None, -1, -1)
  let _ = arena.push_box(r, 2UL, c0_st, None, -1, -1)
  let _ = arena.push_box(r, 3UL, c1_st, None, -1, -1)
  let _ = arena.push_box(r, 4UL, c2_st, None, -1, -1)
  arena.set_root(r)
  scene.reconcile(arena)
  scene.layout(800.0, 600.0, shaper)

  let kids = scene.children_ids(scene.root_id())
  let r0 = scene.layout_rect(kids[0]).unwrap()
  let r1 = scene.layout_rect(kids[1]).unwrap()
  let r2 = scene.layout_rect(kids[2]).unwrap()
  assert_eq(r0.x, (12.0 : Float))
  assert_eq(r0.y, (32.0 : Float))
  assert_eq(r0.w, (100.0 : Float))
  assert_eq(r0.h, (36.0 : Float))
  assert_eq(r1.x, (122.0 : Float))
  assert_eq(r1.y, (40.0 : Float))
  assert_true((r1.w - (256.0 : Float) / (3.0 : Float)).abs() < (0.01 : Float))
  assert_true((r2.w - (512.0 : Float) / (3.0 : Float)).abs() < (0.01 : Float))
  assert_eq(r2.y, (30.0 : Float))
}

///|
test "Flexbox Text max_w wrapping, Row flex_shrink height re-measure, and Pct basis inside Auto parent" {
  let shaper = @engine.DeterministicMetricsShaper::new()

  // (a) Column w=400, AlignItems::Start, Text max_w=Pt(50) with 20 'a's -> wraps to 4 lines, rect.h == content_h
  let arena_a = @engine.FrameArena::new()
  let scene_a = @engine.Scene::new()
  let root_a : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    direction: Column,
    align_items: Start,
  }
  let txt_st = @engine.LayoutStyle::default().with_max_w(Pt(50.0))
  let ra = arena_a.push_box(-1, 1UL, root_a, None, -1, -1)
  let _ = arena_a.push_text(
    ra,
    2UL,
    txt_st,
    None,
    "aaaaaaaaaaaaaaaaaaaa",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let _ = arena_a.push_box(
    ra,
    3UL,
    @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
    None,
    -1,
    -1,
  )
  arena_a.set_root(ra)
  scene_a.reconcile(arena_a)
  scene_a.layout(400.0, 300.0, shaper)
  let kids_a = scene_a.children_ids(scene_a.root_id())
  let r_txt = scene_a.layout_rect(kids_a[0]).unwrap()
  let r_next = scene_a.layout_rect(kids_a[1]).unwrap()
  assert_eq(r_txt.h, r_txt.content_h)
  assert_true(r_txt.h > (50.0 : Float)) // 4 lines * 16.8 = 67.2
  assert_eq(r_next.y, r_txt.h) // next sibling placed cleanly below wrapped text

  // (b) Row w=200, h=Auto, align=Start: Box(w=100,h=10,shrink=0) + Text("aaaaaaaaaaaaaaaaaaaa", shrink=1)
  let arena_b = @engine.FrameArena::new()
  let scene_b = @engine.Scene::new()
  let row_b : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)),
    direction: Row,
    align_items: Start,
  }
  let rb = arena_b.push_box(-1, 1UL, row_b, None, -1, -1)
  let _ = arena_b.push_box(
    rb,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(10.0)),
      flex_shrink: 0.0,
    },
    None,
    -1,
    -1,
  )
  let _ = arena_b.push_text(
    rb,
    3UL,
    @engine.LayoutStyle::default(),
    None,
    "aaaaaaaaaaaaaaaaaaaa",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena_b.set_root(rb)
  scene_b.reconcile(arena_b)
  scene_b.layout(200.0, 400.0, shaper)
  let r_row = scene_b.layout_rect(scene_b.root_id()).unwrap()
  let r_t2 = scene_b
    .layout_rect(scene_b.children_ids(scene_b.root_id())[1])
    .unwrap()
  assert_eq(r_t2.h, r_t2.content_h)
  assert_true(r_t2.h > (30.0 : Float)) // wrapped to 2 lines (33.6 pt)
  assert_eq(r_row.h, r_t2.h) // Auto-height Row expands to fit wrapped Text

  // (c) Auto-width Row inside Column(w=200, align=Start): width and wrapped height MUST stay consistent
  let arena_h = @engine.FrameArena::new()
  let scene_h = @engine.Scene::new()
  let col_h : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(300.0)),
    direction: Column,
    align_items: Start,
  }
  let auto_row : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Start,
  }
  let rh = arena_h.push_box(-1, 1UL, col_h, None, -1, -1)
  let row_idx = arena_h.push_box(rh, 2UL, auto_row, None, -1, -1)
  let _ = arena_h.push_text(
    row_idx,
    3UL,
    @engine.LayoutStyle::default(),
    None,
    "aaaaaaaaaaaaaaaaaaaa",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let _ = arena_h.push_box(
    row_idx,
    4UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(10.0)),
      flex_shrink: 0.0,
    },
    None,
    -1,
    -1,
  )
  arena_h.set_root(rh)
  scene_h.reconcile(arena_h)
  scene_h.layout(200.0, 300.0, shaper)
  let row_id_h = scene_h.children_ids(scene_h.root_id())[0]
  let r_row_h = scene_h.layout_rect(row_id_h).unwrap()
  let r_txt_h = scene_h.layout_rect(scene_h.children_ids(row_id_h)[0]).unwrap()
  assert_true(r_row_h.w <= (200.01 : Float))
  assert_eq(r_txt_h.h, r_txt_h.content_h)
  assert_eq(r_row_h.h, r_txt_h.h)

  // (d) Pct inside Auto-height card resolves as Auto (not 50% of grandparent 600pt)
  let arena_c = @engine.FrameArena::new()
  let scene_c = @engine.Scene::new()
  let root_c = @engine.LayoutStyle::default()
    .with_w(Pt(400.0))
    .with_h(Pt(600.0))
  let card_c = @engine.LayoutStyle::default().with_w(Pt(200.0))
  let child_c = @engine.LayoutStyle::default()
    .with_w(Pt(100.0))
    .with_h(Pct(50.0))
  let rc = arena_c.push_box(-1, 1UL, root_c, None, -1, -1)
  let card_idx = arena_c.push_box(rc, 2UL, card_c, None, -1, -1)
  let _ = arena_c.push_box(card_idx, 3UL, child_c, None, -1, -1)
  arena_c.set_root(rc)
  scene_c.reconcile(arena_c)
  scene_c.layout(400.0, 600.0, shaper)
  let card_id = scene_c.children_ids(scene_c.root_id())[0]
  let child_id = scene_c.children_ids(card_id)[0]
  assert_eq(scene_c.layout_rect(card_id).unwrap().h, (0.0 : Float))
  assert_eq(scene_c.layout_rect(child_id).unwrap().h, (0.0 : Float))
}

///|
test "Flexbox Column SpaceBetween, Stretch, and 2-slot quantized measure cache hits" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()

  let root_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(300.0)),
    direction: Column,
    align_items: Stretch,
    justify_content: SpaceBetween,
  }
  let top_st = @engine.LayoutStyle::default().with_h(Pt(50.0))
  let bot_st = @engine.LayoutStyle::default().with_h(Pt(70.0))
  let r = arena.push_box(-1, 1UL, root_st, None, -1, -1)
  let _ = arena.push_box(r, 2UL, top_st, None, -1, -1)
  let _ = arena.push_box(r, 3UL, bot_st, None, -1, -1)
  arena.set_root(r)
  scene.reconcile(arena)

  scene.reset_measure_cache_stats()
  scene.layout(200.0, 300.0, shaper)
  let kids = scene.children_ids(scene.root_id())
  let rt = scene.layout_rect(kids[0]).unwrap()
  let rb = scene.layout_rect(kids[1]).unwrap()
  assert_eq(rt.w, (200.0 : Float))
  assert_eq(rt.y, (0.0 : Float))
  assert_eq(rb.w, (200.0 : Float))
  assert_eq(rb.y, (230.0 : Float))

  scene.reset_measure_cache_stats()
  scene.layout(200.0, 300.0, shaper)
  let (hits, misses) = scene.measure_cache_stats()
  assert_true(hits > 0)
  assert_eq(misses, 0)
}

///|
test "Scene::encode syncs host font_epoch, clips Text, emits per-line DrawShape, ignores Visible scroll, and clamps huge clips" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  // Simulate a new window joining a host already at font_epoch = 2
  let shaper = @engine.DeterministicMetricsShaper::new(font_epoch=2U)

  assert_eq(@engine.snap_edge_px(10.3, 1.5), 15)
  assert_eq(@engine.snap_edge_px(20.3, 1.5), 30)

  let root_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    overflow: Visible,
  }
  let text_clip_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(20.0)),
    overflow: Clip,
  }
  let r = arena.push_box(-1, 1UL, root_st, None, -1, -1)
  let _ = arena.push_text(
    r,
    2UL,
    text_clip_st,
    None,
    "LineA\nLineB",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena.set_root(r)
  scene.reconcile(arena)
  // Retained scroll on an Overflow::Visible root MUST NOT shift children
  scene.set_scroll_offset(scene.root_id(), 0.0, 50.0)
  scene.layout(200.0, 100.0, shaper)

  assert_eq(scene.font_epoch(), 2U)
  let txt_id = scene.children_ids(scene.root_id())[0]
  assert_eq(scene.abs_rect(txt_id).unwrap().y, (0.0 : Float))

  let pkt = scene.encode(200.0, 100.0, 2.0, @nb.Color::rgb(0, 0, 0))
  // Commands: PushClip (for Clip Text), DrawShape(line 0, count 1), DrawShape(line 1, count 1), PopClip
  assert_eq(read_u32_le(pkt, 28), 4U)
  assert_eq(read_u32_le(pkt, 64), 0U) // PushClip
  assert_eq(read_u32_le(pkt, 96), 3U) // DrawShape line 0
  assert_eq(read_u32_le(pkt, 96 + 8), 0U) // line_start = 0
  assert_eq(read_u32_le(pkt, 96 + 12), 1U) // line_count = 1
  assert_eq(read_u32_le(pkt, 128), 3U) // DrawShape line 1
  assert_eq(read_u32_le(pkt, 128 + 8), 1U) // line_start = 1
  assert_eq(read_u32_le(pkt, 128 + 12), 1U) // line_count = 1
  assert_eq(read_u32_le(pkt, 160), 1U) // PopClip

  // Huge coordinates crossing viewport [-1.5e9, +1.5e9] MUST clamp cleanly to [0, 100] (width 100, not 0)
  let arena_big = @engine.FrameArena::new()
  let scene_big = @engine.Scene::new()
  let big_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    overflow: Clip,
  }
  let rb = arena_big.push_box(-1, 1UL, big_st, None, -1, -1)
  arena_big.set_root(rb)
  scene_big.reconcile(arena_big)
  scene_big.set_layout_rect(scene_big.root_id(), {
    x: -1_500_000_000.0,
    y: 0.0,
    w: 3_000_000_000.0,
    h: 100.0,
    content_w: 3_000_000_000.0,
    content_h: 100.0,
  })
  let pkt_big = scene_big.encode(100.0, 100.0, 1.0, @nb.Color::transparent())
  assert_eq(read_u32_le(pkt_big, 64), 0U) // PushClip
  assert_eq(read_u32_le(pkt_big, 64 + 4), 0U) // x = 0
  assert_eq(read_u32_le(pkt_big, 64 + 12), 100U) // w = 100
  assert_eq(count_opcode(pkt_big, 1U), 1) // PopClip
}

///|
test "decode_event_ring decodes Pointer, Scroll, composite Key (with IME & Emoji), and HostSignal" {
  let raw : Array[Byte] = []

  ev_w16(raw, 1U)
  ev_w16(raw, 32U)
  ev_w32(raw, 7U)
  ev_w64(raw, 1000UL)
  ev_w32(raw, 42U)
  raw.push(b'\x00')
  raw.push(b'\x00')
  ev_w16(raw, @engine.mod_shift)
  ev_wf32(raw, 12.5)
  ev_wf32(raw, 34.25)

  ev_w16(raw, 2U)
  ev_w16(raw, 40U)
  ev_w32(raw, 7U)
  ev_w64(raw, 2000UL)
  raw.push(b'\x00')
  raw.push(b'\x02')
  raw.push(b'\x01')
  raw.push(b'\x00')
  ev_w16(raw, 0U)
  ev_w16(raw, 0U)
  ev_wf32(raw, 50.0)
  ev_wf32(raw, 60.0)
  ev_wf32(raw, 0.0)
  ev_wf32(raw, -18.0)

  let key_body : Array[Byte] = []
  ev_w32(key_body, 36U)
  ev_w16(key_body, @engine.mod_meta)
  key_body.push(b'\x00')
  key_body.push(b'\x01')
  ev_w16(key_body, 1U)
  ev_w16(key_body, 5U)
  ev_w32(key_body, 9U) // ime_session_id
  ev_w64(key_body, 42UL) // ime_edit_seq
  ev_write_utf16(key_body, "a")
  ev_pad4(key_body)

  ev_w16(key_body, 0U)
  ev_w16(key_body, 20U)
  ev_w32(key_body, (-1).reinterpret_as_uint())
  ev_w32(key_body, 0U)
  ev_w16(key_body, 2U)
  ev_w16(key_body, 0U)
  ev_write_utf16(key_body, "🚀")

  ev_w16(key_body, 1U)
  ev_w16(key_body, 8U)
  ev_w32(key_body, 8U)

  ev_w16(key_body, 2U)
  ev_w16(key_body, 40U)
  ev_w32(key_body, (-1).reinterpret_as_uint())
  ev_w32(key_body, (-1).reinterpret_as_uint())
  ev_w32(key_body, 0U)
  ev_w32(key_body, 2U)
  ev_w16(key_body, 2U)
  ev_w16(key_body, 1U)
  ev_write_utf16(key_body, "你好")
  ev_w32(key_body, 0U)
  ev_w32(key_body, 2U)
  ev_w32(key_body, 1U)

  ev_w16(key_body, 3U)
  ev_w16(key_body, 4U)

  ev_w16(key_body, 4U)
  ev_w16(key_body, 12U)
  ev_w64(key_body, 777UL)

  ev_w16(raw, 3U)
  ev_w16(raw, (16 + key_body.length()).reinterpret_as_uint())
  ev_w32(raw, 7U)
  ev_w64(raw, 3000UL)
  for i = 0; i < key_body.length(); i = i + 1 {
    raw.push(key_body[i])
  }

  ev_w16(raw, 4U)
  ev_w16(raw, 32U)
  ev_w32(raw, 7U)
  ev_w64(raw, 4000UL)
  ev_w32(raw, 0U)
  ev_w32(raw, 1U)
  ev_wf32(raw, 0.0)
  ev_wf32(raw, 0.0)

  let events = @engine.decode_event_ring(to_fixed_bytes(raw))
  assert_eq(events.length(), 4)
  assert_eq(
    events[0],
    Pointer(7U, 1000UL, 42U, Down, Primary, @engine.mod_shift, 12.5, 34.25),
  )
  assert_eq(
    events[1],
    Scroll(7U, 2000UL, None, Changed, true, 0U, 50.0, 60.0, 0.0, -18.0),
  )
  assert_eq(
    events[2],
    Key(7U, 3000UL, 36U, @engine.mod_meta, Down, true, false, 9U, 42UL, "a", [
      InsertText(-1, 0, "🚀"),
      Selector(8U),
      SetMarkedText(-1, -1, 0, 2, "你好", [{ start: 0U, len: 2U, style: 1U, }]),
      UnmarkText,
      SpillRef(777UL),
    ]),
  )
  assert_eq(events[3], Signal(7U, 4000UL, AppearanceChanged(true)))

  // Truncated header & invalid record length raise typed errors
  let bad = try @engine.decode_event_ring(FixedArray::make(4, b'\x00')) catch {
    e => Err(e)
  } noraise {
    ok => Ok(ok)
  }
  assert_true(bad is Err(TruncatedHeader))

  let bad_len : Array[Byte] = []
  ev_w16(bad_len, 1U)
  ev_w16(bad_len, 65532U) // larger than remaining 16 bytes
  ev_w32(bad_len, 1U)
  ev_w64(bad_len, 0UL)
  let bad2 = try @engine.decode_event_ring(to_fixed_bytes(bad_len)) catch {
    e => Err(e)
  } noraise {
    ok => Ok(ok)
  }
  assert_true(bad2 is Err(InvalidRecordLength(65532)))

  // Zero-copy prefix decoding (`byte_len`) ignores trailing bytes in reusable buffers
  let padded = FixedArray::make(raw.length() + 64, b'\xFF')
  for i = 0; i < raw.length(); i = i + 1 {
    padded[i] = raw[i]
  }
  let sliced = @engine.decode_event_ring(padded, byte_len=raw.length())
  assert_eq(sliced.length(), 4)
  assert_eq(sliced[0], events[0])
  assert_eq(sliced[3], events[3])
  let over = try
    @engine.decode_event_ring(padded, byte_len=padded.length() + 1)
  catch {
    e => Err(e)
  } noraise {
    ok => Ok(ok)
  }
  assert_true(over is Err(TruncatedHeader))
}

///|
struct CountingShaper {
  inner : @engine.DeterministicMetricsShaper
  mut calls : Int32
  mut releases : Int32
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  self.calls = self.calls + 1
  self.inner.shape_paragraph(text, font_size_pt, max_w_pt)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn shape_code(
  self,
  text,
  font_size_pt,
  max_w_pt,
  spans,
) {
  self.calls = self.calls + 1
  @engine.TextLayoutPort::shape_code(
    self.inner,
    text,
    font_size_pt,
    max_w_pt,
    spans,
  )
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn release_shape(
  self,
  shape_id,
) {
  self.releases = self.releases + 1
  self.inner.release_shape(shape_id)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  self.inner.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.inner.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn glyph_utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.inner.glyph_utf16_for_x(shape_id, line_idx, x_pt)
}

///|
test "reconcile preserves unchanged container measure_cache, unwrapped text avoids reshape thrash, and encode culls offscreen items" {
  let shaper : CountingShaper = {
    inner: @engine.DeterministicMetricsShaper::new(),
    calls: 0,
    releases: 0,
  }
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()

  let root_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(100.0)),
    overflow: Clip,
    gap: 10.0,
  }
  let row_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(40.0)),
    direction: Row,
    flex_shrink: 0.0,
    gap: 10.0,
  }
  let badge_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(30.0)).with_h(Pt(30.0)),
    flex_shrink: 0.0,
  }
  let col_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0,
  }
  let card_paint : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(30, 40, 50),
  }
  let hi_paint : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(59, 130, 246),
  }

  let build = fn(sel : Int32) -> Unit {
    arena.clear()
    let r = arena.push_box(-1, 1UL, root_st, None, -1, -1)
    for i = 0; i < 20; i = i + 1 {
      let p = if i == sel { hi_paint } else { card_paint }
      let row = arena.push_box(r, (i + 10).to_uint64(), row_st, Some(p), -1, -1)
      let _ = arena.push_box(row, 0UL, badge_st, Some(p), -1, -1)
      let col = arena.push_box(row, 0UL, col_st, None, -1, -1)
      let label = if i == sel { "Active" } else { "Item" }
      let _ = arena.push_text(
        col,
        0UL,
        @engine.LayoutStyle::default(),
        None,
        label,
        @engine.TextStyle::default(),
        -1,
        -1,
      )
    }
    arena.set_root(r)
  }

  // Frame 0: 20 short unwrapped texts inside flex_grow columns -> shaped ONCE each (20, NOT 40!)
  build(0)
  scene.reconcile(arena)
  scene.layout(400.0, 100.0, shaper)
  assert_eq(shaper.calls, 20)
  assert_eq(shaper.releases, 0)

  // Frame 1: change selection 0 -> 1 -> only 2 text strings changed, 18 unchanged cards hit cache!
  build(1)
  scene.reconcile(arena)
  scene.reset_measure_cache_stats()
  scene.layout(400.0, 100.0, shaper)
  assert_eq(shaper.calls, 22) // +2 only, NOT +20 or +40!
  assert_eq(shaper.releases, 2)
  let (hits, _) = scene.measure_cache_stats()
  assert_true(hits >= 18)

  // Encode at 400x100 viewport: 20 cards × 50pt = 1000pt tall; only top ~2-3 cards intersect 100pt clip!
  let pkt = scene.encode(400.0, 100.0, 2.0, @nb.Color::rgb(0, 0, 0))
  let quad_count = read_u32_le(pkt, 32).reinterpret_as_int()
  let shape_cmds = count_opcode(pkt, 3U)
  assert_true(quad_count > 0 && quad_count <= 8)
  assert_true(shape_cmds > 0 && shape_cmds <= 4)

  // Regression (extreme shadow dx + opacity=0.25 quantizing shadow.a=1 -> 0):
  // Float x0+w roundtrip MUST NOT drop the visible 10x10 red body quad!
  let a_ext = @engine.FrameArena::new()
  let s_ext = @engine.Scene::new()
  let p_ext : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(255, 0, 0),
    opacity: 0.25,
    shadow_color: @nb.Color::rgba(0, 0, 0, 1),
    shadow_blur_pt: 0.0,
    shadow_offset_x_pt: -536870912.0,
    shadow_offset_y_pt: 0.0,
  }
  let r_ext = a_ext.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(10.0)).with_h(Pt(10.0)),
    Some(p_ext),
    -1,
    -1,
  )
  a_ext.set_root(r_ext)
  s_ext.reconcile(a_ext)
  s_ext.layout(10.0, 10.0, shaper)
  let pkt_ext = s_ext.encode(10.0, 10.0, 1.0, @nb.Color::transparent())
  assert_eq(read_u32_le(pkt_ext, 32), 1U)

  // Regression: text containing '\r' or U+2028 MUST NOT be treated as unwrapped across max_w 0 -> 200
  let a_cr = @engine.FrameArena::new()
  let s_cr = @engine.Scene::new()
  let make_cr = fn(w : Float) -> Unit {
    a_cr.clear()
    let r = a_cr.push_box(
      -1,
      1UL,
      @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(100.0)),
      None,
      -1,
      -1,
    )
    let _ = a_cr.push_text(
      r,
      2UL,
      @engine.LayoutStyle::default(),
      None,
      "ab\rcd",
      @engine.TextStyle::default(),
      -1,
      -1,
    )
    a_cr.set_root(r)
  }
  let before_cr_calls = shaper.calls
  make_cr(0.0)
  s_cr.reconcile(a_cr)
  s_cr.layout(200.0, 100.0, shaper)
  let after_zero_calls = shaper.calls
  make_cr(200.0)
  s_cr.reconcile(a_cr)
  s_cr.layout(200.0, 100.0, shaper)
  assert_true(
    shaper.calls > after_zero_calls && after_zero_calls > before_cr_calls,
  )
}

///|
test "decode_event_ring rejects trailing slack in KeyInterp sub-records and Key records" {
  // Build a valid Key record (16B hdr + 24B key fixed = 40B) with 1 Selector sub-record, then add 4B trailing slack
  // Case A: Selector sub_len == 12 (expected 8) -> MUST raise InvalidRecordLength
  let buf_sub : FixedArray[Byte] = FixedArray::make(52, b'\x00')
  // Header: kind=3 (Key), len=52, win_id=1, now_ns=100
  buf_sub[0] = b'\x03'
  buf_sub[2] = b'\x34' // 52
  buf_sub[4] = b'\x01'
  buf_sub[8] = b'\x64'
  // Key payload @16 (24B): keycode=45, mods=0, phase=0, flags=0, unmod_len=0, interp_count=1, sess=0, seq=0
  buf_sub[16] = b'\x2d'
  buf_sub[26] = b'\x01'
  // Sub-record @40: tag=1 (Selector), sub_len=12 (4 bytes trailing slack!), selector_id=13
  buf_sub[40] = b'\x01'
  buf_sub[42] = b'\x0c'
  buf_sub[44] = b'\x0d'
  let mut err_sub = false
  try {
    let _ = @engine.decode_event_ring(buf_sub, byte_len=52)
  } catch {
    InvalidRecordLength(_) => err_sub = true
    _ => ()
  }
  assert_true(err_sub)

  // Case B: valid Selector (sub_len=8), but outer Key record has 4 trailing slack bytes (len=52 vs 48)
  let buf_rec : FixedArray[Byte] = FixedArray::make(52, b'\x00')
  buf_rec[0] = b'\x03'
  buf_rec[2] = b'\x34' // 52 (4 bytes trailing slack after 48B body!)
  buf_rec[4] = b'\x01'
  buf_rec[8] = b'\x64'
  buf_rec[16] = b'\x2d'
  buf_rec[26] = b'\x01'
  buf_rec[40] = b'\x01'
  buf_rec[42] = b'\x08' // exact 8B Selector
  buf_rec[44] = b'\x0d'
  let mut err_rec = false
  try {
    let _ = @engine.decode_event_ring(buf_rec, byte_len=52)
  } catch {
    InvalidRecordLength(_) => err_rec = true
    _ => ()
  }
  assert_true(err_rec)
}

///|
test "stable layout never reshapes cached paragraphs or code" {
  let box = @engine.LayoutStyle::default().with_h(Pt(120.0))
  let text = @engine.LayoutStyle::default()
  let parent_styles : Array[
    (String, @engine.LayoutStyle, @engine.LayoutStyle, Bool),
  ] = [
    ("row flex", { ..box, direction: Row, }, { ..text, flex_grow: 1.0, }, false),
    ("column stretch", { ..box, align_items: Stretch, }, text, false),
    ("content-sized", { ..box, direction: Row, }, text, false),
    ("min-max", box, text.with_min_w(Pt(24.0)).with_max_w(Pt(90.0)), false),
    ("nested intrinsic", { ..box, direction: Row, }, text, true),
  ]
  for (name, parent_style, text_style, nested) in parent_styles {
    let scene = @engine.Scene::new()
    let shaper : CountingShaper = {
      inner: @engine.DeterministicMetricsShaper::new(),
      calls: 0,
      releases: 0,
    }
    let wide = parent_style.with_w(Pt(200.0))
    let root = scene.create_box(1UL, wide)
    assert_true(scene.set_root_node(root))
    let owner = if nested {
      let inner = scene.create_box(2UL, { ..box, align_items: Stretch, })
      assert_true(scene.append_child(root, inner))
      inner
    } else {
      root
    }
    let paragraph = scene.create_text(
      3UL,
      text_style,
      "abcdefghij".repeat(6),
      @engine.TextStyle::default(),
    )
    assert_true(scene.append_child(owner, paragraph))
    let code = scene.create_text(
      4UL,
      text_style,
      "abcdefghij".repeat(4),
      @engine.TextStyle::default(),
    )
    assert_true(scene.set_code_spans(code, Some([])))
    assert_true(scene.append_child(owner, code))
    for width in [(200.0 : Float), (120.0 : Float)] {
      ignore(scene.set_layout(root, wide.with_w(Pt(width))))
      scene.layout(200.0, 120.0, shaper)
      let steady_count = shaper.calls
      assert_true(steady_count > 0)
      for _ in 0..<3 {
        scene.layout(200.0, 120.0, shaper)
        assert_eq(shaper.calls, steady_count, msg="\{name} at \{width} pt")
      }
      // Change placement of the container only, retaining its children's measurements.
      for justify in [@engine.JustifyContent::Center, Start, Center, Start] {
        assert_true(
          scene.set_layout(root, {
            ..wide.with_w(Pt(width)),
            justify_content: justify,
          }),
        )
        scene.reset_measure_cache_stats()
        scene.layout(200.0, 120.0, shaper)
        assert_true(
          scene.measure_cache_stats().0 > 0,
          msg="\{name} at \{width} pt",
        )
        assert_eq(
          shaper.calls,
          steady_count,
          msg="\{name} after re-placement at \{width} pt",
        )
      }
    }
  }
}

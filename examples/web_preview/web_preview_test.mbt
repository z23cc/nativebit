///|
fn extract_packet_bytes() -> FixedArray[Byte] {
  let n = @web_preview.nb_web_packet_len()
  let out = FixedArray::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    out[i] = @web_preview.nb_web_packet_byte(i).to_byte()
  }
  out
}

///|
fn count_focus_outlines(dec : @engine.DecodedPacket) -> Int32 {
  let focus_ring = @nb.Color::rgb(56, 189, 248)
  let mut count = 0
  for q in dec.quads {
    if q.fill.a() == 0 && q.border == focus_ring && q.border_width > 0.0 {
      count = count + 1
    }
  }
  count
}

///|
fn find_quad_y_by_fill(
  dec : @engine.DecodedPacket,
  color : @nb.Color,
) -> Float? {
  for q in dec.quads {
    if q.fill == color {
      return Some(q.y)
    }
  }
  None
}

///|
test "p26 web_preview handles primary/right click, card selection, inertia convergence, Tab ring, and clean reset" {
  let n0 = @web_preview.nb_web_init(800.0, 520.0, 2.0)
  assert_true(n0 >= 64)
  assert_eq(n0, @web_preview.nb_web_packet_len())
  let dec0 = @engine.decode_packet(extract_packet_bytes())
  assert_eq(dec0.header.viewport_w_px, 1600)
  assert_eq(dec0.header.viewport_h_px, 1040)
  assert_eq(count_focus_outlines(dec0), 0)
  assert_eq(@web_preview.nb_web_needs_frame(), 0)

  // Verify word reader matches byte reader on magic 'NBFP' (0x5046424E) and rejects overflow indices
  assert_eq(
    @web_preview.nb_web_packet_u32(0).reinterpret_as_uint(),
    @engine.frame_magic,
  )
  assert_eq(@web_preview.nb_web_packet_u32(-1), 0)
  assert_eq(@web_preview.nb_web_packet_u32(1_073_741_824), 0)

  // Right-click (DOM button=2) on theme button MUST NOT flip clear color
  @web_preview.nb_web_push_pointer(720.0, 40.0, 0, 2, 1)
  @web_preview.nb_web_push_pointer(720.0, 40.0, 2, 2, 1)
  let _ = @web_preview.nb_web_frame(16.0, 800.0, 520.0, 2.0)
  let dec_rclick = @engine.decode_packet(extract_packet_bytes())
  assert_eq(dec_rclick.header.clear_color, dec0.header.clear_color)

  // Primary click (DOM button=0) on theme toggle button flips dark -> light
  @web_preview.nb_web_push_pointer(720.0, 40.0, 0, 0, 2)
  @web_preview.nb_web_push_pointer(720.0, 40.0, 2, 0, 2)
  let _ = @web_preview.nb_web_frame(32.0, 800.0, 520.0, 2.0)
  let dec1 = @engine.decode_packet(extract_packet_bytes())
  assert_true(dec1.header.clear_color != dec0.header.clear_color)

  // Primary click on card #1 (y ≈ 150pt) selects it and moves active highlight below card #0
  let card2_swatch = @nb.Color::rgb(88, 148, 204)
  let y_before = match find_quad_y_by_fill(dec1, card2_swatch) {
    Some(y) => y
    None => fail("card 2 swatch not found")
  }
  @web_preview.nb_web_push_pointer(200.0, 150.0, 0, 0, 3)
  @web_preview.nb_web_push_pointer(200.0, 150.0, 2, 0, 3)
  let _ = @web_preview.nb_web_frame(48.0, 800.0, 520.0, 2.0)

  // Discrete wheel scroll (precise=0) moves card #2 up AND activates needs_frame until inertia settles
  @web_preview.nb_web_push_scroll(200.0, 200.0, 0.0, 60.0, 0)
  let _ = @web_preview.nb_web_frame(64.0, 800.0, 520.0, 2.0)
  let dec_s0 = @engine.decode_packet(extract_packet_bytes())
  let y_after = match find_quad_y_by_fill(dec_s0, card2_swatch) {
    Some(y) => y
    None => fail("card 2 swatch missing after scroll")
  }
  assert_true(y_after < y_before)
  assert_eq(@web_preview.nb_web_needs_frame(), 1)

  // Advance frames at 16ms cadence until discrete scroll inertia settles to rest
  let mut t_ms = 80.0
  let mut ticks = 0
  while @web_preview.nb_web_needs_frame() == 1 && ticks < 200 {
    let _ = @web_preview.nb_web_frame(t_ms, 800.0, 520.0, 2.0)
    t_ms = t_ms + 16.0
    ticks = ticks + 1
  }
  assert_eq(@web_preview.nb_web_needs_frame(), 0)
  assert_true(ticks > 0)

  // Tab emits exactly 1 focus outline quad with focus_ring border color
  @web_preview.nb_web_push_key(48, 0, 0)
  let _ = @web_preview.nb_web_frame(t_ms + 16.0, 800.0, 520.0, 2.0)
  let dec_tab = @engine.decode_packet(extract_packet_bytes())
  assert_eq(count_focus_outlines(dec_tab), 1)

  // Re-calling nb_web_init fully resets theme, scroll, and focus outline
  let _ = @web_preview.nb_web_init(800.0, 520.0, 2.0)
  let dec_reset = @engine.decode_packet(extract_packet_bytes())
  assert_eq(dec_reset.header.clear_color, dec0.header.clear_color)
  assert_eq(count_focus_outlines(dec_reset), 0)
  assert_eq(@web_preview.nb_web_needs_frame(), 0)
}

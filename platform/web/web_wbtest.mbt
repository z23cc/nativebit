///|
test "UTF-16 bulk packing preserves odd bytes and isolated surrogates" {
  let bytes = b"\x00\xff\x00\xd8\xff\xdf\xff"
  let packed = pack_bytes_u16(bytes[:].to_fixedarray())
  assert_eq(packed.length(), 4)
  assert_eq(packed.code_unit_at(0).to_int(), 0xFF00)
  assert_eq(packed.code_unit_at(1).to_int(), 0xD800)
  assert_eq(packed.code_unit_at(2).to_int(), 0xDFFF)
  assert_eq(packed.code_unit_at(3).to_int(), 0x00FF)
  let isolated = pack_bytes_view_u16(bytes[2:4])
  assert_eq(isolated.length(), 1)
  assert_eq(isolated.code_unit_at(0).to_int(), 0xD800)
  assert_eq(pack_bytes_view_u16(bytes[:0]).length(), 0)
}

///|
test "code text spans pack UTF-16 offsets and RGBA in low-word order" {
  assert_eq(pack_text_spans([]).length(), 0)
  let packed = pack_text_spans([
    {
      start: 0x0001D800,
      end: 0x0002ABCD,
      color: @nb.Color::rgba(17, 34, 51, 128),
    },
  ])
  assert_eq(packed.length(), 6)
  let expected = [0xD800, 0x0001, 0xABCD, 0x0002, 0x2211, 0x8033]
  for i, unit in expected {
    assert_eq(packed.code_unit_at(i).to_int(), unit)
  }
}

///|
test "decode two 44-byte metrics lines" {
  let words : FixedArray[UInt32] = [
    0x41800000U, 0x41C00000U, 2U, 0U, 3U, 0x41800000U, 0x41000000U, 0x40000000U,
    0x40000000U, 0x41000000U, 0xBF800000U, 0xC1000000U, 0x41800000U, 0x40000000U,
    4U, 2U, 0x41200000U, 0x41000000U, 0x40000000U, 0x40000000U, 0x41A00000U, 0U,
    0xC1000000U, 0x41200000U, 0x40000000U,
  ]
  let bytes = FixedArray::makei(words.length() * 4, i => {
    (words[i / 4] >> (i % 4 * 8)).to_byte()
  })
  let para = decode_shape_metrics(pack_bytes_u16(bytes), 7U, 2U)
  assert_eq(para.shape_id, 7U)
  assert_eq(para.font_epoch, 2U)
  assert_eq(para.width_pt, 16.0)
  assert_eq(para.height_pt, 24.0)
  assert_eq(para.lines.length(), 2)
  let first = para.lines[0]
  assert_eq(first, {
    utf16_start: 0,
    utf16_len: 3,
    width_pt: 16.0,
    ascent_pt: 8.0,
    descent_pt: 2.0,
    leading_pt: 2.0,
    baseline_y_pt: 8.0,
    ink_left_pt: -1.0,
    ink_top_pt: -8.0,
    ink_right_pt: 16.0,
    ink_bottom_pt: 2.0,
  })
  assert_eq(para.lines[1].utf16_start, 4)
  assert_eq(para.lines[1].utf16_len, 2)
  assert_eq(para.lines[1].baseline_y_pt, 20.0)
}

///|
test "font readiness coalesces while IME is marked" {
  let shaper = WebTextShaper::new()
  assert_false(shaper.apply_pending_font_bump(false))
  shaper.font_ready()
  shaper.font_ready()
  assert_false(shaper.needs_font_bump(true))
  assert_false(shaper.apply_pending_font_bump(true))
  assert_eq(shaper.current_font_epoch(), 1U)
  assert_true(shaper.needs_font_bump(false))
  assert_true(shaper.apply_pending_font_bump(false))
  assert_eq(shaper.current_font_epoch(), 2U)
  assert_false(shaper.apply_pending_font_bump(false))
}

///|
test "protocol handshake and Web capability masks" {
  assert_eq(protocol_version(-1), 0)
  for i in 0..<6 {
    assert_eq(protocol_version(i), 1)
  }
  assert_eq(protocol_version(6), 0)
  assert_eq(web_host_caps, 7U)
  assert_eq(@element.shell_cap_sync_clipboard, 1U << 9)
  assert_eq(@element.shell_cap_reliable_ax_detection, 1U << 10)
}

///|
test "WebDriver negotiates NBAX v2 only when opted in" {
  let legacy : WebDriver[Unit, Unit] = WebDriver::new()
  let opted_in : WebDriver[Unit, Unit] = WebDriver::new(nbax_v2=true)
  for i in 0..<6 {
    assert_eq(legacy.protocol_version(i), 1)
    assert_eq(opted_in.protocol_version(i), if i == 4 { 2 } else { 1 })
  }
  assert_eq(legacy.protocol_version(-1), 0)
  assert_eq(legacy.protocol_version(6), 0)
  assert_eq(opted_in.protocol_version(-1), 0)
  assert_eq(opted_in.protocol_version(6), 0)
}

///|
test "WebDriver negotiates NBAX v3 with or without the v2 opt-in" {
  let v3_only : WebDriver[Unit, Unit] = WebDriver::new(nbax_v3=true)
  let both : WebDriver[Unit, Unit] = WebDriver::new(nbax_v2=true, nbax_v3=true)
  for i in 0..<6 {
    let expected = if i == 4 { 3 } else { 1 }
    assert_eq(v3_only.protocol_version(i), expected)
    assert_eq(both.protocol_version(i), expected)
  }
  assert_eq(v3_only.protocol_version(-1), 0)
  assert_eq(v3_only.protocol_version(6), 0)
  assert_eq(both.protocol_version(-1), 0)
  assert_eq(both.protocol_version(6), 0)
}

///|
test "WebDriver negotiates NBAX v4 with any earlier opt-ins" {
  for (v2, v3) in [(false, false), (true, false), (false, true), (true, true)] {
    let driver : WebDriver[Unit, Unit] = WebDriver::new(
      nbax_v2=v2,
      nbax_v3=v3,
      nbax_v4=true,
    )
    for i in 0..<6 {
      assert_eq(driver.protocol_version(i), if i == 4 { 4 } else { 1 })
    }
    assert_eq(driver.protocol_version(-1), 0)
    assert_eq(driver.protocol_version(6), 0)
  }
}

///|
test "copy_result decodes only final clipboard result codes" {
  assert_true(copy_result(0) is Some(Done))
  assert_true(copy_result(1) is Some(Denied))
  assert_true(copy_result(2) is Some(Unavailable))
  assert_true(copy_result(-1) is None)
  assert_true(copy_result(3) is None)
}

///|
test "WebDriver ignores copy completions and reports zero scene stats without a session" {
  let driver : WebDriver[Unit, Unit] = WebDriver::new()
  for code in 0..<3 {
    driver.finish_copy(-1, 1, code, 0)
  }
  assert_true(driver.runtime() is None)
  assert_false(driver.post_message(()))
  assert_eq(driver.needs_frame(), 0)
  for kind in 18..<=20 {
    assert_eq(driver.stat(kind), 0)
  }
}

///|
test "WebDriver ignores invalid copy results and late replies for a reused ID" {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) { @element.div() },
    on_host: fn(_) { None },
  }
  // Build a session directly so the test can inspect its queue without invoking host imports.
  let session : WebSession[Unit, Unit] = {
    rt: @element.Runtime::new(app, (), 160.0, 100.0, 1.0),
    shaper: WebTextShaper::new(),
    icons: WebIconPort::new(),
    surfaces: WebSurfacePort::new(),
    host: WebHostOutbound::new(),
    clipboard: WebClipboardPort::new(),
    ax: WebAxBridge::new(),
    queue: [],
    posted: [],
    surface_dirty: false,
    ime_seq: 0UL,
    accepted_frames: 0,
    last_base_bytes: 0,
    last_ext_bytes: 0,
    render_attempts: 0,
    nbax_refused: 0,
  }
  let driver : WebDriver[Unit, Unit] = WebDriver::new()
  driver.current = Some(session)
  driver.generation = 2
  driver.finish_copy(-1, 1, 0, 1)
  driver.finish_copy(-1, 1, -1, 2)
  driver.finish_copy(-1, 1, 3, 2)
  driver.finish_copy(-1, 1, 1, 2)
  assert_true(session.queue is [Copied(0x1FFFFFFFFUL, Denied)])
}

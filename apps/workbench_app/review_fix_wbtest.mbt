///|
/// A mounted headless workbench `width` points wide.
fn rf_load(width : Float) -> Workbench raise {
  let wb = Workbench::load(
    platform="headless",
    width~,
    height=700.0,
    host_caps=@engine.host_cap_all,
    icon_port=@engine.DeterministicIconPort::new(),
  )
  guard wb_mount_host(wb.host()) is Ok(_) else { fail("mount failed") }
  wb
}

///|
/// Two accepted frames at `width`: the first adopts a new window size, the second lays out
/// what it remounted.
fn rf_frames(
  wb : Workbench,
  shaper : @engine.DeterministicMetricsShaper,
  now : UInt64,
  width : Float,
) -> Unit raise {
  for i in 0..<2 {
    let r = wb_ext_frame(
      wb.host(),
      shaper,
      now + i.to_uint64() * 1_000UL,
      (_, _) => Accepted,
      width_pt=width,
      scale=1.0,
    )
    guard r is (Some(Accepted) | None) else {
      fail("frame at \{width} not accepted: \{@debug.to_string(r)}")
    }
  }
}

///|
/// The labels of the Buttons the accepted AX tree exposes.
fn rf_button_labels(wb : Workbench) -> Array[String] raise {
  guard wb.driver().encode_ax_packet_v7(0U) is Some(bytes) else {
    fail("no AX packet")
  }
  guard @host.decode_nbax_v7(bytes) is Ok(p) else { fail("bad AX packet") }
  let out = []
  for n in p.nodes {
    if n.role is Button {
      out.push(n.label)
    }
  }
  out
}

///|
/// A primary click at the centre of the node keyed `key`.
fn rf_click_key(wb : Workbench, key : UInt64, now : UInt64) -> Unit raise {
  let scene = wb.driver().scene()
  let id = scene.find_unique_by_key(key)
  guard id.is_present() && scene.abs_rect(id) is Some(r) else {
    fail("node \{key} is not laid out")
  }
  let d = wb.driver()
  d.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Down, now_ns=now, seq_id=1U)
  d.push_pointer(
    r.x + r.w / 2.0,
    r.y + r.h / 2.0,
    Up,
    now_ns=now + 1_000UL,
    seq_id=1U,
  )
}

///|
/// A primary click at the centre of the editor's text field.
fn rf_click_editor(wb : Workbench, now : UInt64) -> Unit raise {
  let scene = wb.driver().scene()
  guard scene.abs_rect(wb.editor_field_id()) is Some(r) else {
    fail("editor field is not laid out")
  }
  let d = wb.driver()
  d.push_pointer(r.x + 20.0, r.y + 18.0, Down, now_ns=now, seq_id=7U)
  d.push_pointer(r.x + 20.0, r.y + 18.0, Up, now_ns=now + 1_000UL, seq_id=7U)
}

///|
test "P1-1 the editor field survives the compact and wide remounts" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = rf_load(1080.0)
  rf_frames(wb, shaper, 1_000_000UL, 1080.0)
  let wide_id = wb.editor_field_id()
  assert_true(wide_id.is_present())
  for step in [(600.0 : Float), 1080.0, 600.0] {
    rf_frames(wb, shaper, 2_000_000UL, step)
    let id = wb.editor_field_id()
    assert_true(id.is_present())
    assert_true(wb.driver().scene().is_valid(id))
  }
  // After the remounts the editor still focuses, records edits and answers Undo.
  rf_click_editor(wb, 3_000_000UL)
  rf_frames(wb, shaper, 3_100_000UL, 600.0)
  assert_true(wb.editor_focused())
  let d = wb.driver()
  d.push_host_key(Window, 0U, 0U, session=d.ime_session(), seq=1UL, chars="x", interps=[
    InsertText(-1, 0, "x"),
  ])
  rf_frames(wb, shaper, 3_200_000UL, 600.0)
  assert_true(wb.can_undo())
  rf_click_key(wb, wb_search_key, 4_000_000UL)
  let search = wb.search_text()
  d.push_key(@signal.KeyInput::text("Q")) |> ignore
  let edited = wb.search_text()
  assert_true(search != edited && wb.can_undo())
  wb.run_command(wb_cmd_undo)
  assert_eq(wb.search_text(), search)
  assert_true(wb.can_redo())
  wb.run_command(wb_cmd_redo)
  assert_eq(wb.search_text(), edited)
}

///|
test "P1-2 P1-6 titlebar buttons and their AX labels follow the width and the state" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = rf_load(1080.0)
  rf_frames(wb, shaper, 1_000_000UL, 1080.0)
  // A label change after the mount reaches the AX tree.
  assert_true(rf_button_labels(wb).contains("▶ 启动流"))
  wb.run_command(wb_cmd_toggle_streams)
  rf_frames(wb, shaper, 1_100_000UL, 1080.0)
  assert_true(rf_button_labels(wb).contains("⏸ 暂停流"))
  assert_false(rf_button_labels(wb).contains("▶ 启动流"))
  wb.run_command(wb_cmd_toggle_streams)
  // The surface demo button is kept across the compact switch and relabels with it.
  wb.run_command(wb_cmd_toggle_surface_demo)
  rf_frames(wb, shaper, 1_200_000UL, 1080.0)
  assert_true(rf_button_labels(wb).contains("✓ GPU表面"))
  rf_frames(wb, shaper, 1_300_000UL, 600.0)
  let compact = rf_button_labels(wb)
  assert_true(compact.contains("退出演示"))
  assert_false(compact.contains("✓ GPU表面"))
  rf_frames(wb, shaper, 1_400_000UL, 1080.0)
  let wide = rf_button_labels(wb)
  assert_true(wide.contains("✓ GPU表面"))
  assert_false(wide.contains("退出演示"))
}

///|
test "P1-5 a composition the editor loses to another field is one DiscardIme" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = rf_load(1080.0)
  rf_frames(wb, shaper, 1_000_000UL, 1080.0)
  rf_click_editor(wb, 2_000_000UL)
  rf_frames(wb, shaper, 2_100_000UL, 1080.0)
  assert_true(wb.editor_focused())
  wb.take_ime_discards() |> ignore
  let d = wb.driver()
  d.push_host_key(
    Window,
    45U,
    0U,
    session=d.ime_session(),
    seq=1UL,
    chars="n",
    interps=[SetMarkedText(-1, 0, 2, 0, "ni", [])],
  )
  rf_frames(wb, shaper, 2_200_000UL, 1080.0)
  assert_true(wb.editor().is_composing())
  assert_eq(wb.take_ime_discards(), 0)
  rf_click_key(wb, wb_search_key, 2_300_000UL)
  rf_frames(wb, shaper, 2_400_000UL, 1080.0)
  assert_false(wb.editor_focused())
  assert_eq(wb.take_ime_discards(), 1)
  assert_eq(wb.take_ime_discards(), 0)
}

///|
test "P1-8 the Inspector panel fills its window as the window resizes" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let panel = InspectorPanel::load(
    platform="headless",
    width=420.0,
    height=620.0,
  )
  let host = panel.host()
  guard wb_mount_host(host) is Ok(_) else { fail("panel mount failed") }
  let height_at = (h : Float) => {
    for _ in 0..<2 {
      host.flush(shaper, viewport_w=420.0, viewport_h=h) |> ignore
    }
    let scene = panel.driver().scene()
    match scene.abs_rect(scene.find_unique_by_key(wb_inspector_panel_key)) {
      Some(r) => r.h
      None => -1.0
    }
  }
  assert_eq(height_at(620.0), 620.0)
  assert_eq(height_at(900.0), 900.0)
  assert_eq(height_at(480.0), 480.0)
}

///|
fn rf_frames_wh(
  wb : Workbench,
  shaper : @engine.DeterministicMetricsShaper,
  now : UInt64,
  width : Float,
  height : Float,
) -> Unit raise {
  for i in 0..<2 {
    let r = wb_ext_frame(
      wb.host(),
      shaper,
      now + i.to_uint64() * 1_000UL,
      (_, _) => Accepted,
      width_pt=width,
      height_pt=height,
      scale=1.0,
    )
    guard r is (Some(Accepted) | None) else {
      fail("frame at \{width}x\{height} not accepted: \{@debug.to_string(r)}")
    }
  }
}

///|
fn rf_ax_rect(
  wb : Workbench,
  want : (@host.DecodedNbaxNode) -> Bool,
) -> @nb.Rect raise {
  guard wb.driver().encode_ax_packet_v7(0U) is Some(bytes) else {
    fail("no AX packet")
  }
  guard @host.decode_nbax_v7(bytes) is Ok(p) else { fail("bad AX packet") }
  for n in p.nodes {
    if want(n) {
      return n.rect
    }
  }
  fail("AX node not found")
}

///|
test "phone viewport AX editor and list fit inside viewport without overlap" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = Workbench::load(
    platform="web",
    width=390.0,
    height=664.0,
    safe_left=0.0,
    unified_titlebar=false,
    host_caps=@engine.host_cap_all,
    icon_port=@engine.DeterministicIconPort::new(),
  )
  guard wb_mount_host(wb.host()) is Ok(_) else { fail("mount failed") }
  rf_frames_wh(wb, shaper, 1_000_000UL, 390.0, 664.0)
  let field = rf_ax_rect(wb, n => n.role is TextArea)
  let rows = rf_ax_rect(wb, n => n.role is List)
  assert_true(
    field.x >= 0.0 &&
    field.x + field.w <= 390.0 &&
    field.y >= 0.0 &&
    field.y + field.h <= 664.0,
    msg="editor AX rect out of 390x664 viewport: \{@debug.to_string(field)}",
  )
  assert_true(
    rows.x >= 0.0 &&
    rows.x + rows.w <= 390.0 &&
    rows.y >= 0.0 &&
    rows.y + rows.h <= 664.0,
    msg="list AX rect out of 390x664 viewport: \{@debug.to_string(rows)}",
  )
  assert_true(
    field.w >= 280.0 && field.h >= 100.0,
    msg="editor AX rect too small on phone: \{@debug.to_string(field)}",
  )
  assert_true(
    rows.h > 80.0 && rows.y >= field.y + field.h,
    msg="list overlaps editor: field=\{@debug.to_string(field)}, rows=\{@debug.to_string(rows)}",
  )
}

///|
test "IME composition survives compact to wide viewport resizes" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = Workbench::load(
    platform="web",
    width=390.0,
    height=664.0,
    safe_left=0.0,
    unified_titlebar=false,
    host_caps=@engine.host_cap_all,
    icon_port=@engine.DeterministicIconPort::new(),
  )
  guard wb_mount_host(wb.host()) is Ok(_) else { fail("mount failed") }
  rf_frames_wh(wb, shaper, 1_000_000UL, 390.0, 664.0)
  rf_click_editor(wb, 2_000_000UL)
  rf_frames_wh(wb, shaper, 2_100_000UL, 390.0, 664.0)
  assert_true(wb.editor_focused())
  wb.take_ime_discards() |> ignore
  let d = wb.driver()
  let sess = d.ime_session()
  d.push_host_key(Window, 45U, 0U, session=sess, seq=1UL, chars="n", interps=[
    SetMarkedText(-1, 0, 2, 0, "ni", []),
  ])
  rf_frames_wh(wb, shaper, 2_200_000UL, 390.0, 664.0)
  assert_true(wb.editor().is_composing())
  let mut t = 3_000_000UL
  let sizes : Array[(Float, Float)] = [
    (844.0, 390.0),
    (640.0, 520.0),
    (390.0, 664.0),
  ]
  for size in sizes {
    rf_frames_wh(wb, shaper, t, size.0, size.1)
    t = t + 100_000UL
    let field = rf_ax_rect(wb, n => n.role is TextArea)
    assert_true(
      field.x + field.w <= size.0 && field.h > 80.0,
      msg="editor at \{size.0}x\{size.1}: \{@debug.to_string(field)}",
    )
    assert_eq(wb.take_ime_discards(), 0)
    assert_true(wb.editor().is_composing())
    assert_eq(d.ime_session(), sess)
  }
}

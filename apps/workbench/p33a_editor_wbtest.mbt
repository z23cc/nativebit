///|
/// A one-field Signal app: a multiline field of `doc` with undo history on primary-mod `Z`.
priv struct BenchEditor {
  driver : @signal.SceneDriver
  editor : @widgets.CodeEditor
  field : @signal.NodeHandle
  w : Float
  h : Float
}

///|
fn bench_editor(
  key : UInt64,
  doc : String,
  w~ : Float = 800.0,
  h~ : Float = 400.0,
  field_w~ : Float = 760.0,
  field_h~ : Float = 360.0,
  pad~ : Float = 8.0,
  size~ : Float = 13.0,
  tab_inserts~ : Bool = true,
  history~ : Bool = true,
) -> BenchEditor raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=w,
    viewport_h=h,
  )
  guard driver.mount_root(
      0x5033_3361_726F_6F74UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    )
    is Some(root) else {
    fail("bench editor: no root")
  }
  let sc = root.scope()
  let editor = @widgets.CodeEditor::new(driver, sc, doc, language=PlainText)
  let keys : Array[(UInt32, () -> Unit)] = if history {
    [
      (@engine.chord_char(@engine.mod_meta, 'z'), () => editor.undo() |> ignore),
      (
        @engine.chord_char(@engine.mod_meta | @engine.mod_shift, 'z'),
        () => editor.redo() |> ignore,
      ),
    ]
  } else {
    []
  }
  guard driver.mount_code_field(
      sc,
      root,
      key,
      editor.buffer(),
      style={
        ..@engine.TextStyle::default(),
        font_size_pt: size,
        color: @nb.Color::rgb(240, 244, 250),
      },
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(field_w)).with_h(Pt(field_h)),
        pad_l: pad,
        pad_r: pad,
        pad_t: pad,
        pad_b: pad,
      },
      tab_inserts~,
      on_edit_op=op => editor.record(op),
      keys=() => keys,
    )
    is Some((_, field)) else {
    fail("bench editor: field refused")
  }
  { driver, editor, field, w, h, }
}

///|
fn[T : @engine.TextLayoutPort] BenchEditor::frame(
  self : BenchEditor,
  shaper : T,
) -> Unit {
  self.driver.frame(shaper, viewport_w=self.w, viewport_h=self.h, scale=1.0)
  |> ignore
}

///|
test "p33a_workbench_undo_redo_focus_scoping_and_real_runtime_large_doc_bench" {
  // 1. Verify OS NSEvent.doubleClickInterval query returns a sane bounded threshold.
  let dci = @macos_host.double_click_interval_ns()
  assert_true(dci >= 150_000_000UL && dci <= 2_000_000_000UL)

  // 2. Verify workbench Cmd+Z / Cmd+Shift+Z Undo/Redo is strictly scoped to the focused editor
  //    (P1 #2 regression: focusing Search MUST disable menu Undo/Redo and ignore Cmd+Z for editor).
  let shaper = @engine.DeterministicMetricsShaper::new()
  let wb = wbt_load()
  let d = wb.driver()
  d.set_double_click_interval_ns(dci)
  let _ = wbt_frame(wb, shaper, 0UL)
  let scene = d.scene()
  let orig_text = wb.editor_text()
  let editor_id = scene.find_unique_by_key(@wb_app.wb_editor_key)
  let search_id = scene.find_unique_by_key(@wb_app.wb_search_key)
  assert_true(editor_id.is_present() && search_id.is_present())
  let ed_rect = scene.abs_rect(editor_id).unwrap()
  let sr_rect = scene.abs_rect(search_id).unwrap()

  // Focus multiline editor via click and insert "XYZ"
  d.push_pointer(
    ed_rect.x + 20.0,
    ed_rect.y + 20.0,
    Down,
    now_ns=10_000UL,
    seq_id=1U,
  )
  d.push_pointer(
    ed_rect.x + 20.0,
    ed_rect.y + 20.0,
    Up,
    now_ns=11_000UL,
    seq_id=1U,
  )
  let _ = wbt_frame(wb, shaper, 11_000UL)
  d.push_host_key(Window, 7U, 0U, session=d.ime_session(), seq=1UL, chars="X", interps=[
    InsertText(-1, 0, "XYZ"),
  ])
  let _ = wbt_frame(wb, shaper, 12_000UL)
  assert_eq(scene.focused_id(), wb.editor_field_id())
  assert_true(wb.can_undo())
  assert_true(wb.editor_text().contains("XYZ"))

  // Focus Search (verified by StableId) and send Cmd+Z with Search's current IME session:
  // menu validation MUST be false AND background multiline editor MUST NOT be undone!
  d.push_pointer(
    sr_rect.x + 20.0,
    sr_rect.y + 18.0,
    Down,
    now_ns=13_000UL,
    seq_id=2U,
  )
  d.push_pointer(
    sr_rect.x + 20.0,
    sr_rect.y + 18.0,
    Up,
    now_ns=14_000UL,
    seq_id=2U,
  )
  let _ = wbt_frame(wb, shaper, 14_000UL)
  assert_eq(scene.focused_id(), search_id)
  assert_true(!wb.can_undo())
  assert_true(!wb.can_redo())
  d.push_host_key(
    Window,
    6U,
    @engine.mod_meta,
    session=d.ime_session(),
    chars="z",
  )
  let _ = wbt_frame(wb, shaper, 15_000UL)
  assert_true(wb.editor_text().contains("XYZ"))

  // Re-focus multiline editor -> menu Undo is enabled again -> Cmd+Z undoes "XYZ", Cmd+Shift+Z redoes it!
  d.push_pointer(
    ed_rect.x + 20.0,
    ed_rect.y + 20.0,
    Down,
    now_ns=16_000UL,
    seq_id=3U,
  )
  d.push_pointer(
    ed_rect.x + 20.0,
    ed_rect.y + 20.0,
    Up,
    now_ns=17_000UL,
    seq_id=3U,
  )
  let _ = wbt_frame(wb, shaper, 17_000UL)
  assert_eq(scene.focused_id(), wb.editor_field_id())
  assert_true(wb.can_undo())
  d.push_host_key(
    Window,
    6U,
    @engine.mod_meta,
    session=d.ime_session(),
    chars="z",
  )
  let _ = wbt_frame(wb, shaper, 18_000UL)
  assert_eq(wb.editor_text(), orig_text)
  assert_true(wb.can_redo())
  d.push_host_key(
    Window,
    6U,
    @engine.mod_meta | @engine.mod_shift,
    session=d.ime_session(),
    chars="z",
  )
  let _ = wbt_frame(wb, shaper, 19_000UL)
  assert_true(wb.editor_text().contains("XYZ"))

  // 3. Real input + layout + scroll benchmark at 10k / 100k / 1M UTF-16 CU (§3.1.4).
  let sizes : Array[Int32] = [10_000, 100_000, 1_000_000]
  let bench_key : UInt64 = 0x5033_3361_6265_6E63UL
  for sz in sizes {
    let mut base_s = "NativeBit_bench_line_0123456789_abcdef_ghijkl_mnopqr_stuvwxyz_\n"
    while base_s.length() < sz {
      base_s = base_s + base_s
    }
    let doc = base_s.unsafe_substring(start=0, end=sz)
    let b = bench_editor(bench_key, doc)
    let b_shaper = @engine.DeterministicMetricsShaper::new()
    let bd = b.driver

    // Initial full layout + encode frame
    let t_init0 = @macos_host.host_now_ns()
    b.frame(b_shaper)
    let init_us = (@macos_host.host_now_ns() - t_init0) / 1_000UL

    // Focus the editor via real Pointer Down/Up
    let bid = bd.scene().find_unique_by_key(bench_key)
    assert_true(bid.is_present())
    bd.push_pointer(24.0, 24.0, Down, now_ns=1_000UL, seq_id=1U)
    bd.push_pointer(24.0, 24.0, Up, now_ns=2_000UL, seq_id=1U)
    b.frame(b_shaper)
    assert_eq(bd.scene().focused_id(), b.field.id())

    // Real input: 5 InsertText frames + Cmd+Z Undo + Cmd+Shift+Z Redo
    let t_inp0 = @macos_host.host_now_ns()
    for step = 0; step < 5; step = step + 1 {
      bd.push_host_key(
        Window,
        0U,
        0U,
        session=bd.ime_session(),
        seq=(step + 1).to_uint64(),
        chars="a",
        interps=[InsertText(-1, 0, "a")],
      )
      b.frame(b_shaper)
    }
    assert_eq(b.editor.text().length(), sz + 5)
    // Undo via real Cmd+Z Key event
    bd.push_host_key(
      Window,
      6U,
      @engine.mod_meta,
      session=bd.ime_session(),
      chars="z",
    )
    b.frame(b_shaper)
    assert_eq(b.editor.text().length(), sz)
    // Redo via real Cmd+Shift+Z Key event
    bd.push_host_key(
      Window,
      6U,
      @engine.mod_meta | @engine.mod_shift,
      session=bd.ime_session(),
      chars="z",
    )
    b.frame(b_shaper)
    assert_eq(b.editor.text().length(), sz + 5)
    let input_total_us = (@macos_host.host_now_ns() - t_inp0) / 1_000UL
    let avg_input_us = input_total_us / 7UL

    // Real scrolling: 10 Scroll frames, asserting real scroll-offset progress!
    let (_sx0, sy0) = bd.scene().scroll_offset(bid).unwrap()
    let t_scr0 = @macos_host.host_now_ns()
    for s = 0; s < 10; s = s + 1 {
      let ts = (30_000 + s * 1_000).to_uint64()
      bd.push_scroll(
        100.0,
        100.0,
        0.0,
        120.0,
        now_ns=ts,
        phase=Changed,
        precise=true,
      )
      |> ignore
      b.frame(b_shaper)
    }
    let scroll_total_us = (@macos_host.host_now_ns() - t_scr0) / 1_000UL
    let avg_scroll_us = scroll_total_us / 10UL
    let (_sx1, sy1) = bd.scene().scroll_offset(bid).unwrap()
    assert_true(sy1 > sy0)
    println(
      "P3.3a Signal bench doc_cu=\{sz}: init=\{init_us}us avg_input=\{avg_input_us}us avg_scroll=\{avg_scroll_us}us scroll_y=\{sy0}->\{sy1}",
    )
  }
}

///|
test "p33a_coretext_rtl_and_bidi_glyph_word_hit_test" {
  // Real macOS CoreText MacosTextShaper regression for RTL ("אבג דהו") and 1-char BiDi
  // ("abc א def", "אבג a דהו") glyph hit-testing and field double-click word selection.
  let app_ctx = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app_ctx)

  // 1. Pure RTL 20pt "אבג דהו": caret x decreases with UTF-16 offset.
  let rtl = "אבג דהו"
  let sp_rtl = @engine.TextLayoutPort::shape_paragraph(shaper, rtl, 20.0, 400.0)
  let x2 = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    sp_rtl.shape_id,
    0,
    2,
  ).unwrap()
  let x3 = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    sp_rtl.shape_id,
    0,
    3,
  ).unwrap()
  let x4 = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    sp_rtl.shape_id,
    0,
    4,
  ).unwrap()
  assert_true(x2 > x3 && x3 > x4)
  // 25% from left edge of 'ג' (offset 2, near x ≈ 34.56): MUST hit offset 2 ("אבג"), NOT space!
  let x_gimel_left = x3 + (x2 - x3) * (0.25 : Float)
  let hit_gimel = @engine.hit_test_glyph_visual_text(
    shaper, rtl, sp_rtl, 20.0, x_gimel_left, 8.0,
  ).unwrap()
  assert_eq(hit_gimel, 2)
  let (ws_g, we_g) = @engine.word_range_at(rtl, hit_gimel)
  assert_eq(rtl.unsafe_substring(start=ws_g, end=we_g), "אבג")
  // Both left (25%) and right (75%) halves of the RTL space (offset 3) MUST hit offset 3 (" ")!
  let x_sp_left = x4 + (x3 - x4) * (0.25 : Float)
  let x_sp_right = x4 + (x3 - x4) * (0.75 : Float)
  assert_eq(
    @engine.hit_test_glyph_visual_text(
      shaper, rtl, sp_rtl, 20.0, x_sp_left, 8.0,
    ).unwrap(),
    3,
  )
  assert_eq(
    @engine.hit_test_glyph_visual_text(
      shaper, rtl, sp_rtl, 20.0, x_sp_right, 8.0,
    ).unwrap(),
    3,
  )
  // End-to-end double-click at x_gimel_left on a 20pt "אבג דהו" field MUST select "אבג"!
  let rtl_key : UInt64 = 0x5033_3361_7274_6C31UL
  let field = bench_editor(
    rtl_key,
    rtl,
    w=400.0,
    h=120.0,
    field_w=360.0,
    field_h=80.0,
    pad=0.0,
    size=20.0,
    tab_inserts=false,
    history=false,
  )
  field.frame(shaper)
  let fd = field.driver
  fd.push_pointer(x_gimel_left, 10.0, Down, now_ns=100_000_000UL, seq_id=1U)
  fd.push_pointer(x_gimel_left, 10.0, Up, now_ns=110_000_000UL, seq_id=1U)
  fd.push_pointer(x_gimel_left, 10.0, Down, now_ns=200_000_000UL, seq_id=2U)
  fd.push_pointer(x_gimel_left, 10.0, Up, now_ns=210_000_000UL, seq_id=2U)
  field.frame(shaper)
  assert_eq(field.editor.buffer().selected_text(), "אבג")
  fd.scene().release_all_shapes(shaper)

  // 2. 1-char BiDi runs: "abc א def" (1-char RTL inside LTR) & "אבג a דהו" (1-char LTR inside RTL)
  let bidi_ltr = "abc א def"
  let sp_bl = @engine.TextLayoutPort::shape_paragraph(
    shaper, bidi_ltr, 20.0, 400.0,
  )
  let x_bl3_end = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    sp_bl.shape_id,
    0,
    4,
  ).unwrap()
  let x_bl6 = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    sp_bl.shape_id,
    0,
    6,
  ).unwrap()
  // Midpoint between end of "abc " and start of "def" lands inside "א " -> probe left & right of 'א'
  let x_alef_mid = x_bl3_end + (x_bl6 - x_bl3_end) * (0.35 : Float)
  assert_eq(
    @engine.hit_test_glyph_visual_text(
      shaper, bidi_ltr, sp_bl, 20.0, x_alef_mid, 8.0,
    ).unwrap(),
    4,
  )

  let bidi_rtl = "אבג a דהו"
  let sp_br = @engine.TextLayoutPort::shape_paragraph(
    shaper, bidi_rtl, 20.0, 400.0,
  )
  let x_br4_l = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    sp_br.shape_id,
    0,
    4,
  ).unwrap()
  // Just right of left edge of 'a' (offset 4) in RTL-base "אבג a דהו"
  assert_eq(
    @engine.hit_test_glyph_visual_text(
      shaper,
      bidi_rtl,
      sp_br,
      20.0,
      x_br4_l + (3.0 : Float),
      8.0,
    ).unwrap(),
    4,
  )
  assert_eq(
    @engine.hit_test_glyph_visual_text(
      shaper,
      bidi_rtl,
      sp_br,
      20.0,
      x_br4_l + (7.5 : Float),
      8.0,
    ).unwrap(),
    4,
  )

  @engine.TextLayoutPort::release_shape(shaper, sp_rtl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, sp_bl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, sp_br.shape_id)
  app_ctx.destroy()
}

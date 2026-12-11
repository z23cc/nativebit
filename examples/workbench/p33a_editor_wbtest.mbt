///|
priv struct BenchEditorState {
  field : @base.UndoableEditField
}

///|
priv enum BenchEditorMsg {
  BenchEdit(@engine.TextEditState)
  BenchEditOp(@engine.TextEditState, @engine.EditOp)
  BenchCmd(UInt32)
}

///|
fn bench_editor_app(
  ed_key : UInt64,
) -> @element.App[BenchEditorState, BenchEditorMsg] {
  let shortcuts : Array[@base.Shortcut] = []
  if @base.shortcut("cmd+z", 1U) is Some(sc) {
    shortcuts.push(sc)
  }
  if @base.shortcut("cmd+shift+z", 2U) is Some(sc) {
    shortcuts.push(sc)
  }
  {
    update: fn(st, msg) {
      match msg {
        BenchEdit(es) => { field: st.field.apply_edit(es), }
        BenchEditOp(es, op) => { field: st.field.apply_edit_op(es, op), }
        BenchCmd(cmd) =>
          if cmd == 1U {
            let (next, _) = st.field.undo()
            { field: next, }
          } else if cmd == 2U {
            let (next, _) = st.field.redo()
            { field: next, }
          } else {
            st
          }
      }
    },
    view: fn(st) {
      @element.div()
      .w_pt(800.0)
      .h_pt(400.0)
      .child(
        @base.bind_shortcuts(
          @element.text_input(
            st.field.edit.edit,
            fn(es) { BenchEdit(es) },
            size_pt=13.0,
            multiline=true,
            tab_inserts=true,
            on_edit_op=fn(es, op) { BenchEditOp(es, op) },
          )
          .key(ed_key)
          .w_pt(760.0)
          .h_pt(360.0)
          .padding(8.0),
          shortcuts,
          fn(cmd) { BenchCmd(cmd) },
        ),
      )
    },
    on_host: fn(_) { None },
  }
}

///|
test "p33a_workbench_undo_redo_focus_scoping_and_real_runtime_large_doc_bench" {
  // 1. Verify OS NSEvent.doubleClickInterval query returns a sane bounded threshold.
  let dci = @macos_host.double_click_interval_ns()
  assert_true(dci >= 150_000_000UL && dci <= 2_000_000_000UL)

  // 2. Verify workbench Cmd+Z / Cmd+Shift+Z Undo/Redo is strictly scoped to the focused editor
  //    (P1 #2 regression: focusing Search MUST disable menu Undo/Redo and ignore Cmd+Z for editor).
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
    1080.0,
    700.0,
    1.0,
  )
  rt.set_double_click_interval_ns(dci)
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let orig_text = rt.state().editor.committed_text()
  let editor_id = rt.scene().find_unique_by_key(wb_editor_key)
  let search_id = rt.scene().find_unique_by_key(wb_search_key)
  assert_true(editor_id.is_present() && search_id.is_present())
  let ed_rect = rt.scene().abs_rect(editor_id).unwrap()
  let sr_rect = rt.scene().abs_rect(search_id).unwrap()

  // Focus multiline editor via click and insert "XYZ"
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        10_000UL,
        1U,
        Down,
        Primary,
        0U,
        ed_rect.x + 20.0,
        ed_rect.y + 20.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        11_000UL,
        1U,
        Up,
        Primary,
        0U,
        ed_rect.x + 20.0,
        ed_rect.y + 20.0,
      ),
      @engine.HostEvent::Key(
        1U,
        12_000UL,
        7U,
        0U,
        Down,
        false,
        false,
        1U,
        1UL,
        "X",
        [InsertText(-1, 0, "XYZ")],
      ),
    ],
    12_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), editor_id)
  assert_true(wb_can_undo_focused(rt))
  assert_true(rt.state().editor.committed_text().contains("XYZ"))

  // Focus Search (verified by StableId) and send Cmd+Z with Search's current IME session:
  // menu validation MUST be false AND background multiline editor MUST NOT be undone!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        13_000UL,
        2U,
        Down,
        Primary,
        0U,
        sr_rect.x + 20.0,
        sr_rect.y + 18.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        14_000UL,
        2U,
        Up,
        Primary,
        0U,
        sr_rect.x + 20.0,
        sr_rect.y + 18.0,
      ),
    ],
    14_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), search_id)
  assert_true(!wb_can_undo_focused(rt))
  assert_true(!wb_can_redo_focused(rt))
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        15_000UL,
        6U,
        @engine.mod_meta,
        Down,
        false,
        false,
        2U,
        0UL,
        "z",
        [],
      ),
    ],
    15_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.state().editor.committed_text().contains("XYZ"))

  // Re-focus multiline editor -> menu Undo is enabled again -> Cmd+Z undoes "XYZ", Cmd+Shift+Z redoes it!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        16_000UL,
        3U,
        Down,
        Primary,
        0U,
        ed_rect.x + 20.0,
        ed_rect.y + 20.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        17_000UL,
        3U,
        Up,
        Primary,
        0U,
        ed_rect.x + 20.0,
        ed_rect.y + 20.0,
      ),
    ],
    17_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), editor_id)
  assert_true(wb_can_undo_focused(rt))
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        18_000UL,
        6U,
        @engine.mod_meta,
        Down,
        false,
        false,
        3U,
        0UL,
        "z",
        [],
      ),
    ],
    18_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().editor.committed_text(), orig_text)
  assert_true(wb_can_redo_focused(rt))

  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        19_000UL,
        6U,
        @engine.mod_meta | @engine.mod_shift,
        Down,
        false,
        false,
        3U,
        0UL,
        "z",
        [],
      ),
    ],
    19_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.state().editor.committed_text().contains("XYZ"))

  // 3. Real Runtime input + layout + scroll benchmark at 10k / 100k / 1M UTF-16 CU (§3.1.4).
  let sizes : Array[Int32] = [10_000, 100_000, 1_000_000]
  let bench_key : UInt64 = 0x5033_3361_6265_6E63UL
  for sz in sizes {
    let mut base_s = "NativeBit_bench_line_0123456789_abcdef_ghijkl_mnopqr_stuvwxyz_\n"
    while base_s.length() < sz {
      base_s = base_s + base_s
    }
    let doc = base_s.unsafe_substring(start=0, end=sz)
    let bench_rt = @element.Runtime::new(
      bench_editor_app(bench_key),
      { field: @base.UndoableEditField::new(text=doc), },
      800.0,
      400.0,
      1.0,
    )
    let b_shaper = @engine.DeterministicMetricsShaper::new()
    let b_host = @element.NoopHostOutbound::new()
    let b_clip = @element.MemoryClipboard::new()

    // Initial full layout + encode frame
    let t_init0 = @macos_host.host_now_ns()
    let _ = bench_rt.frame_with_host([], 0UL, b_shaper, b_host, b_clip, fn(_) {
      @engine.SubmitResult::Accepted
    })
    let init_us = (@macos_host.host_now_ns() - t_init0) / 1_000UL

    // Focus the editor via real Pointer Down/Up
    let bid = bench_rt.scene().find_unique_by_key(bench_key)
    assert_true(bid.is_present())
    let _ = bench_rt.frame_with_host(
      [
        @engine.HostEvent::Pointer(
          1U,
          1_000UL,
          1U,
          Down,
          Primary,
          0U,
          24.0,
          24.0,
        ),
        @engine.HostEvent::Pointer(1U, 2_000UL, 1U, Up, Primary, 0U, 24.0, 24.0),
      ],
      2_000UL,
      b_shaper,
      b_host,
      b_clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
    assert_eq(bench_rt.scene().focused_id(), bid)

    // Real Runtime input: 5 InsertText frames + Cmd+Z Undo + Cmd+Shift+Z Redo
    let t_inp0 = @macos_host.host_now_ns()
    for step = 0; step < 5; step = step + 1 {
      let ts = (10_000 + step * 1_000).to_uint64()
      let _ = bench_rt.frame_with_host(
        [
          @engine.HostEvent::Key(
            1U,
            ts,
            0U,
            0U,
            Down,
            false,
            false,
            1U,
            (step + 1).to_uint64(),
            "a",
            [InsertText(-1, 0, "a")],
          ),
        ],
        ts,
        b_shaper,
        b_host,
        b_clip,
        fn(_) { @engine.SubmitResult::Accepted },
      )
    }
    assert_eq(bench_rt.state().field.committed_text().length(), sz + 5)
    // Undo via real Cmd+Z Key event
    let _ = bench_rt.frame_with_host(
      [
        @engine.HostEvent::Key(
          1U,
          20_000UL,
          6U,
          @engine.mod_meta,
          Down,
          false,
          false,
          1U,
          0UL,
          "z",
          [],
        ),
      ],
      20_000UL,
      b_shaper,
      b_host,
      b_clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
    assert_eq(bench_rt.state().field.committed_text().length(), sz)
    // Redo via real Cmd+Shift+Z Key event
    let _ = bench_rt.frame_with_host(
      [
        @engine.HostEvent::Key(
          1U,
          21_000UL,
          6U,
          @engine.mod_meta | @engine.mod_shift,
          Down,
          false,
          false,
          1U,
          0UL,
          "z",
          [],
        ),
      ],
      21_000UL,
      b_shaper,
      b_host,
      b_clip,
      fn(_) { @engine.SubmitResult::Accepted },
    )
    assert_eq(bench_rt.state().field.committed_text().length(), sz + 5)
    let input_total_us = (@macos_host.host_now_ns() - t_inp0) / 1_000UL
    let avg_input_us = input_total_us / 7UL

    // Real Runtime scrolling: 10 Scroll frames, asserting real scroll-offset progress!
    let (_sx0, sy0) = bench_rt.scene().scroll_offset(bid).unwrap()
    let t_scr0 = @macos_host.host_now_ns()
    for s = 0; s < 10; s = s + 1 {
      let ts = (30_000 + s * 1_000).to_uint64()
      let _ = bench_rt.frame_with_host(
        [
          @engine.HostEvent::Scroll(
            1U,
            ts,
            Changed,
            None,
            true,
            0U,
            100.0,
            100.0,
            0.0,
            120.0,
          ),
        ],
        ts,
        b_shaper,
        b_host,
        b_clip,
        fn(_) { @engine.SubmitResult::Accepted },
      )
    }
    let scroll_total_us = (@macos_host.host_now_ns() - t_scr0) / 1_000UL
    let avg_scroll_us = scroll_total_us / 10UL
    let (_sx1, sy1) = bench_rt.scene().scroll_offset(bid).unwrap()
    assert_true(sy1 > sy0)
    println(
      "P3.3a Runtime bench doc_cu=\{sz}: init=\{init_us}us avg_input=\{avg_input_us}us avg_scroll=\{avg_scroll_us}us scroll_y=\{sy0}->\{sy1}",
    )
  }
}

///|
test "p33a_coretext_rtl_and_bidi_glyph_word_hit_test" {
  // Real macOS CoreText MacosTextShaper regression for RTL ("אבג דהו") and 1-char BiDi
  // ("abc א def", "אבג a דהו") glyph hit-testing and Runtime double-click word selection.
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
  // End-to-end Runtime double-click at x_gimel_left on 20pt "אבג דהו" MUST select "אבג"!
  let rtl_key : UInt64 = 0x5033_3361_7274_6C31UL
  let rtl_app : @element.App[BenchEditorState, BenchEditorMsg] = {
    update: fn(st, msg) {
      match msg {
        BenchEdit(es) => { field: st.field.apply_edit(es), }
        BenchEditOp(es, op) => { field: st.field.apply_edit_op(es, op), }
        BenchCmd(_) => st
      }
    },
    view: fn(st) {
      @element.div()
      .w_pt(400.0)
      .h_pt(120.0)
      .child(
        @element.text_input(
          st.field.edit.edit,
          fn(es) { BenchEdit(es) },
          size_pt=20.0,
          multiline=true,
        )
        .key(rtl_key)
        .w_pt(360.0)
        .h_pt(80.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_rtl = @element.Runtime::new(
    rtl_app,
    { field: @base.UndoableEditField::new(text=rtl), },
    400.0,
    120.0,
    1.0,
  )
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt_rtl.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt_rtl.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        100_000_000UL,
        1U,
        Down,
        Primary,
        0U,
        x_gimel_left,
        10.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        110_000_000UL,
        1U,
        Up,
        Primary,
        0U,
        x_gimel_left,
        10.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        200_000_000UL,
        2U,
        Down,
        Primary,
        0U,
        x_gimel_left,
        10.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        210_000_000UL,
        2U,
        Up,
        Primary,
        0U,
        x_gimel_left,
        10.0,
      ),
    ],
    210_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_rtl.state().field.edit.edit.selected_text(), "אבג")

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

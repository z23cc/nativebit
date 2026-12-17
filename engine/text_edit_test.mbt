///|
test "TextEditState UTF-16 surrogate safety, composition lifecycle, single-line sanitization, and selection" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  // 1. Surrogate pair "A🚀B" (len = 4: 'A'=0, high=1, low=2, 'B'=3)
  let s0 = @engine.TextEditState::new(text="A🚀B")
  assert_eq(s0.text.length(), 4)
  assert_eq(s0.focus, 4)
  assert_eq(@engine.align_utf16_down("A🚀B", 2), 1)
  assert_eq(@engine.align_utf16_up("A🚀B", 2), 3)
  assert_eq(@engine.align_utf16_range_outward("A🚀B", 2, 2), (1, 3))

  // Left from 4 -> 3 -> 1 (skips entire emoji!) -> 0
  let (s1, _) = s0.apply_selector(@engine.sel_move_left, shaper, None, 14.0)
  assert_eq(s1.focus, 3)
  let (s2, _) = s1.apply_selector(@engine.sel_move_left, shaper, None, 14.0)
  assert_eq(s2.focus, 1)
  let (s3, _) = s2.apply_selector(@engine.sel_move_left, shaper, None, 14.0)
  assert_eq(s3.focus, 0)
  // Right from 0 -> 1 -> 3 (skips entire emoji!) -> 4
  let (s4, _) = s3.apply_selector(@engine.sel_move_right, shaper, None, 14.0)
  assert_eq(s4.focus, 1)
  let (s5, _) = s4.apply_selector(@engine.sel_move_right, shaper, None, 14.0)
  assert_eq(s5.focus, 3)

  // DeleteBackward right after emoji deletes BOTH surrogate code units cleanly
  let (s_del, _) = s5.apply_selector(
    @engine.sel_delete_backward,
    shaper,
    None,
    14.0,
  )
  assert_eq(s_del.text, "AB")
  assert_eq(s_del.focus, 1)

  // Mid-surrogate replacement range expands outward so emoji is never split
  let s_mid = s0.apply_insert_text(2, 0, "X")
  assert_eq(s_mid.text, "AXB")
  assert_eq(s_mid.focus, 2)

  // 2. IME composition lifecycle: SetMarkedText, committed_text, SetMarkedText(""), UnmarkText
  let c0 = @engine.TextEditState::new(text="Hi")
  let c1 = c0.apply_set_marked_text(-1, 0, 2, 3, "nihao", [
    { start: 0U, len: 2U, style: @engine.clause_style_unselected, },
    { start: 2U, len: 3U, style: @engine.clause_style_selected, },
  ])
  assert_true(c1.has_marked())
  assert_eq(c1.text, "Hinihao")
  assert_eq(c1.committed_text(), "Hi")
  assert_eq(c1.marked_start, 2)
  assert_eq(c1.marked_len, 5)
  assert_eq(c1.anchor, 4)
  assert_eq(c1.focus, 7)

  // Selector during composition via apply_key_interp MUST be consumed without editing
  let (c1_sel, sel_consumed) = c1.apply_key_interp(
    Selector(@engine.sel_delete_backward),
    shaper,
    None,
    14.0,
  )
  assert_true(sel_consumed)
  assert_eq(c1_sel, c1)

  // SetMarkedText("") deletes the replaced marked range and exits composition
  let c_empty = c1.apply_set_marked_text(-1, 0, 0, 0, "", [])
  assert_true(!c_empty.has_marked())
  assert_eq(c_empty.text, "Hi")
  assert_eq(c_empty.focus, 2)

  // UnmarkText commits marked text in place and places caret at end
  let c_unmark = c1.apply_unmark_text()
  assert_true(!c_unmark.has_marked())
  assert_eq(c_unmark.text, "Hinihao")
  assert_eq(c_unmark.committed_text(), "Hinihao")
  assert_eq(c_unmark.focus, 7)

  // 3. Single-line hard sanitizer collapses \r\n, \r, \n into spaces; multiline preserves
  let sl = @engine.TextEditState::new().apply_paste(
    "line1\r\nline2\nline3\rline4",
    multiline=false,
  )
  assert_eq(sl.text, "line1 line2 line3 line4")
  let ml = @engine.TextEditState::new().apply_paste("a\nb", multiline=true)
  assert_eq(ml.text, "a\nb")

  // 4. Directed Shift+Left / Shift+Right selection + non-Shift collapse + Word movement (ASCII + CJK)
  let w0 = @engine.TextEditState::new(text="hi 世界!")
  let (w1, _) = w0.apply_selector(
    @engine.sel_move_left_and_modify_selection,
    shaper,
    None,
    14.0,
  )
  let (w2, _) = w1.apply_selector(
    @engine.sel_move_left_and_modify_selection,
    shaper,
    None,
    14.0,
  )
  assert_eq(w2.anchor, 6)
  assert_eq(w2.focus, 4)
  assert_eq(w2.selected_text(), "界!")
  // Non-Shift Left collapses selection to min without moving further
  let (w3, _) = w2.apply_selector(@engine.sel_move_left, shaper, None, 14.0)
  assert_eq(w3.anchor, 4)
  assert_eq(w3.focus, 4)
  // Word left from end: "!" -> "界" -> "世" -> "hi"
  let (wb1, _) = w0.apply_selector(
    @engine.sel_move_word_left,
    shaper,
    None,
    14.0,
  )
  assert_eq(wb1.focus, 5) // before '!'
  let (wb2, _) = wb1.apply_selector(
    @engine.sel_move_word_left,
    shaper,
    None,
    14.0,
  )
  assert_eq(wb2.focus, 4) // before '界' (CJK single-char word)
  let (wb3, _) = wb2.apply_selector(
    @engine.sel_move_word_left,
    shaper,
    None,
    14.0,
  )
  assert_eq(wb3.focus, 3) // before '世'
  let (wb4, _) = wb3.apply_selector(
    @engine.sel_move_word_left,
    shaper,
    None,
    14.0,
  )
  assert_eq(wb4.focus, 0) // before 'hi'
}

///|
test "DeterministicMetricsShaper TextLayoutPort bidirectional caret queries, soft-wrap affinity, goal_x_pt, and C3 virtual trailing line" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let para = @engine.TextLayoutPort::shape_paragraph(
    shaper, "A🚀B\ncd", 10.0, -1.0,
  )
  assert_eq(para.lines.length(), 2)
  // Endpoints & mid-surrogate downward alignment
  assert_eq(
    @engine.TextLayoutPort::caret_x_for_utf16(shaper, para.shape_id, 0, 0),
    Some((0.0 : Float)),
  )
  let x1 = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    para.shape_id,
    0,
    1,
  ).unwrap()
  let x_mid = @engine.TextLayoutPort::caret_x_for_utf16(
    shaper,
    para.shape_id,
    0,
    2,
  ).unwrap()
  assert_eq(x_mid, x1) // mid-surrogate aligns down to high surrogate
  assert_eq(
    @engine.TextLayoutPort::caret_x_for_utf16(shaper, para.shape_id, 0, 4),
    Some(para.lines[0].width_pt),
  )
  // NaN / -Inf -> line start, +Inf -> line end
  let pos_inf : Float = (1.0 : Float) / (0.0 : Float)
  let neg_inf : Float = (-1.0 : Float) / (0.0 : Float)
  let nan_v : Float = (0.0 : Float) / (0.0 : Float)
  assert_eq(
    @engine.TextLayoutPort::utf16_for_x(shaper, para.shape_id, 0, nan_v),
    Some(0),
  )
  assert_eq(
    @engine.TextLayoutPort::utf16_for_x(shaper, para.shape_id, 0, neg_inf),
    Some(0),
  )
  assert_eq(
    @engine.TextLayoutPort::utf16_for_x(shaper, para.shape_id, 0, pos_inf),
    Some(4),
  )
  // OOB / released / bumped font_epoch -> strictly None
  assert_eq(
    @engine.TextLayoutPort::caret_x_for_utf16(shaper, para.shape_id, 0, 99),
    None,
  )
  assert_eq(
    @engine.TextLayoutPort::caret_x_for_utf16(shaper, para.shape_id, 5, 0),
    None,
  )
  @engine.TextLayoutPort::release_shape(shaper, para.shape_id)
  assert_eq(
    @engine.TextLayoutPort::caret_x_for_utf16(shaper, para.shape_id, 0, 0),
    None,
  )
  assert_eq(
    @engine.TextLayoutPort::utf16_for_x(shaper, para.shape_id, 0, 0.0),
    None,
  )

  // Soft-wrap CaretAffinity (Upstream vs Downstream) & sticky goal_x_pt across short middle line
  let wrap_text = "abcdef\nx\nabcdef"
  let sp_ml = @engine.TextLayoutPort::shape_paragraph(
    shaper, wrap_text, 10.0, -1.0,
  )
  // Start at end of line 0 ("abcdef", offset 6), Down -> line 1 ("x", offset 8), Down -> line 2 ("abcdef", offset 15)
  let mut st = {
    ..@engine.TextEditState::new(text=wrap_text),
    anchor: 6,
    focus: 6,
  }
  let (st1, _) = st.apply_selector(
    @engine.sel_move_down,
    shaper,
    Some(sp_ml),
    10.0,
  )
  assert_eq(st1.focus, 8) // end of "x"
  assert_true(st1.goal_x_pt > 30.0) // remembered line 0's end X!
  let (st2, _) = st1.apply_selector(
    @engine.sel_move_down,
    shaper,
    Some(sp_ml),
    10.0,
  )
  assert_eq(st2.focus, 15) // snapped back to end of line 2 using sticky goal_x_pt!
  st = st2
  assert_eq(st.goal_x_pt, st1.goal_x_pt)

  // Soft-wrapped boundary: MoveToEndOfLine on line 0 sets Upstream
  let sp_soft = @engine.TextLayoutPort::shape_paragraph(
    shaper, "abcdefghij", 10.0, 26.0,
  )
  assert_true(sp_soft.lines.length() >= 2)
  let s_soft0 = {
    ..@engine.TextEditState::new(text="abcdefghij"),
    anchor: 0,
    focus: 0,
  }
  let (s_eol, _) = s_soft0.apply_selector(
    @engine.sel_move_to_end_of_line,
    shaper,
    Some(sp_soft),
    10.0,
  )
  assert_eq(s_eol.focus, sp_soft.lines[0].utf16_len)
  assert_eq(s_eol.affinity, Upstream)
  let (resolved_ln, resolved_aff) = @engine.resolve_caret_visual_line(
    sp_soft.lines,
    s_eol.focus,
    s_eol.affinity,
  )
  assert_eq(resolved_ln, 0)
  assert_eq(resolved_aff, Upstream)

  // C3: trailing newline synthesizes virtual empty line + extra height
  let sp_nl = @engine.TextLayoutPort::shape_paragraph(
    shaper, "abc\n", 10.0, -1.0,
  )
  let vlines = @engine.editable_visual_lines("abc\n", sp_nl, 10.0)
  assert_eq(vlines.length(), 2)
  assert_eq(vlines[1].utf16_start, 4)
  assert_eq(vlines[1].utf16_len, 0)
  assert_true(@engine.editable_extra_height_pt("abc\n", sp_nl, 10.0) > 0.0)
  assert_eq(
    @engine.caret_x_on_visual_line(shaper, sp_nl, vlines, 1, 4),
    Some((0.0 : Float)),
  )

  // bump_font_epoch clears DeterministicMetricsShaper shape table
  let _ = shaper.bump_font_epoch()
  assert_eq(
    @engine.TextLayoutPort::caret_x_for_utf16(shaper, sp_nl.shape_id, 0, 0),
    None,
  )
}

///|
test "Scene encodes an IME underline until its text overlay is cleared" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let edit = @engine.TextEditState::new().apply_set_marked_text(
    -1,
    0,
    2,
    0,
    "ni",
    [],
  )
  let layout = @engine.LayoutStyle::default()
  let outer = arena.push_box(
    -1,
    1UL,
    layout,
    None,
    -1,
    -1,
    control_flags=@engine.ctrl_text_input,
  )
  let text = arena.push_text(
    outer,
    2UL,
    layout,
    None,
    edit.text,
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena.set_text_target(outer, text)
  arena.set_root(outer)
  scene.reconcile(arena)
  scene.layout(100.0, 40.0, shaper)

  let outer_id = scene.root_id()
  let clear = @nb.Color::transparent()
  let baseline = @engine.decode_packet(scene.encode(100.0, 40.0, 1.0, clear))
  assert_eq(baseline.quads.length(), 0)

  let style = @engine.TextOverlayStyle::default()
  let geometry = scene.apply_text_edit_overlay(
    outer_id, edit, style, false, false, 100.0, 40.0, shaper,
  )
  assert_true(geometry is Some(_))
  let marked = @engine.decode_packet(scene.encode(100.0, 40.0, 1.0, clear))
  assert_eq(marked.quads.map(q => q.fill), [style.underline_unselected])

  scene.clear_text_overlay(outer_id)
  let cleared = @engine.decode_packet(scene.encode(100.0, 40.0, 1.0, clear))
  assert_eq(cleared.cmds, baseline.cmds)
  assert_eq(cleared.quads, baseline.quads)
}

///|
test "Double scroll offset preserves 0.1pt precision at 1,999,000pt (P2.2 Step 0)" {
  let arena = @engine.FrameArena::new()
  let r = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
      overflow: Clip,
    },
    None,
    -1,
    -1,
  )
  arena.set_root(r)
  let scene = @engine.Scene::new()
  scene.reconcile(arena)
  let rid = scene.root_id()
  scene.set_scroll_offset_d(rid, 0.0, 1_999_000.0)
  let (_, y0) = scene.scroll_offset_d(rid).unwrap()
  scene.set_scroll_offset_d(rid, 0.0, y0 + 0.1)
  let (_, y1) = scene.scroll_offset_d(rid).unwrap()
  assert_true((y1 - y0 - 0.1).abs() < 1.0e-9)
}

///|
test "editor reshaping uses the rendered wrap constraint, not the intrinsic rect" {
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root_style : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(60.0)),
    direction: Row,
  }
  let root = scene.create_box(1UL, root_style)
  let text = scene.create_text(
    2UL,
    @engine.LayoutStyle::default(),
    "abc",
    @engine.TextStyle::default(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  scene.layout(200.0, 60.0, shaper)
  assert_true(scene.layout_rect(text).unwrap().w < 40.0)
  let rendered = scene.shaped_of(text).unwrap().shape_id
  let reused = scene.with_text_shape(text, "abc", shaper, (shape, _) => {
    shape.unwrap().shape_id
  })
  assert_eq(reused, rendered)
  let (temporary, lines) = scene.with_text_shape(text, "abcdefghijkl", shaper, (
    shape,
    _,
  ) => {
    let shape = shape.unwrap()
    (shape.shape_id, shape.lines.length())
  })
  assert_eq(lines, 1)
  assert_true(temporary != rendered)
  assert_eq(
    @engine.TextLayoutPort::utf16_for_x(shaper, temporary, 0, 1.0),
    None,
  )
  assert_eq(scene.shaped_of(text).unwrap().shape_id, rendered)
  // Both available widths fit the old text and keep its placed rect unchanged.
  // Revisit the larger width through the measurement cache.
  for (width, expected_lines) in [((40.0 : Float), 3), ((200.0 : Float), 1)] {
    assert_true(scene.set_layout(root, root_style.with_w(Pt(width))))
    scene.layout(200.0, 60.0, shaper)
    assert_eq(scene.shaped_of(text).unwrap().shape_id, rendered)
    let lines = scene.with_text_shape(text, "abcdefghijkl", shaper, (shape, _) => {
      shape.unwrap().lines.length()
    })
    assert_eq(lines, expected_lines)
  }
}

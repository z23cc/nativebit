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
fn check_unshaped_selector(
  state : @engine.TextEditState,
  selector : UInt32,
  multiline~ : Bool = true,
) -> @engine.TextEditState raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let (direct, direct_ok) = state.apply_unshaped_selector(selector, multiline~)
  let (via_none, none_ok) = state.apply_selector(
    selector,
    shaper,
    None,
    14.0,
    multiline~,
  )
  assert_true(direct_ok)
  assert_true(none_ok)
  assert_eq(direct, via_none)
  direct
}

///|
test "apply_unshaped_selector and apply_selector(_, None) use hard lines with UTF-16 alignment" {
  // 1. Multiline: "abcdef\nxy\nabcdef"
  //    line 0: [0..6], '\n' at 6
  //    line 1: [7..9], '\n' at 9
  //    line 2: [10..16]
  let ml = "abcdef\nxy\nabcdef"
  let at = (pos : Int32) => {
    ..@engine.TextEditState::new(text=ml),
    anchor: pos,
    focus: pos,
  }

  // Beginning / end of line stay inside the current hard line.
  let bol_mid = check_unshaped_selector(
    at(8),
    @engine.sel_move_to_beginning_of_line,
  )
  assert_eq((bol_mid.anchor, bol_mid.focus), (7, 7))
  let bol_sel = check_unshaped_selector(
    at(8),
    @engine.sel_move_to_beginning_of_line_and_modify_selection,
  )
  assert_eq((bol_sel.anchor, bol_sel.focus), (8, 7))
  let eol_mid = check_unshaped_selector(at(8), @engine.sel_move_to_end_of_line)
  assert_eq((eol_mid.anchor, eol_mid.focus), (9, 9))
  let eol_sel = check_unshaped_selector(
    at(8),
    @engine.sel_move_to_end_of_line_and_modify_selection,
  )
  assert_eq((eol_sel.anchor, eol_sel.focus), (8, 9))
  let bol_last = check_unshaped_selector(
    at(14),
    @engine.sel_move_to_beginning_of_line,
  )
  assert_eq((bol_last.anchor, bol_last.focus), (10, 10))
  let eol_first = check_unshaped_selector(
    at(2),
    @engine.sel_move_to_end_of_line,
  )
  assert_eq((eol_first.anchor, eol_first.focus), (6, 6))

  // Delete to beginning of line deletes only the current hard-line prefix (or active selection).
  let del_mid = check_unshaped_selector(
    at(8),
    @engine.sel_delete_to_beginning_of_line,
  )
  assert_eq(del_mid.text, "abcdef\ny\nabcdef")
  assert_eq((del_mid.anchor, del_mid.focus), (7, 7))
  let del_last = check_unshaped_selector(
    at(16),
    @engine.sel_delete_to_beginning_of_line,
  )
  assert_eq(del_last.text, "abcdef\nxy\n")
  assert_eq((del_last.anchor, del_last.focus), (10, 10))
  let with_sel = { ..at(14), anchor: 11, focus: 14, }
  let del_sel = check_unshaped_selector(
    with_sel, @engine.sel_delete_to_beginning_of_line,
  )
  assert_eq(del_sel.text, "abcdef\nxy\naef")
  assert_eq((del_sel.anchor, del_sel.focus), (11, 11))

  // Up preserves UTF-16 column, clamps to shorter line, and goes to 0 on the first line.
  let up_clamp = check_unshaped_selector(at(14), @engine.sel_move_up)
  assert_eq((up_clamp.anchor, up_clamp.focus), (9, 9))
  let up_clamp_sel = check_unshaped_selector(
    at(14),
    @engine.sel_move_up_and_modify_selection,
  )
  assert_eq((up_clamp_sel.anchor, up_clamp_sel.focus), (14, 9))
  let up_keep = check_unshaped_selector(at(11), @engine.sel_move_up)
  assert_eq((up_keep.anchor, up_keep.focus), (8, 8))
  let up_to_first = check_unshaped_selector(at(8), @engine.sel_move_up)
  assert_eq((up_to_first.anchor, up_to_first.focus), (1, 1))
  let up_first_line = check_unshaped_selector(at(3), @engine.sel_move_up)
  assert_eq((up_first_line.anchor, up_first_line.focus), (0, 0))
  let up_first_sel = check_unshaped_selector(
    at(3),
    @engine.sel_move_up_and_modify_selection,
  )
  assert_eq((up_first_sel.anchor, up_first_sel.focus), (3, 0))

  // Down preserves UTF-16 column, clamps to shorter line, and goes to len on the last line.
  let dn_clamp = check_unshaped_selector(at(4), @engine.sel_move_down)
  assert_eq((dn_clamp.anchor, dn_clamp.focus), (9, 9))
  let dn_clamp_sel = check_unshaped_selector(
    at(4),
    @engine.sel_move_down_and_modify_selection,
  )
  assert_eq((dn_clamp_sel.anchor, dn_clamp_sel.focus), (4, 9))
  let dn_keep = check_unshaped_selector(at(1), @engine.sel_move_down)
  assert_eq((dn_keep.anchor, dn_keep.focus), (8, 8))
  let dn_to_last = check_unshaped_selector(at(8), @engine.sel_move_down)
  assert_eq((dn_to_last.anchor, dn_to_last.focus), (11, 11))
  let dn_last_line = check_unshaped_selector(at(12), @engine.sel_move_down)
  assert_eq((dn_last_line.anchor, dn_last_line.focus), (16, 16))
  let dn_last_sel = check_unshaped_selector(
    at(12),
    @engine.sel_move_down_and_modify_selection,
  )
  assert_eq((dn_last_sel.anchor, dn_last_sel.focus), (12, 16))

  // 2. Single-line text matches the previous 0 / len behavior for every selector.
  let sl = {
    ..@engine.TextEditState::new(text="hello world"),
    anchor: 5,
    focus: 5,
  }
  assert_eq(
    check_unshaped_selector(
      sl,
      @engine.sel_move_to_beginning_of_line,
      multiline=false,
    ).focus,
    0,
  )
  assert_eq(
    check_unshaped_selector(sl, @engine.sel_move_up, multiline=false).focus,
    0,
  )
  assert_eq(
    check_unshaped_selector(
      sl,
      @engine.sel_move_to_end_of_line,
      multiline=false,
    ).focus,
    11,
  )
  assert_eq(
    check_unshaped_selector(sl, @engine.sel_move_down, multiline=false).focus,
    11,
  )
  let sl_up_sel = check_unshaped_selector(
    sl,
    @engine.sel_move_up_and_modify_selection,
    multiline=false,
  )
  assert_eq((sl_up_sel.anchor, sl_up_sel.focus), (5, 0))
  let sl_dn_sel = check_unshaped_selector(
    sl,
    @engine.sel_move_down_and_modify_selection,
    multiline=false,
  )
  assert_eq((sl_dn_sel.anchor, sl_dn_sel.focus), (5, 11))
  let sl_del = check_unshaped_selector(
    sl,
    @engine.sel_delete_to_beginning_of_line,
    multiline=false,
  )
  assert_eq(sl_del.text, " world")
  assert_eq(sl_del.focus, 0)

  // 3. Surrogate pair boundary alignment on Up / Down and line operations.
  //    line 0: 'A'(0), '🚀'(1..3), 'B'(3), 'C'(4), '\n'(5)
  //    line 1: '1'(6), '2'(7), '3'(8), '4'(9), '\n'(10)
  //    line 2: 'X'(11), '😀'(12..14), 'Y'(14), 'Z'(15)
  let sp_text = "A🚀BC\n1234\nX😀YZ"
  let sp_mid = {
    ..@engine.TextEditState::new(text=sp_text),
    anchor: 8,
    focus: 8,
  }
  // Col 2 on line 1 lands in the middle of '🚀' (2) on line 0 -> aligns down to 1.
  let sp_up = check_unshaped_selector(sp_mid, @engine.sel_move_up)
  assert_eq((sp_up.anchor, sp_up.focus), (1, 1))
  let sp_up_sel = check_unshaped_selector(
    sp_mid, @engine.sel_move_up_and_modify_selection,
  )
  assert_eq((sp_up_sel.anchor, sp_up_sel.focus), (8, 1))
  // Col 2 on line 1 lands in the middle of '😀' (13) on line 2 -> aligns down to 12.
  let sp_dn = check_unshaped_selector(sp_mid, @engine.sel_move_down)
  assert_eq((sp_dn.anchor, sp_dn.focus), (12, 12))
  let sp_dn_sel = check_unshaped_selector(
    sp_mid, @engine.sel_move_down_and_modify_selection,
  )
  assert_eq((sp_dn_sel.anchor, sp_dn_sel.focus), (8, 12))
  // Delete to BOL from after '😀' deletes only "X😀" on line 2.
  let sp_line2 = {
    ..@engine.TextEditState::new(text=sp_text),
    anchor: 14,
    focus: 14,
  }
  let sp_del = check_unshaped_selector(
    sp_line2, @engine.sel_delete_to_beginning_of_line,
  )
  assert_eq(sp_del.text, "A🚀BC\n1234\nYZ")
  assert_eq(sp_del.focus, 11)
}

///|
fn guide_stroke_entries(
  f : Fx,
) -> Array[(@engine.StrokePlace, Array[@engine.Stroke])] raise {
  let out : Array[(@engine.StrokePlace, Array[@engine.Stroke])] = []
  guard f.driver.staged_ext_packet() is Some({ base, sidecar: Some(side), .. }) else {
    return out
  }
  for
    e in @engine.decode_sidecar_ext(base, side, @engine.host_cap_all).1.unwrap().entries {
    if e is Strokes(_, place, run) {
      out.push((place, run.strokes()))
    }
  }
  out
}

///|
fn install_guides_ext(f : Fx) -> Unit {
  let pixels = @engine.MockPixelPort::new()
  f.driver.set_surface_host(
    Some(@signal.SurfaceHost::new(pixels, caps=@engine.host_cap_all)),
  )
  let ext = f.driver.surface_ext()
  ext.set_host_caps(@engine.host_cap_all)
  ignore(ext.install())
}

///|
fn guides_ax(f : Fx) -> Array[AxView] {
  ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
}

///|
fn first_strokes(f : Fx) -> Array[@engine.Stroke] raise {
  let out : Array[@engine.Stroke] = []
  for e in guide_stroke_entries(f) {
    if e.0.x < 50.0 {
      out.append(e.1)
    }
  }
  out
}

///|
test "B.1 visible blanks render dots and arrows as strokes only and never touch text, selection, copy or AX" {
  let f = layered_fx(w=600, h=320)
  install_guides_ext(f)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let src = "  let\tx = 1\n\ty = 2"
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, src, language=MoonBit)
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  let mode = f.scope.signal(@widgets.VisibleBlanks::Hidden)
  assist.guides(blanks=() => mode.get())
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    501UL,
    ed,
    width=600,
    height=320,
    assist~,
  )
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(first_strokes(f).length(), 0)
  assert_true(f.driver.frame_ext(shaper) is Unchanged)

  mode.set(All)
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  let all_s = first_strokes(f)
  let single_dots = all_s.filter(s => s.round)
  let run_dots = all_s.filter(s => s.dash > 0.0)
  let arrow_segs = all_s.filter(s => !s.round && s.dash == 0.0)
  assert_eq(run_dots.length(), 1)
  assert_eq(single_dots.length(), 4)
  assert_eq(arrow_segs.length(), 6)

  mode.set(Selection)
  assist_caret(f, ed, 2)
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(first_strokes(f).length(), 0)

  assert_true(ed.set_selections([(0, 6)]))
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  let sel_s = first_strokes(f)
  assert_eq(sel_s.filter(s => s.dash > 0.0).length(), 1)
  assert_eq(sel_s.filter(s => !s.round && s.dash == 0.0).length(), 3)

  // Text, selection, copied range and AX packet never contain '·' or '→'.
  assert_eq(ed.text(), src)
  assert_eq(ed.selection_range(), (0, 6))
  assert_eq(ed.text()[0:6].to_owned(), "  let\t")
  for rec in guides_ax(f) {
    assert_false(rec.label.contains("·") || rec.label.contains("→"))
    assert_false(rec.value.contains("·") || rec.value.contains("→"))
  }

  // IME composition hides visible blanks while composing.
  ignore(f.driver.focus_id(field.id()))
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(first_strokes(f).length(), 0)
}

///|
test "B.2 indent guides handle spaces, tabs, empty lines, active caret guide, soft wrap, inline blocks and fold navigator" {
  let f = layered_fx(w=240, h=420)
  install_guides_ext(f)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let src = "fn f() {\n  if ok {\n\t\tx_long_identifier_wrapping_across_narrow_editor_width()\n\n\t\ty()\n  }\n}\n\nfn g() {\n}"
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, src, language=MoonBit)
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.guides(indent_guides=() => true, tab_stops=() => 2, rulers=() => [12])
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    502UL,
    ed,
    width=240,
    height=420,
    assist~,
  )
  let caret_in_x = src.find("x_long").unwrap() + 2
  assist_caret(f, ed, caret_in_x)
  let remove_block = assist.block(1, 36, (sc, row) => {
    f.ui.text(sc, row, () => "Inline review", size=12.0, color=p => {
      p.text_primary
    })
    |> ignore
  })
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  let scene = f.scene()
  let sp = scene.shaped_of(field.id()).unwrap()
  let vlines = @engine.editable_visual_lines(ed.text(), sp, 14.0)
  // Line 2 wrapped into multiple visual rows.
  assert_true(vlines.length() > 10)
  let strokes = first_strokes(f)
  let active = strokes.filter(s => (s.width - 1.4).abs() < 0.01)
  let passive = strokes.filter(s => (s.width - 1.0).abs() < 0.01 && s.x0 == s.x3)
  assert_true(active.length() >= 3)
  assert_true(passive.length() >= 4)
  // Active guide is highlighted on the enclosing level 1 (not level 0).
  let min_gx = strokes
    .filter(s => s.x0 == s.x3)
    .fold(init=9999.0, (m, s) => m.min(s.x0))
  assert_true(active[0].x0 > min_gx + 4.0)

  // Blank line inside block (source line 3) has indent guides, while top-level blank line (source line 7) has none.
  let mut blank_inside_vi = -1
  let mut blank_top_vi = -1
  let inside_off = src.find("\n\n\t\ty").unwrap() + 1
  let top_off = src.find("\n\nfn g").unwrap() + 1
  for i, vl in vlines {
    if vl.utf16_start == inside_off {
      blank_inside_vi = i
    }
    if vl.utf16_start == top_off {
      blank_top_vi = i
    }
  }
  assert_true(blank_inside_vi >= 0 && blank_top_vi >= 0)
  let (bi_t, bi_b) = @engine.visual_line_band(vlines, blank_inside_vi)
  let (bt_t, bt_b) = @engine.visual_line_band(vlines, blank_top_vi)
  let bi_mid = ((bi_t + bi_b) * 0.5).to_double()
  let bt_mid = ((bt_t + bt_b) * 0.5).to_double()
  let guides_only = strokes.filter(s => s.x0 == s.x3 && s.x0 < min_gx + 40.0)
  assert_eq(
    guides_only.filter(s => s.y0 <= bi_mid && s.y3 >= bi_mid).length(),
    2,
  )
  assert_eq(
    guides_only.filter(s => s.y0 <= bt_mid && s.y3 >= bt_mid).length(),
    0,
  )

  // Neither indent guides nor column rulers cross the 36pt EditorBlock gap after line 1.
  let (_, l1_bot) = @engine.visual_line_band(vlines, 1)
  let gap_mid = l1_bot.to_double() + 18.0
  assert_false(
    strokes.any(s => s.x0 == s.x3 && s.y0 < gap_mid && s.y3 > gap_mid),
  )
  remove_block()

  // Open fold navigator (Cmd/Ctrl+Shift+O): inner `if ok` folds -> 2 guides; Right expands -> 8 guides.
  ignore(f.driver.focus_id(field.id()))
  assert_true(f.driver.frame_ext(shaper) is (Staged(Accepted) | Unchanged))
  ignore(
    f.driver.push_key(
      @signal.KeyInput::chord(f.driver.primary_mod() | @engine.mod_shift, 'o'),
    ),
  )
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  let count_fold_guides = () => {
    let mut n = 0
    for i, entry in guide_stroke_entries(f) {
      if i > 0 {
        n += entry.1.filter(s => s.x0 == s.x3 && s.x0 >= 50.0).length()
      }
    }
    n
  }
  assert_eq(count_fold_guides(), 2)
  ignore(f.driver.push_key(@signal.KeyInput::key(@engine.vk_right)))
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(count_fold_guides(), 8)
}

///|
test "B.3 column rulers align ASCII, spaces, tabs, wide CJK and emoji across metrics zoom, zoom_pan and DPI scale" {
  let f = layered_fx(w=720, h=320)
  install_guides_ext(f)
  let shaper = @engine.DeterministicMetricsShaper::new()
  // Every line ends at logical column 20.
  let lines_20 = [
    "01234567890123456789", "                    ", "\t\t\t\t\t", "中中中中中中中中中中",
    "🚀🚀🚀🚀🚀🚀🚀🚀🚀🚀",
  ]
  let src = lines_20.join("\n")
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, src, language=MoonBit)
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  // Hostile columns (-5, 0, 20000) are ignored; 20 and 40 render.
  assist.guides(rulers=() => [-5, 0, 20, 40, 20000])
  let zp = @widgets.ZoomPan::new(f.scope, fitted=false)
  let mut field_id = @engine.StableId::invalid()
  f.ui.zoom_pan(
    f.scope,
    f.root,
    503UL,
    () => "Zoomed editor",
    zp,
    (sc, inner) => {
      let fld = f.ui.code_editor(
        sc,
        inner,
        504UL,
        ed,
        width=680,
        height=260,
        assist~,
      )
      field_id = fld.id()
    },
    size=() => (700.0, 280.0),
    layout=@engine.LayoutStyle::default().with_w(Pt(700.0)).with_h(Pt(280.0)),
  )
  |> ignore
  for _ in 0..<3 {
    ignore(f.driver.frame_ext(shaper, viewport_w=720.0, viewport_h=320.0))
  }
  zp.zoom_to(1.5)
  assert_true(
    f.driver.frame_ext(shaper, viewport_w=720.0, viewport_h=320.0)
    is Staged(Accepted),
  )

  let check_alignment = (font_sz : Float, want_sx : Float) => {
    let entries = guide_stroke_entries(f)
    assert_eq(entries.length(), 1)
    let (place, strokes) = entries[0]
    assert_true((place.sx - want_sx).abs() < 0.001)
    let rulers = strokes.filter(s => {
      s.x0 == s.x3 && (s.width - 1.0).abs() < 0.01
    })
    assert_eq(rulers.length(), 2)
    let r20 = rulers[0].x0.min(rulers[1].x0)
    let r40 = rulers[0].x0.max(rulers[1].x0)
    let pad_l = (font_sz + 12.0).to_double()
    assert_true((r40 - pad_l - 2.0 * (r20 - pad_l)).abs() < 0.05)
    let sp = f.scene().shaped_of(field_id).unwrap()
    let mut off = 0
    for li, line in lines_20 {
      let end = off + line.length()
      let cx = shaper
        .caret_x_for_utf16(sp.shape_id, li, end)
        .unwrap()
        .to_double()
      assert_true((pad_l + cx - r20).abs() < 0.25)
      off = end + 1
    }
  }
  check_alignment(14.0, 1.5)

  // Font-metrics zoom (20pt) and 2x DPI scale both keep wide chars aligned to ruler 20.
  f.ui.set_metrics({ ..@widgets.Metrics::regular(), font_size_pt: 20.0, })
  assert_true(
    f.driver.frame_ext(shaper, viewport_w=720.0, viewport_h=320.0, scale=2.0)
    is Staged(Accepted),
  )
  check_alignment(20.0, 3.0)
}

///|
test "B.4 change bars and overview marks pass WCAG contrast in both themes, defer long diffs, and jump on click or keys" {
  let f = layered_fx(w=640, h=300)
  install_guides_ext(f)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let base = "line0\nline1\nremoved_a\nremoved_b\nkeep\nmod_old\nmid\nend\n"
  let src = "line0\nline1\nkeep\nmod_new\nmid\nadded_1\nadded_2\nend\n"
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, src, language=MoonBit)
  ed.query_buffer().set_text("keep") |> ignore
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assert_true(
    assist.set_marks([
      { start: 0, end: 5, severity: Error, message: "bad header", },
    ]),
  )
  let mode = f.scope.signal(@widgets.EditorChanges::BaseText(base))
  assist.guides(changes=() => mode.get())
  let slot = f.ui.column(f.scope, f.root)
  let sbox = f.driver.watch_layout(slot)
  let field = f.ui.code_editor(
    f.scope,
    slot,
    505UL,
    ed,
    width=300,
    height=300,
    size=() => (sbox().w, 300.0),
    assist~,
  )

  for pal in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    f.ui.set_palette(pal)
    assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
    let entries = guide_stroke_entries(f)
    assert_eq(entries.length(), 2)
    let g_strokes = entries[0].1.filter(s => s.x0 > 0.0 && s.x0 < 26.0)
    // Added (solid width 3), Modified (dashed width 3), Removed (horizontal stem + bar width 2).
    assert_true(g_strokes.any(s => s.width == 3.0 && s.dash == 0.0))
    assert_true(g_strokes.any(s => s.width == 3.0 && s.dash > 0.0))
    assert_true(g_strokes.any(s => s.width == 2.0 && s.y0 == s.y3))
    for s in g_strokes {
      assert_true(@widgets.contrast_ratio(s.color, pal.bg_input) >= 4.5)
    }
    // Overview has border at x=0.5 plus changes (1.5..7.5), search (7.2), and issue (11.2).
    let marks = entries[1].1.filter(s => s.x0 > 1.0)
    assert_true(marks.any(s => (s.x0 - 3.0).abs() < 0.1 && s.dash == 0.0))
    assert_true(marks.any(s => (s.x0 - 3.0).abs() < 0.1 && s.dash > 0.0))
    assert_true(marks.any(s => s.y0 == s.y3 && s.x3 > s.x0))
    assert_true(marks.any(s => (s.x0 - 7.2).abs() < 0.1))
    assert_true(marks.any(s => (s.x0 - 11.2).abs() < 0.1))
    for s in marks {
      assert_true(@widgets.contrast_ratio(s.color, pal.bg_surface) >= 4.5)
    }
  }

  // Clicking the overview ruler jumps the caret to the clicked change and focuses the editor.
  let mut ov_id = @engine.StableId::invalid()
  for rec in guides_ax(f) {
    if rec.label == "Change overview" {
      ov_id = {
        idx: rec.packed.to_uint().reinterpret_as_int(),
        gen: (rec.packed >> 32).to_uint(),
      }
    }
  }
  assert_true(f.scene().is_valid(ov_id))
  let ov_rect = f.scene().abs_rect(ov_id).unwrap()
  let click_y = ov_rect.y + ov_rect.h * 0.72
  f.driver.push_pointer(ov_rect.x + 6.0, click_y, Down)
  f.driver.push_pointer(ov_rect.x + 6.0, click_y, Up)
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(f.focused(), field.id())
  let added_off = src.find("added_1").unwrap()
  assert_eq(ed.selection_range(), (added_off, added_off))

  // Keyboard navigation on the overview slider visits changes in order.
  ignore(f.driver.focus_id(ov_id))
  ignore(f.driver.push_key(@signal.KeyInput::key(@engine.vk_home)))
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  let keep_off = src.find("keep").unwrap()
  assert_eq(ed.selection_range(), (keep_off, keep_off))

  // Hostile LineRanges clamp safely without panicking.
  mode.set(
    LineRanges([
      { kind: Added, start_line: -50, end_line: -10, },
      { kind: Modified, start_line: 10, end_line: 2, },
      { kind: Removed, start_line: 99999, end_line: 99999, },
      { kind: Added, start_line: 1, end_line: 99999, },
    ]),
  )
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))

  let chunk = "let value_line = 1234567890\n"
  let buf = StringBuilder()
  for _ in 0..<120 {
    buf.write_string(chunk)
  }
  let long_base = buf.to_string()
  f.driver.set_frame_time(1000UL)
  assert_true(ed.buffer().set_text(long_base))
  mode.set(BaseText(long_base))
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  let field_bars = () => {
    guide_stroke_entries(f)
    .filter(e => e.0.x < 50.0)
    .get(0)
    .map_or(0, e => e.1.filter(s => s.x0 > 0.0 && s.x0 < 60.0).length())
  }
  assert_eq(field_bars(), 0)

  ignore(f.driver.focus_id(field.id()))
  assist_caret(f, ed, 0)
  ignore(f.driver.push_key(@signal.KeyInput::text("// new\n")))
  f.driver.set_frame_time(1010UL)
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_eq(field_bars(), 0)
  f.driver.set_frame_time(1160UL)
  assert_true(f.driver.frame_ext(shaper) is Staged(Accepted))
  assert_true(field_bars() >= 1)
}

///|
test "B.5 visible blanks render at the bottom of a scrolled 300-line file and across 60 visible lines of 24 leading spaces" {
  let f1 = layered_fx(w=600, h=240)
  install_guides_ext(f1)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let buf300 = StringBuilder()
  for i in 0..<300 {
    if i > 0 {
      buf300.write_char('\n')
    }
    buf300.write_string(" ".repeat(8 + i % 5))
    buf300.write_string("let row_\{i} = \{i}")
  }
  let ed1 = @widgets.CodeEditor::new(
    f1.driver,
    f1.scope,
    buf300.to_string(),
    language=MoonBit,
  )
  let assist1 = @widgets.EditorAssist::new(f1.scope, ed1)
  assist1.guides(blanks=() => All)
  let field1 = f1.ui.code_editor(
    f1.scope,
    f1.root,
    506UL,
    ed1,
    width=600,
    height=240,
    assist=assist1,
  )
  assert_true(
    f1.driver.frame_ext(shaper, viewport_w=600.0, viewport_h=240.0)
    is Staged(Accepted),
  )
  let sp1 = f1.scene().shaped_of(field1.id()).unwrap()
  let vlines1 = @engine.editable_visual_lines(ed1.text(), sp1, 14.0)
  let (last_t, last_b) = @engine.visual_line_band(vlines1, 299)
  let outer1 = f1
    .scene()
    .find_unique_by_key(@widgets.part_key(506UL, 0x434F4445UL))
  let oh = f1.scene().layout_rect(outer1).unwrap().h.to_double()
  let target_sy = (last_b.to_double() - oh + 20.0).max(0.0)
  f1.scene().set_scroll_offset_d(outer1, 0.0, target_sy)
  assert_true(
    f1.driver.frame_ext(shaper, viewport_w=600.0, viewport_h=240.0)
    is Staged(Accepted),
  )
  let (_, sy1) = f1.scene().scroll_offset_d(outer1).unwrap()
  assert_true(sy1 > 2000.0)
  let strokes1 = first_strokes(f1)
  let mut visible_bottom = 0
  for li in 0..<vlines1.length() {
    let (yt, yb) = @engine.visual_line_band(vlines1, li)
    if yt.to_double() >= sy1 && yb.to_double() <= sy1 + oh - 16.0 {
      visible_bottom += 1
      assert_true(
        strokes1.any(s => {
          s.dash > 0.0 && s.y0 >= yt.to_double() && s.y0 <= yb.to_double()
        }),
      )
    }
  }
  assert_true(visible_bottom >= 1)
  assert_true(
    strokes1.any(s => {
      s.dash > 0.0 && s.y0 >= last_t.to_double() && s.y0 <= last_b.to_double()
    }),
  )

  let f2 = layered_fx(w=640, h=1400)
  install_guides_ext(f2)
  let buf60 = StringBuilder()
  let lead24 = " ".repeat(24)
  for i in 0..<60 {
    if i > 0 {
      buf60.write_char('\n')
    }
    buf60.write_string(lead24)
    buf60.write_string("fn item_\{i}() {}")
  }
  let ed2 = @widgets.CodeEditor::new(
    f2.driver,
    f2.scope,
    buf60.to_string(),
    language=MoonBit,
  )
  let assist2 = @widgets.EditorAssist::new(f2.scope, ed2)
  assist2.guides(blanks=() => All)
  let field2 = f2.ui.code_editor(
    f2.scope,
    f2.root,
    507UL,
    ed2,
    width=640,
    height=1360,
    assist=assist2,
  )
  assert_true(
    f2.driver.frame_ext(shaper, viewport_w=640.0, viewport_h=1400.0)
    is Staged(Accepted),
  )
  let sp2 = f2.scene().shaped_of(field2.id()).unwrap()
  let vlines2 = @engine.editable_visual_lines(ed2.text(), sp2, 14.0)
  assert_eq(vlines2.length(), 60)
  let strokes2 = first_strokes(f2)
  let run_strokes2 = strokes2.filter(s => s.dash > 0.0)
  assert_eq(run_strokes2.length(), 60)
  for li in 0..<60 {
    let (yt, yb) = @engine.visual_line_band(vlines2, li)
    assert_true(
      run_strokes2.any(s => s.y0 >= yt.to_double() && s.y0 <= yb.to_double()),
    )
  }
}

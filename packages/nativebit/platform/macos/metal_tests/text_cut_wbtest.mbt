///|
/// One paragraph shaped by CoreText in a scene.
priv struct CutProbe {
  app : @macos_host.AppContext
  shaper : @macos_host.MacosTextShaper
}

///|
fn CutProbe::new() -> CutProbe raise {
  let app = @macos_host.AppContext::new()
  { app, shaper: @macos_host.MacosTextShaper::new(app), }
}

///|
fn CutProbe::label(
  self : CutProbe,
  text : String,
  w : Float,
  style : @engine.TextStyle,
) -> (@engine.Scene, @engine.StableId) {
  let scene = @engine.Scene::new()
  let sized = @engine.LayoutStyle::default()
  let root = scene.create_box(1UL, sized.with_w(Pt(300.0)).with_h(Pt(100.0)))
  let id = scene.create_text(2UL, sized.with_w(Pt(w)), text, style)
  ignore(scene.set_root_node(root))
  ignore(scene.append_child(root, id))
  scene.layout(300.0, 100.0, self.shaper)
  (scene, id)
}

///|
fn sixteen_pt(wrap~ : Bool = true) -> @engine.TextStyle {
  { ..@engine.TextStyle::default(), font_size_pt: 16.0, wrap, }
}

///|
fn near(a : Float, b : Float) -> Bool {
  (a - b).abs() < 0.5
}

///|
test "CoreText reports text hidden behind every kind of line break" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let dots = sixteen_pt().with_format(max_lines=1, ellipsis=true)
  for
    text in [
      "abc\nhidden", "abc\r\nhidden", "abc\rhidden", "abc\u{2028}hidden", "abc\nhidden\n",
      "abc\r\nhidden\r\n",
    ] {
    let (scene, id) = probe.label(text, 70.0, dots)
    let sp = scene.shaped_of(id).unwrap()
    assert_true(scene.is_text_truncated(id))
    assert_eq(sp.lines.map(l => (l.utf16_start, l.utf16_len)), [(0, 3)])
    assert_true(near(sp.width_pt, 39.2))
    let rects = scene.text_range_rects(probe.shaper, id, 0, text.length())
    assert_eq(rects.length(), 1)
    assert_true(near(rects[0].x, 0.0) && near(rects[0].w, sp.width_pt))
    assert_eq(scene.text_position_at(probe.shaper, id, 100.0, 80.0), Some(3))
  }
  for text in ["abc", "abc\n", "abc\r\n", ""] {
    let (scene, id) = probe.label(text, 70.0, dots)
    assert_false(scene.is_text_truncated(id))
  }
}

///|
test "CoreText puts the dots at the reading end of a right-to-left line" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let text = "\u{5D0}\u{5D1}\u{5D2}\u{5D3}\u{5D4} abcde xyz"
  let dots = sixteen_pt().with_format(max_lines=1, ellipsis=true)
  let (scene, id) = probe.label(text, 70.0, dots)
  let end = scene.shaped_of(id).unwrap().lines[0].utf16_len
  assert_true(end > 5 && end < text.length())
  let rects = (a : Int32, b : Int32) => {
    scene.text_range_rects(probe.shaper, id, a, b)
  }
  let width = scene.shaped_of(id).unwrap().width_pt
  let all = rects(0, end)
  assert_eq(all.length(), 1)
  assert_true(near(all[0].x, 0.0) && near(all[0].w, width))
  // The first letter is at the right edge, the last shown one next to the dots on the left.
  let first = rects(0, 1)[0]
  assert_true(near(first.x + first.w, width))
  assert_true(near(rects(end - 1, end)[0].x, 0.0))
  // Digits have no direction of their own: the hidden letters still decide.
  let (scene, id) = probe.label(
    "1234567890 \u{5D0}\u{5D1}\u{5D2}",
    70.0,
    sixteen_pt(wrap=false).with_format(ellipsis=true),
  )
  let sp = scene.shaped_of(id).unwrap()
  assert_true(sp.lines[0].utf16_len < 10)
  let first = scene.text_range_rects(probe.shaper, id, 0, 1)[0]
  assert_true(first.x > 6.0)
}

///|
test "CoreText fits the dots in the font of the character they follow" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let style = sixteen_pt(wrap=false)
    .with_format(ellipsis=true)
    .with_runs([@engine.TextRun::new(8, 9, scale=4.0)])
  let (scene, id) = probe.label("aaaaaaaaibb", 86.0, style)
  let sp = scene.shaped_of(id).unwrap()
  assert_eq(sp.lines[0].utf16_len, 8)
  assert_true(near(sp.width_pt, 80.7))
}

///|
test "CoreText leaves out dots that do not fit and keeps one character" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let lines = (style : @engine.TextStyle, w : Float) => {
    let (scene, id) = probe.label("abc def", w, style)
    let sp = scene.shaped_of(id).unwrap()
    (scene.is_text_truncated(id), sp.lines.map(l => l.utf16_len), sp.width_pt)
  }
  let one_line = sixteen_pt().with_format(max_lines=1)
  for
    style in [
      one_line,
      one_line.with_format(ellipsis=true),
      sixteen_pt(wrap=false).with_format(ellipsis=true),
    ] {
    let (cut, units, w) = lines(style, 0.0)
    assert_true(cut)
    assert_eq(units, [1])
    assert_true(near(w, 9.0))
  }
  assert_eq(lines(sixteen_pt(), 0.0).1.length(), 6)
}

///|
test "a CoreText selection covers its characters in mixed text" {
  let probe = CutProbe::new()
  defer probe.app.destroy()
  let text = "ab \u{5D0}\u{5D1}\u{5D2}\u{5D3}\ncd"
  let (scene, id) = probe.label(text, 200.0, sixteen_pt())
  ignore(scene.set_control_flags(id, @engine.ctrl_editable_text))
  scene.layout(300.0, 100.0, probe.shaper)
  let edit = @engine.TextEditState::new(text~)
  let selected = (a : Int32, b : Int32) => {
    let edit = { ..edit, anchor: a, focus: b, }
    ignore(
      scene.apply_text_edit_overlay(
        id,
        edit,
        @engine.TextOverlayStyle::default(),
        true,
        false,
        300.0,
        100.0,
        probe.shaper,
      ),
    )
    let clear = @nb.Color::transparent()
    let packet = @engine.decode_packet(scene.encode(300.0, 100.0, 1.0, clear))
    packet.quads
    .filter(q => q.fill == @engine.TextOverlayStyle::default().selection_bg)
    .map(q => (q.x, q.x + q.w))
  }
  let hebrew = selected(3, 7)
  assert_eq(hebrew.length(), 1)
  let first = selected(3, 4)
  assert_eq(first.length(), 1)
  assert_true((first[0].1 - hebrew[0].1).abs() < 1.5)
  assert_true(first[0].0 > hebrew[0].0 + 10.0)
  let across = selected(1, 5)
  assert_eq(across.length(), 2)
  assert_true(across[0].1 < across[1].0)
}

///|
test "paragraph base survives shape reuse but changes on inherited direction" {
  for text in ["File 42 שלום", "File 42 مرحبا"] {
    let scene = Scene::new()
    let root = scene.create_box(1UL, cull_fixed(260, 170))
    assert_true(scene.set_root_node(root))
    let f = WritingFlow::new(scene)
    let host = DeterministicMetricsShaper::new()
    let port = f.port(host)
    for
      i, style in [
        TextStyle::default(),
        TextStyle::default().with_format(weight=Bold),
      ] {
      let id = scene.create_text(
        i.to_uint64() + 2UL,
        cull_fixed(250, 40),
        text,
        style,
      )
      assert_true(scene.append_child(root, id))
      let mut old = 0U
      for dir in [WritingDirection::Ltr, Rtl, Ltr] {
        f.set(None, Some(dir))
        scene.layout(260, 170, port)
        let shape = scene.shaped[id.idx].unwrap()
        let sid = shape.shape_id
        assert_not_eq(sid, old)
        old = sid
        let latin = port.line_spans(SpanQuery::new(sid, 0, 0, 1))[0]
        let other = port.line_spans(SpanQuery::new(sid, 0, 8, 9))[0]
        assert_eq(latin.0 > other.0, dir is Rtl)
        assert_eq(port.caret_x_for_utf16(sid, 0, 1), Some(latin.1))
        assert_eq(port.caret_x_for_utf16(sid, 0, 9), Some(other.0))
        assert_eq(port.utf16_for_x(sid, 0, other.0), Some(9))
        assert_true(
          port.caret_x_for_utf16(sid, 0, 5).unwrap() <
          port.caret_x_for_utf16(sid, 0, 6).unwrap(),
        )
        scene.layout(260, 170, port)
        assert_eq(scene.shaped[id.idx].unwrap().shape_id, sid)
      }
    }
  }
}

///|
test "the packed paragraph direction leaves family, wrap and automatic defaults alone" {
  let style = TextStyle::default()
  assert_eq(StyledText::new("File", style, 90).packed()[0], 0U)
  for (dir, flags) in [(WritingDirection::Rtl, 256U), (Ltr, 128U)] {
    let req = StyledText::new(
      "File 42 שלום\nFile 42 مرحبا",
      style,
      180,
      direction=dir,
    )
    assert_eq(req.packed()[0], flags)
    let host = DeterministicMetricsShaper::new()
    let sp = TextLayoutPort::shape_styled(host, req)
    for li, ln in sp.lines {
      let a = host
        .caret_x_for_utf16(sp.shape_id, li, ln.utf16_start + 1)
        .unwrap()
      let b = host
        .caret_x_for_utf16(sp.shape_id, li, ln.utf16_start + 9)
        .unwrap()
      assert_eq(a > b, dir is Rtl)
    }
    let box = StyledText::new("\u{FFFC}File", style, 150, direction=dir, runs=[
      TextRun::inline_box(0, 20, 10, 4),
    ])
    assert_eq(box.text[0].to_int() == 0x5D0, dir is Rtl)
  }
}

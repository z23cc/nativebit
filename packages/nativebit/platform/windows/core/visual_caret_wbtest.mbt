///|
#cfg(platform="windows")
test "DirectWrite range edges are the stops visited by both arrows" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let shaper = WinTextShaper::new(app)
  for text in ["File 42 שלום", "File 42 مرحبا"] {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let root = d.mount_root(1UL).unwrap()
    let sc = root.scope()
    defer sc.dispose()
    d.bind_direction(sc, () => Ltr)
    let b = @signal.TextBuffer::new(sc, initial=text)
    let f = d
      .mount_text_field(
        sc,
        root,
        2UL,
        b,
        layout=@engine.LayoutStyle::default().with_w(Pt(320)).with_h(Pt(60)),
      )
      .unwrap()
    d.frame(shaper) |> ignore
    assert_true(d.focus_id(f.id()))
    let key = (sel : UInt32) => {
      d.push_key(@signal.KeyInput::selector(sel)) |> ignore
      d.frame(shaper) |> ignore
    }
    key(@engine.sel_move_to_beginning_of_line)
    for i in 0..<text.length() {
      let logical = if i < 8 { i } else { text.length() - 1 - (i - 8) }
      let span = d
        .scene()
        .text_range_rects(shaper, f.id(), logical, logical + 1)[0]
      key(@engine.sel_move_right)
      let (offset, caret) = d.ime_caret_rect().unwrap()
      assert_eq(offset, if i < 8 { logical + 1 } else { logical })
      assert_true((caret.x - (span.x + span.w)).abs() < 0.15)
    }
    assert_eq(b.state().focus, 8)
    assert_true(b.state().affinity is Downstream)
    for i in 0..<text.length() {
      let logical = if i < text.length() - 8 {
        8 + i
      } else {
        text.length() - 1 - i
      }
      let span = d
        .scene()
        .text_range_rects(shaper, f.id(), logical, logical + 1)[0]
      key(@engine.sel_move_left)
      assert_true((d.ime_caret_rect().unwrap().1.x - span.x).abs() < 0.15)
    }
    assert_eq(b.state().focus, 0)
  }
}

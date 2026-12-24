///|
test "field arrows walk a mixed line in both directions" {
  let shaper = @engine.DeterministicMetricsShaper::new()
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

///|
test "arrows, words, Home/End and pointer keep both sides of a mixed field" {
  for multi in [false, true] {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let root = d.mount_root(1UL).unwrap()
    let sc = root.scope()
    defer sc.dispose()
    let dir = sc.signal(@engine.WritingDirection::Ltr)
    d.bind_direction(sc, () => dir.get())
    let text = if multi {
      "File 42 שלום\nFile 42 مرحبا"
    } else {
      "File 42 שלום"
    }
    let b = @signal.TextBuffer::new(sc, initial=text, multiline=multi)
    let f = d
      .mount_text_field(
        sc,
        root,
        2UL,
        b,
        layout=@engine.LayoutStyle::default().with_w(Pt(320)).with_h(Pt(80)),
      )
      .unwrap()
    let port = @engine.DeterministicMetricsShaper::new()
    let frame = () => d.frame(port) |> ignore
    frame()
    assert_true(d.focus_id(f.id()))
    let key = (sel : UInt32) => {
      d.push_key(@signal.KeyInput::selector(sel)) |> ignore
      frame()
    }
    if multi {
      key(@engine.sel_move_up)
    }
    key(@engine.sel_move_to_beginning_of_line)
    assert_eq(b.state().focus, 0)
    let latin = d.text_range_rects(f, 7, 8)[0]
    let other = d.text_range_rects(f, 8, 9)[0]
    let y = latin.y + latin.h / 2
    let press = (x : Float) => {
      d.push_pointer(x, y, Down)
      d.push_pointer(x, y, Up)
      frame()
    }
    press(latin.x + latin.w * 0.8)
    assert_eq(b.state().focus, 8)
    assert_true(b.state().affinity is Upstream)
    assert_eq(d.ime_caret_rect().unwrap().1.x, latin.x + latin.w)
    press(other.x + other.w * 0.8)
    assert_eq(b.state().focus, 8)
    assert_true(b.state().affinity is Downstream)
    assert_eq(d.ime_caret_rect().unwrap().1.x, other.x + other.w)
    key(@engine.sel_move_word_left)
    assert_eq(b.state().focus, 12)
    key(@engine.sel_move_word_right)
    assert_eq(b.state().focus, 8)
    key(@engine.sel_move_left_and_modify_selection)
    assert_eq(b.selection(), (8, 9))
    assert_eq(b.selected_text(), "ש")
    let start = d.text_range_rects(f, 5, 6)[0]
    d.push_pointer(start.x + start.w * 0.2, y, Down)
    d.push_pointer(other.x + other.w * 0.2, y, Move)
    d.push_pointer(other.x + other.w * 0.2, y, Up)
    frame()
    assert_eq(b.selected_text(), "42 ש")
    assert_eq(d.text_range_rects(f, 5, 9).length(), 2)
    if multi {
      key(@engine.sel_move_down)
      assert_true(b.state().focus >= 13)
      key(@engine.sel_move_up)
      assert_eq(b.state().focus, 9)
    }
    dir.set(Rtl)
    frame()
    key(@engine.sel_move_to_beginning_of_line)
    assert_eq(b.state().focus, 7)
    key(@engine.sel_move_to_end_of_line)
    assert_eq(b.state().focus, 12)
    key(@engine.sel_move_right)
    assert_eq(b.state().focus, 11)
  }
}

///|
test "Ctrl Shift arrows select and shrink words with and without visual navigation" {
  for visual in [false, true] {
    let d = @signal.SceneDriver::new(@signal.Graph::new())
    let root = d.mount_root(1UL).unwrap()
    let sc = root.scope()
    defer sc.dispose()
    if visual {
      d.bind_direction(sc, () => Ltr)
    }
    let b = @signal.TextBuffer::new(sc, initial="one two")
    let f = d
      .mount_text_field(
        sc,
        root,
        2UL,
        b,
        layout=@engine.LayoutStyle::default().with_w(Pt(320)).with_h(Pt(60)),
      )
      .unwrap()
    let port = @engine.DeterministicMetricsShaper::new()
    d.frame(port) |> ignore
    assert_true(d.focus_id(f.id()))
    let key = (sel : UInt32) => {
      d.push_key(
        @signal.KeyInput::selector(
          sel,
          mods=@engine.mod_shift | @engine.mod_ctrl,
        ),
      )
      |> ignore
      d.frame(port) |> ignore
    }
    key(@engine.sel_move_word_left)
    assert_eq(b.state().anchor, 7)
    assert_eq(b.state().focus, 4)
    key(@engine.sel_move_word_right)
    assert_eq(b.state().anchor, 7)
    assert_eq(b.state().focus, 7)
  }
}

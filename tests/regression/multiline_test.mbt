///|
test "multiline selectors follow rendered lines after mixed CRLF, LF and CR input" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=48.0,
    viewport_h=200.0,
  )
  let layout = @engine.LayoutStyle::default().with_w(Pt(48.0)).with_h(Pt(200.0))
  let root = driver.mount_root(1UL, layout~).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope(), multiline=true)
  ignore(
    driver.mount_text_field(root.scope(), root, 2UL, buffer, layout~).unwrap(),
  )

  let shaper = @engine.DeterministicMetricsShaper::new()
  ignore(driver.frame(shaper))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  ignore(driver.frame(shaper))

  let text = "first\r\nsecond\nthird\rlast\n"
  assert_eq(driver.push_key(@signal.KeyInput::text(text)), L1)
  ignore(driver.frame(shaper))
  assert_eq(buffer.text(), text)
  assert_eq(buffer.selection(), (25, 25))
  for
    (sel, anchor, focus) in [
      (@engine.sel_move_up, 19, 19),
      (@engine.sel_move_up, 14, 14),
      (@engine.sel_move_down, 19, 19),
      (@engine.sel_move_to_beginning_of_line, 19, 19),
      (@engine.sel_move_to_end_of_line_and_modify_selection, 19, 24),
      (@engine.sel_move_up_and_modify_selection, 19, 19),
      (@engine.sel_move_down, 24, 24),
      (@engine.sel_move_to_end_of_line, 24, 24),
    ] {
    assert_eq(driver.push_key(@signal.KeyInput::selector(sel)), L1)
    ignore(driver.frame(shaper))
    assert_eq(buffer.text(), text)
    assert_eq(buffer.selection(), (anchor, focus), msg="selector \{sel}")
  }
  assert_eq(
    driver.push_key(
      @signal.KeyInput::selector(@engine.sel_delete_to_beginning_of_line),
    ),
    L1,
  )
  ignore(driver.frame(shaper))
  assert_eq(buffer.text(), "first\r\nsecond\nthird\n")
  assert_eq(buffer.selection(), (19, 19))

  for
    (selector, expected, focus) in [
      (@engine.sel_delete_to_beginning_of_line, "abcdefghijklmno", 15),
      (@engine.sel_move_up, "abcdefghijklmnopx", 12),
    ] {
    ignore(buffer.set_text("abcdefghijklmnop"))
    ignore(driver.frame(shaper))
    assert_eq(driver.push_key(@signal.KeyInput::text("x")), L1)
    assert_eq(driver.push_key(@signal.KeyInput::selector(selector)), L1)
    assert_eq(buffer.text(), expected)
    assert_eq(buffer.selection(), (focus, focus))
  }
}

///|
test "single-line controlled source retains LF, tab and control characters" {
  let value = "one\ntwo\t\u{0001}"
  let buffer = @signal.TextBuffer::new(
    @signal.Scope::root(@signal.Graph::new()),
    initial=value,
  )
  assert_eq(buffer.state(), @engine.TextEditState::new(text=value))
  assert_false(buffer.is_dirty())
}

///|
#derive(Eq)
enum LineEditTiming {
  Framed
  Batched
  Retried
}

///|
fn assert_line_edit_geometry(
  width : @engine.Dim,
  pad : Float,
  border : Float,
  multiline : Bool,
  seed : String,
  insert : String,
  selector : UInt32,
  expected_text : String,
  expected_focus : Int32,
  initial_width? : @engine.Dim,
  sibling_width? : Float,
  grow~ : Float = 0.0,
) -> Unit raise {
  let root_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
    direction: Row,
  }
  let field_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default()
    .with_w(initial_width.unwrap_or(width))
    .with_h(Pt(100.0)),
    pad_l: pad,
    pad_r: pad,
    border_width: border,
    flex_grow: grow,
  }
  let text_style : @engine.TextStyle = {
    ..@engine.TextStyle::default(),
    wrap: multiline,
  }
  let mut reference = None
  for timing in [Framed, Batched, Retried] {
    let signal = @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=200.0,
      viewport_h=200.0,
    )
    let root = signal.mount_root(1UL, layout=root_layout).unwrap()
    let buffer = @signal.TextBuffer::new(root.scope(), initial=seed, multiline~)
    let field = signal
      .mount_text_field(
        root.scope(),
        root,
        2UL,
        buffer,
        layout=field_layout,
        style=text_style,
      )
      .unwrap()
    if sibling_width is Some(w) {
      let side = @signal.NodeHandle::text(
        root.scope(),
        signal.scene(),
        3UL,
        "side",
        layout={
          ..@engine.LayoutStyle::default().with_w(Pt(w)),
          flex_shrink: 0.0,
        },
      )
      assert_true(root.append(side))
    }
    let shaper = @engine.DeterministicMetricsShaper::new()
    ignore(signal.frame(shaper))
    assert_eq(signal.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    ignore(signal.frame(shaper))
    if initial_width is Some(_) {
      let old_shape = signal.scene().shaped_of(field.id()).unwrap().shape_id
      assert_true(field.write_layout(field_layout.with_w(width)))
      ignore(signal.frame(shaper))
      if sibling_width is None {
        assert_eq(
          signal.scene().shaped_of(field.id()).unwrap().shape_id,
          old_shape,
        )
      }
    }
    let write = @signal.KeyInput::text(insert)
    let route = @signal.KeyInput::selector(selector)
    match timing {
      Framed => {
        assert_eq(signal.push_key(write), L1)
        ignore(signal.frame(shaper))
        assert_eq(signal.push_key(route), L1)
      }
      Batched => {
        assert_eq(signal.push_key(write), L1)
        assert_eq(signal.push_key(route), L1)
      }
      Retried => {
        signal.scene().mark_dirty(@engine.dirty_paint)
        let accepted_caret = signal.ime_caret_rect()
        let mut layout_before = 0
        let mut unchanged = false
        let keys = []
        assert_true(
          signal.frame(shaper, submit=packet => {
            layout_before = signal.layout_runs()
            keys.push(signal.push_key(write))
            keys.push(signal.push_key(route))
            unchanged = buffer.text() == seed &&
              signal.layout_runs() == layout_before &&
              signal.staged_packet() == Some(packet)
            Retry
          })
          is Staged(Retry),
        )
        assert_eq(keys, [Queued, Queued])
        assert_true(unchanged)
        assert_eq(signal.layout_runs(), layout_before + 1)
        assert_true(signal.staged_packet() is None)
        assert_eq(signal.ime_caret_rect(), accepted_caret)
      }
    }
    let edit = buffer.state()
    assert_eq(edit.text, expected_text)
    assert_eq((edit.anchor, edit.focus), (expected_focus, expected_focus))
    assert_true(signal.frame(shaper) is Staged(Accepted))
    assert_eq(signal.ime_caret_rect().unwrap().0, expected_focus)
    assert_eq(signal.scene().text_of(field.id()).unwrap().0, expected_text)
    let caret_color = @engine.TextOverlayStyle::default().caret_color
    let caret = @engine.decode_packet(signal.staged_packet().unwrap()).quads.filter(q => {
        q.fill == caret_color
      },
    )
    assert_eq(caret.length(), 1)
    let rendered = (edit, caret)
    match reference {
      None => reference = Some(rendered)
      Some(framed) => assert_eq(rendered, framed)
    }
  }
}

///|
test "padded bordered editor uses its inner wrap width across batches and Retry" {
  assert_line_edit_geometry(
    Pt(48.0),
    6.0,
    2.0,
    true,
    "abcdefghijklmnopqrstuvwx",
    "y",
    @engine.sel_delete_to_beginning_of_line,
    "abcdefghijklmnopqrstuvwx",
    24,
  )
}

///|
test "content-sized editor keeps its parent wrap constraint across batches and Retry" {
  assert_line_edit_geometry(
    Auto,
    0.0,
    0.0,
    true,
    "abc",
    "defghijkl",
    @engine.sel_delete_to_beginning_of_line,
    "",
    0,
  )
}

///|
test "single-line editor honors an existing LF across batches and Retry" {
  assert_line_edit_geometry(
    Pt(180.0),
    0.0,
    0.0,
    false,
    "line1\nline2",
    "!",
    @engine.sel_delete_to_beginning_of_line,
    "line1\n",
    6,
  )
  assert_line_edit_geometry(
    Pt(180.0),
    0.0,
    0.0,
    false,
    "line1\nline2",
    "!",
    @engine.sel_move_to_beginning_of_line,
    "line1\nline2!",
    6,
  )
  assert_line_edit_geometry(
    Pt(180.0),
    0.0,
    0.0,
    false,
    "line1\nline2",
    "!",
    @engine.sel_move_up,
    "line1\nline2!",
    5,
  )
}

///|
test "resized editor refreshes reused shape constraints across batches and Retry" {
  assert_line_edit_geometry(
    Pt(40.0),
    0.0,
    0.0,
    true,
    "abc",
    "defghijkl",
    @engine.sel_delete_to_beginning_of_line,
    "abcdefgh",
    8,
    initial_width=Pt(200.0),
  )
}

///|
test "row editor wraps against its fixed-width sibling across batches and Retry" {
  for grow in [(0.0 : Float), 1.0] {
    assert_line_edit_geometry(
      Auto,
      0.0,
      0.0,
      true,
      "ab",
      "cdefghijklmnopqrstuvwxyz0123456789",
      @engine.sel_delete_to_beginning_of_line,
      "abcdefghijklmnopqrstuvwxyz0123456",
      33,
      sibling_width=100.0,
      grow~,
    )
  }
}

///|
test "resizing a row field respects final shrink and grow across batches and Retry" {
  for (width, grow) in [((120.0 : Float), (0.0 : Float)), (40.0, 1.0)] {
    assert_line_edit_geometry(
      Pt(width),
      0.0,
      0.0,
      true,
      "ab",
      "cdefghijklmnopqrstuvwxyz0123456789",
      @engine.sel_delete_to_beginning_of_line,
      "abcdefghijklmnopqrstuvwxyz0123456",
      33,
      initial_width=Pt(200.0),
      sibling_width=100.0,
      grow~,
    )
  }
}

///|
test "a line selector on current geometry does not run layout or flush the graph" {
  let signal = @signal.SceneDriver::new(@signal.Graph::new())
  let root = signal.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope(), initial="abc")
  ignore(signal.mount_text_field(root.scope(), root, 2UL, buffer).unwrap())
  let shaper = @engine.DeterministicMetricsShaper::new()
  ignore(signal.frame(shaper))
  assert_eq(signal.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  ignore(signal.frame(shaper))
  let signal_layouts = signal.layout_runs()
  let flushes = signal.graph().flushes()
  let selector = @engine.sel_move_to_beginning_of_line
  assert_eq(signal.push_key(@signal.KeyInput::selector(selector)), L1)
  assert_eq(buffer.selection(), (0, 0))
  assert_eq(signal.layout_runs(), signal_layouts)
  assert_eq(signal.graph().flushes(), flushes)
}

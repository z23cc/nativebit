///|
test "multiline seed reload paste commit and Enter share the newline policy" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(
    scope,
    multiline=true,
    initial="one\ntwo\t\u{7F}",
  )
  ignore(driver.mount_text_field(scope, root, 2UL, buffer).unwrap())
  assert_eq(buffer.text(), "one\ntwo\t\u{7F}")
  assert_false(buffer.is_dirty())
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)

  assert_true(driver.reload_text(buffer, "a\rb\r\nc\nd\u{0001}"))
  assert_eq(buffer.text(), "a\rb\r\nc\nd\u{0001}")
  assert_false(buffer.is_dirty())
  assert_true(driver.push_paste("\np\tq"))
  assert_eq(buffer.text(), "a\rb\r\nc\nd\u{0001}\npq")

  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("draft", session~))
  assert_true(driver.push_ime_commit("\ni\r\nm", session~))
  assert_eq(buffer.text(), "a\rb\r\nc\nd\u{0001}\npq\ni\r\nm")
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_newline)),
    L1,
  )
  assert_true(driver.push_key(@signal.KeyInput::text("!")) is L1)
  assert_eq(buffer.text(), "a\rb\r\nc\nd\u{0001}\npq\ni\r\nm\n!")

  let single = @signal.TextBuffer::new(scope, initial="one\ntwo")
  assert_eq(single.text(), "one\ntwo")
  assert_true(single.set_text("one\r\ntwo\n"))
  assert_eq(single.text(), "one\r\ntwo\n")
  assert_false(single.apply_selector(@engine.sel_insert_newline))
  assert_true(single.insert_text("\n!"))
  assert_eq(single.text(), "one\r\ntwo\n !")
}

///|
test "multiline Enter paste and IME commit honor one UTF-16 replacement budget" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let filter = { ..@signal.InputFilterSpec::default(), max_utf16_len: 5, }
  let buffer = @signal.TextBuffer::new(
    scope,
    multiline=true,
    initial="a😀b",
    filter~,
  )
  ignore(driver.mount_text_field(scope, root, 2UL, buffer).unwrap())
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  let enter = @signal.KeyInput::selector(@engine.sel_insert_newline)
  assert_eq(driver.push_key(enter), L1)
  assert_eq(buffer.text(), "a😀b\n")
  assert_eq(driver.push_key(enter), L1)
  assert_eq(buffer.text(), "a😀b\n")
  assert_eq(buffer.rejected(), 1)

  assert_true(buffer.select_all())
  assert_true(driver.push_paste("😀\na😀"))
  assert_eq(buffer.text(), "😀\na")
  assert_eq(buffer.rejected(), 2)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("very long composing string", session~))
  assert_true(driver.push_ime_commit("\n😃", session~))
  assert_eq(buffer.text(), "😀\na\n")
  assert_eq(buffer.rejected(), 3)
  assert_false(buffer.is_composing())
  assert_true(driver.reload_text(buffer, "z\n😀a😀"))
  assert_eq(buffer.text(), "z\n😀a😀")
  assert_eq(buffer.rejected(), 3)
}

///|
fn multiline_line_case(
  selector : UInt32,
  shaped : Bool,
) -> @engine.TextEditState raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(
    scope,
    multiline=true,
    initial="first\nsecond\nthird",
  )
  for _ in 0..<10 {
    assert_true(buffer.apply_selector(@engine.sel_move_left))
  }
  assert_eq(buffer.state().focus, 8)
  if shaped {
    let field = driver
      .mount_text_field(
        scope,
        root,
        2UL,
        buffer,
        layout=@engine.LayoutStyle::default().with_w(Pt(140.0)).with_h(Pt(80.0)),
      )
      .unwrap()
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_true(driver.frame(shaper) is Staged(_))
    assert_true(
      driver.scene().shaped_of(field.id()) is Some(shape) &&
      shape.lines.length() == 3,
    )
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    assert_eq(driver.push_key(@signal.KeyInput::selector(selector)), L1)
  } else {
    assert_true(buffer.apply_selector(selector))
  }
  buffer.state()
}

///|
test "multiline vertical movement line boundaries selection and deletion use the current line" {
  for shaped in [false, true] {
    for
      item in [
        (@engine.sel_move_up, 2, 2),
        (@engine.sel_move_down, 15, 15),
        (@engine.sel_move_to_beginning_of_line, 6, 6),
        (@engine.sel_move_to_end_of_line, 12, 12),
        (@engine.sel_move_up_and_modify_selection, 8, 2),
        (@engine.sel_move_down_and_modify_selection, 8, 15),
        (@engine.sel_move_to_beginning_of_line_and_modify_selection, 8, 6),
        (@engine.sel_move_to_end_of_line_and_modify_selection, 8, 12),
      ] {
      let (sel, anchor, focus) = item
      let state = multiline_line_case(sel, shaped)
      assert_eq(
        (state.anchor, state.focus),
        (anchor, focus),
        msg="selector \{sel}, shaped=\{shaped}",
      )
      assert_eq(state.text, "first\nsecond\nthird")
    }
    let deleted = multiline_line_case(
      @engine.sel_delete_to_beginning_of_line, shaped,
    )
    assert_eq(deleted.text, "first\ncond\nthird")
    assert_eq((deleted.anchor, deleted.focus), (6, 6))
  }
}

///|
test "multiline uses visual soft wraps but discards shapes for an earlier draft" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(
    root.scope(),
    multiline=true,
    initial="abcdefghijkl",
  )
  let field = driver
    .mount_text_field(
      root.scope(),
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(32.0)).with_h(Pt(100.0)),
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let shape = driver.scene().shaped_of(field.id()).unwrap()
  let last_start = shape.lines[shape.lines.length() - 1].utf16_start
  assert_true(last_start > 0)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(
    driver.push_key(
      @signal.KeyInput::selector(@engine.sel_move_to_beginning_of_line),
    ),
    L1,
  )
  assert_eq(buffer.state().focus, last_start)

  assert_true(driver.reload_text(buffer, "first\nsecond"))
  assert_eq(driver.scene().text_of(field.id()).unwrap().0, "abcdefghijkl")
  // The graph can publish new text before layout has replaced the old shape.
  ignore(driver.graph().flush())
  assert_eq(driver.scene().text_of(field.id()).unwrap().0, "first\nsecond")
  assert_true(driver.scene().needs_layout())
  assert_eq(
    driver.push_key(
      @signal.KeyInput::selector(@engine.sel_delete_to_beginning_of_line),
    ),
    L1,
  )
  assert_eq(buffer.text(), "first\nsec")
}

///|
test "multiline hard-line fallback keeps CR in the segment and LF separates lines" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let text = "one\rtwo\r\nthree\n"
  let buffer = @signal.TextBuffer::new(scope, multiline=true, initial=text)
  assert_true(buffer.apply_selector(@engine.sel_move_up))
  assert_eq(buffer.state().focus, 9)
  assert_true(buffer.apply_selector(@engine.sel_move_up))
  assert_eq(buffer.state().focus, 0)
  assert_true(buffer.apply_selector(@engine.sel_move_to_end_of_line))
  assert_eq(buffer.state().focus, 8)
  assert_eq(buffer.text(), text)
}

///|
test "programmatic multiline values stay intact and user edits cannot grow over-budget values" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope(), multiline=true)
  let original = "x".repeat(1500) + "\nTAIL\t\u{0001}"
  assert_true(driver.reload_text(buffer, original))
  assert_eq(buffer.text(), original)
  assert_false(buffer.is_dirty())
  assert_false(buffer.insert_text("!"))
  assert_eq(buffer.text(), original)
  assert_true(buffer.apply_selector(@engine.sel_delete_backward))
  assert_eq(buffer.text(), "x".repeat(1500) + "\nTAIL\t")
  assert_true(buffer.is_dirty())

  assert_true(buffer.apply_selector(@engine.sel_move_left_and_modify_selection))
  assert_true(buffer.apply_selector(@engine.sel_move_left_and_modify_selection))
  assert_true(buffer.insert_text("xyz"))
  assert_eq(buffer.text(), "x".repeat(1500) + "\nTAIxy")
  assert_true(buffer.set_text(original))
  assert_eq(buffer.text(), original)
  assert_false(buffer.is_dirty())
}

///|
test "AX SetValue filters user edits without changing programmatic input rules" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let filter = { ..@signal.InputFilterSpec::default(), max_utf16_len: 5, }
  let buffer = @signal.TextBuffer::new(
    root.scope(),
    multiline=true,
    initial="old",
    filter~,
  )
  ignore(driver.mount_text_field(root.scope(), root, 2UL, buffer).unwrap())
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )

  driver.encode_ax_packet_v5(1U) |> ignore
  assert_true(driver.push_ax_action(3, 2UL, value="a\t\u{0001}b\n😀x"))
  assert_eq(buffer.text(), "ab\n😀")
  assert_true(buffer.is_dirty())
  ignore(driver.push_ax_action(3, 2UL, value="\t\u{0002}"))
  assert_eq(buffer.text(), "ab\n😀")
  assert_true(driver.push_ax_action(3, 2UL, value=""))
  assert_eq(buffer.text(), "")
}

///|
fn edit_then_delete_wrapped_line(retry : Bool) -> String raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new(), viewport_w=32.0)
  let layout = @engine.LayoutStyle::default().with_w(Pt(32.0)).with_h(Pt(100.0))
  let root = driver.mount_root(1UL, layout~).unwrap()
  let buffer = @signal.TextBuffer::new(
    root.scope(),
    multiline=true,
    initial="abcdefghijkl",
  )
  ignore(
    driver.mount_text_field(root.scope(), root, 2UL, buffer, layout~).unwrap(),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(driver.frame(shaper) is Staged(_))
  let write = @signal.KeyInput::text("x")
  let delete = @signal.KeyInput::selector(
    @engine.sel_delete_to_beginning_of_line,
  )
  if retry {
    driver.scene().mark_dirty(@engine.dirty_paint)
    assert_true(
      driver.begin_frame(32.0, 600.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
      is Staged(_),
    )
    driver.on_submit_result(Retry)
    assert_eq(driver.push_key(write), Queued)
    assert_eq(driver.push_key(delete), Queued)
    assert_eq(buffer.text(), "abcdefghijkl")
    driver.on_submit_result(Accepted)
  } else {
    assert_eq(driver.push_key(write), L1)
    assert_eq(driver.push_key(delete), L1)
  }
  buffer.text()
}

///|
test "multiline batch edits delete only the current soft-wrapped line" {
  assert_eq(edit_then_delete_wrapped_line(false), "abcdefghijkl")
}

///|
test "multiline Retry replays editing and line deletion with fresh wrapping" {
  assert_eq(edit_then_delete_wrapped_line(true), "abcdefghijkl")
}

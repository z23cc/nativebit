///|
test "inserting before a joining suffix leaves directional deletion at the insertion gap" {
  let scope = Scope::root(Graph::new())
  for (a, b) in [("e", "́"), ("🇫", "🇷")] {
    for
      sel in [
        @engine.sel_delete_backward, @engine.sel_delete_forward, @engine.sel_move_right_and_modify_selection,
      ] {
      let buf = TextBuffer::new(scope, initial=b + "z")
      buf.apply_pointer_caret(0, Downstream) |> ignore
      buf.insert_text(a) |> ignore
      buf.apply_selector(sel) |> ignore
      if sel == @engine.sel_move_right_and_modify_selection {
        assert_eq(buf.selected_text(), a + b)
      } else {
        assert_eq(
          buf.text(),
          (if sel == @engine.sel_delete_backward { b } else { a }) + "z",
        )
      }
    }
  }
}

///|
test "unshaped end of line stops before CRLF" {
  let b = TextBuffer::new(
    Scope::root(Graph::new()),
    initial="one\r\ntwo",
    multiline=true,
  )
  b.apply_pointer_caret(0, Downstream) |> ignore
  b.apply_unshaped_selector(@engine.sel_move_to_end_of_line) |> ignore
  assert_eq(b.state.focus, 3)
}

///|
test "word motion deletion and AX agree on the class of decomposed letters" {
  for text in ["café" + "s", "a\u{200d}b", "a\u{fe0f}b"] {
    assert_eq(@engine.next_word_boundary(text, 0), text.length())
    assert_eq(@engine.prev_word_boundary(text, text.length()), 0)
    let b = TextBuffer::new(Scope::root(Graph::new()), initial=text)
    b.apply_selector(@engine.sel_delete_word_backward) |> ignore
    assert_eq(b.text(), "")
  }
  assert_eq(ax_breaks("cafés á.", None).0[5], b'\x01')
  assert_eq(ax_breaks("cafés á.", None).0[9], b'\x03')
}

///|
test "plain and code buffers never step or cut inside a cluster" {
  let root = SceneDriver::new(Graph::new(), viewport_w=200.0, viewport_h=80.0)
    .mount_root(1UL)
    .unwrap()
  for multiline in [false, true] {
    for c in ["é", "👨‍👩‍👧‍👦", "🇫🇷"] {
      let b = TextBuffer::new(root.scope(), initial="x" + c + "z", multiline~)
      b.apply_pointer_caret(2, Downstream) |> ignore
      assert_eq(b.state.focus, 1)
      b.apply_selector(@engine.sel_move_right_and_modify_selection) |> ignore
      assert_eq(b.selected_text(), c)
      b.apply_selector(@engine.sel_move_right) |> ignore
      b.apply_selector(@engine.sel_move_left_and_modify_selection) |> ignore
      assert_eq(b.selected_text(), c)
      b.apply_selector(@engine.sel_move_left) |> ignore
      b.apply_selector(@engine.sel_move_right) |> ignore
      assert_eq(b.state.focus, 1 + c.length())
      b.apply_selector(@engine.sel_move_left) |> ignore
      b.apply_selector(@engine.sel_delete_forward) |> ignore
      assert_eq(b.state.text, "xz")
      b.commit(c) |> ignore
      b.apply_selector(@engine.sel_delete_backward) |> ignore
      assert_eq(b.state.text, "xz")
    }
  }
}

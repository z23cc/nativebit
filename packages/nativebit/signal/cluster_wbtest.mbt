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

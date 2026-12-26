///|
/// Rule L regression tests on the real LogViewer (baseline unfixed): a
/// composition live in the search field is committed once when the press on
/// Search hands focus over, so Search reads "同步" and finds its 10,000 lines
/// with line 2 selected instead of clearing the field and showing all lines.

///|
test "L clicking Search while composing 同步 searches 同步, on the press itself" {
  let r = rig()
  r.replace_search("ERROR")
  r.click_node(role_button, "Search")
  r.results(1000)
  r.visible_line(100)

  r.click_node(role_text_field, "Search logs")
  let d = r.driver()
  assert_eq(d.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'a')), L2)
  r.frame()
  assert_eq(r.state().input.selection(), (0, 5))
  let session = d.ime_session()
  assert_true(d.push_ime_marked("同步", session~))
  r.frame()
  assert_true(r.state().input.is_composing())
  assert_eq(r.state().input.text(), "")
  r.results(1000)

  let rec = r.node(role_button, "Search")
  let x = rec.x + rec.w / 2.0
  let y = rec.y + rec.h / 2.0
  d.push_pointer(x, y, Down)
  // Already on the press, before the release fires Search: the field holds
  // the committed composition the button is about to read.
  assert_eq(r.state().input.text(), "同步")
  assert_false(r.state().input.is_composing())
  d.push_pointer(x, y, Up)
  r.frame()
  assert_eq(r.state().input.text(), "同步")
  assert_eq(r.node(role_text_field, "Search logs").value, "同步")
  r.results(10000)
  r.visible_line(2)
  assert_false(d.push_ime_commit("late", session~))
  assert_eq(r.state().input.text(), "同步")
  r.results(10000)
}

///|
test "L Tab out of a composing search field commits it before Search reads it" {
  let r = rig()
  r.click_node(role_text_field, "Search logs")
  let d = r.driver()
  let session = d.ime_session()
  assert_true(d.push_ime_marked("同步", session~))
  r.frame()
  assert_true(r.state().input.is_composing())
  r.results(100000)

  r.press(@engine.vk_tab) |> ignore
  r.expect_focus(role_button, "Search")
  assert_eq(r.state().input.text(), "同步")
  assert_false(r.state().input.is_composing())
  assert_eq(r.state().input.discard_requests(), 0)
  r.results(100000)

  r.click_node(role_button, "Search")
  r.results(10000)
  r.visible_line(2)
}

///|
test "L a Search press during submit commits the composition once after Retry" {
  let r = rig()
  r.click_node(role_text_field, "Search logs")
  let d = r.driver()
  let session = d.ime_session()
  assert_true(d.push_ime_marked("同步", session~))
  r.frame()
  assert_true(r.state().input.is_composing())
  let rec = r.node(role_button, "Search")
  let list = r.node(role_list, "Log entries")
  assert_true(
    d.push_scroll(list.x + list.w / 2.0, list.y + list.h / 2.0, 0.0, 240.0),
  )
  let input = r.state().input
  let mut queued = false
  let mut composing = false
  let mut text = ""
  let mut discards = -1
  let mut hits = 0
  assert_true(
    r.step(submit=_ => {
      r.push_click(rec)
      queued = d.pending_input() > 0
      composing = input.is_composing()
      text = input.text()
      discards = input.discard_requests()
      hits = hit_count(r.state())
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_true(queued && composing)
  assert_eq(text, "")
  assert_eq(discards, 0)
  assert_eq(hits, 100000)
  assert_eq(d.pending_input(), 0)
  assert_false(input.is_composing())
  assert_eq(input.text(), "同步")
  assert_eq(input.commits(), 1)
  assert_true(r.step(submit=_ => Retry) is Frame(Staged(Retry)))
  assert_eq(input.commits(), 1)

  r.frame()
  assert_false(r.state().input.is_composing())
  assert_eq(r.state().input.text(), "同步")
  assert_eq(r.state().input.commits(), 1)
  r.results(10000)
  r.visible_line(2)
  assert_false(d.push_ime_commit("late", session~))
  assert_eq(r.state().input.text(), "同步")
}

///|
fn Rig::expect_focus(self : Rig, role : UInt32, label : String) -> Unit raise {
  assert_true(self.focus_is(role, label))
  assert_true((self.node(role, label).flags & f_focused) != 0U)
}

///|
fn Rig::tab_to(self : Rig, role : UInt32, label : String) -> Unit raise {
  self.press(@engine.vk_tab) |> ignore
  self.expect_focus(role, label)
}

///|
fn Rig::search_and_next(self : Rig) -> Unit raise {
  self.replace_search("超时")
  self.click_node(role_button, "Search")
  self.results(1000)
  self.visible_line(100)
  self.click_node(role_button, "Next")
  self.visible_line(200)
}

///|
fn Rig::scroll_list(self : Rig, dy : Float) -> Unit raise {
  let list = self.node(role_list, "Log entries")
  assert_true(
    self
    .driver()
    .push_scroll(list.x + list.w / 2.0, list.y + list.h / 2.0, 0.0, dy),
  )
  self.frame()
  assert_true(self.scroll_y() > 0.0)
}

///|
fn Rig::empty_results(self : Rig) -> Unit raise {
  self.results(0)
  let _ = self.node(role_static, "No matches")
  assert_false(self.ax().any(rec => rec.role == role_row))
  for
    (role, label) in [
      (role_button, "Next"),
      (role_button, "Copy line"),
      (role_list, "Log entries"),
    ] {
    assert_eq(self.node(role, label).flags & f_enabled, 0U, msg=label)
  }
}

///|
test "log viewer traverses real focus targets and submits only after IME commit" {
  let r = rig()
  r.results(100000)
  r.visible_line(1)
  r.tab_to(role_button, "Dark theme")
  r.tab_to(role_button, "Append 100")
  r.tab_to(role_text_field, "Search logs")

  let d = r.driver()
  let session = d.ime_session()
  assert_true(d.push_ime_marked("超时", session~, sel_start=2))
  r.frame()
  assert_true(r.state().input.is_composing())
  assert_eq(r.node(role_text_field, "Search logs").value, "超时")
  r.results(100000)
  r.visible_line(1)

  // The window marks the entire Return as composing, including its trailing selector.
  d.push_host_key(Window, @engine.vk_return, 0U, ime=true, session~, seq=1UL, interps=[
    InsertText(-1, 0, "超时"),
    Selector(@engine.sel_insert_newline),
  ])
  r.frame()
  assert_false(r.state().input.is_composing())
  assert_eq(r.node(role_text_field, "Search logs").value, "超时")
  r.results(100000)
  r.visible_line(1)
  d.push_host_key(Window, @engine.vk_return, 0U, session~, seq=2UL, interps=[
    Selector(@engine.sel_insert_newline),
  ])
  r.frame()
  r.results(1000)
  r.visible_line(100)

  r.tab_to(role_button, "Search")
  r.tab_to(role_button, "Next")
  r.tab_to(role_button, "Clear")
  r.tab_to(role_list, "Log entries")
  r.tab_to(role_button, "Copy line")
  r.click_node(role_button, "Next")
  r.visible_line(200)
  r.click_node(role_button, "Clear")
  r.results(100000)
  r.visible_line(200)
  assert_true(r.scroll_y() > 0.0)
}

///|
test "log viewer reports clipboard outcomes once across retry and async completion" {
  let r = rig()
  r.search_and_next()
  let graph = r.driver().graph()
  r.push_click(r.node(role_button, "Copy line"))
  assert_true(r.step(submit=Retry) is Frame(_, Some(Retry)))
  assert_true(graph.is_write_gate_closed())
  r.frame()
  assert_false(graph.is_write_gate_closed())
  assert_eq(r.copies.length(), 1)
  let first = r.state().copy_token
  let (text, done) = r.copies[0]
  assert_eq(text, "#200 ERROR 请求超时 🚀")
  let _ = r.node(role_static, "Copying…")
  done(Done)
  assert_true(r.driver().needs_frame())
  r.frame()
  let _ = r.node(role_static, "Copied")
  done(Denied)
  assert_false(r.driver().needs_frame())
  r.frame()
  let _ = r.node(role_static, "Copied")

  // A reply received while the packet is held waits for a writable frame.
  r.push_click(r.node(role_button, "Copy line"))
  assert_true(r.step(submit=Retry) is Frame(_, Some(Retry)))
  let second = r.state().copy_token
  assert_true(second > first)
  assert_eq(r.copies.length(), 2)
  assert_eq(r.copies[1].0, text)
  assert_true(graph.is_write_gate_closed())
  (r.copies[1].1)(Denied)
  assert_eq(r.state().notice.peek(), "Copying…")
  assert_true(r.step(submit=Retry) is Frame(HeldForRetry, Some(Retry)))
  assert_true(graph.is_write_gate_closed())
  assert_eq(r.state().notice.peek(), "Copying…")
  r.frame()
  let _ = r.node(role_static, "Copy denied")
  assert_eq(r.copies.length(), 2)

  r.click_node(role_button, "Copy line")
  assert_true(r.state().copy_token > second)
  assert_eq(r.copies.length(), 3)
  assert_eq(r.copies[2].0, text)
  (r.copies[2].1)(Unavailable)
  r.frame()
  let _ = r.node(role_static, "Clipboard unavailable")
  assert_eq(r.copies.length(), 3)
}

///|
test "log viewer scrolls by mouse and reveals keyboard selection with bounded layout work" {
  let r = rig()
  let list = r.node(role_list, "Log entries")
  r.scroll_list(240.0)
  assert_eq(selected_id(r.state()), 1)
  let rows = r
    .ax()
    .filter(rec => {
      rec.role == role_row &&
      rec.y >= list.y &&
      rec.y + rec.h <= list.y + list.h
    })
  assert_false(rows.is_empty())
  let first = rows[0]
  r.click(first)
  r.visible_line(first.row_index + 1)
  r.expect_focus(role_list, "Log entries")
  r.press(@engine.vk_down) |> ignore
  r.visible_line(first.row_index + 2)

  let scene = r.scene()
  let before = scene.layout_count()
  r.press(@engine.vk_end) |> ignore
  r.visible_line(100000)
  let layouts = scene.layout_count() - before
  assert_true(layouts > 0 && layouts <= 12, msg="End took \{layouts} layouts")
  assert_true(scene.live_node_count() < 512)
  r.press(@engine.vk_up) |> ignore
  r.visible_line(99999)
}

///|
test "log viewer copies the full long line and keeps the anchor through theme and resize" {
  let r = rig()
  let wide = r.node(role_list, "Log entries")
  r.replace_search("#37 ")
  r.click_node(role_button, "Search")
  r.results(1)
  r.visible_line(37)
  let line = source(37)
  assert_true(line.length() > 256)
  assert_eq(r.node(role_row, ax_label(line)).label.length(), 256)
  r.click_node(role_button, "Copy line")
  assert_eq(r.copies.length(), 1)
  assert_eq(r.copies[0].0, line)
  (r.copies[0].1)(Done)
  r.frame()
  let _ = r.node(role_static, "Copied")
  assert_eq(r.copies.length(), 1)

  r.click_node(role_button, "Clear")
  r.visible_line(37)
  r.click_node(role_button, "Dark theme")
  let _ = r.node(role_button, "Light theme")
  r.visible_line(37)
  r.resize(390.0, 600.0)
  r.visible_line(37)
  let _ = r.node(role_button, "Light theme")
  let narrow = r.node(role_list, "Log entries")
  assert_true(narrow.w < wide.w)
  assert_true(narrow.x + narrow.w <= 390.0)
  r.resize(1060.0, 720.0)
  r.visible_line(37)
  assert_eq(r.node(role_list, "Log entries").w, wide.w)
}

///|
test "log viewer appends through StreamGate and isolates the previous query epoch" {
  let r = rig()
  r.search_and_next()
  let s = r.state()
  let before = s.seq
  r.click_node(role_button, "Append 100")
  r.results(1001)
  r.visible_line(200)
  assert_eq(s.count.peek(), 100100)
  assert_eq(s.seq, before + 1UL)
  let (old_epoch, old_seq, chunk) = (s.epoch, s.seq, "+")

  r.replace_search("no-such-entry")
  r.click_node(role_button, "Search")
  r.empty_results()
  guard s.work.stream(1U) is Some(Append(stream)) else {
    fail("expected the log append stream")
  }
  assert_eq(stream.post(old_epoch, old_seq + 1UL, chunk), Dropped)
  r.frame()
  r.empty_results()
  assert_eq(s.count.peek(), 100100)

  r.click_node(role_button, "Clear")
  r.results(100100)
  r.visible_line(200)
  r.click_node(role_button, "Append 100")
  r.results(100200)
  r.visible_line(200)

  // Same stream, sequence and payload, with only the query epoch changed.
  assert_eq(stream.post(s.epoch, old_seq + 1UL, chunk), Done)
  r.frame()
  r.results(100300)
  r.visible_line(200)
}

///|
test "a later navigation key wins over a jump in the same input batch" {
  let r = rig()
  r.resize(1060.0, 696.0)
  r.click_node(role_row, source(1))
  r.expect_focus(role_list, "Log entries")
  assert_eq(r.node(role_list, "Log entries").h, 432.0)
  let d = r.driver()
  let session = d.ime_session()
  // SignalHost forwards only key downs and repeats to the driver.
  for
    (code, phase, seq) in [
      (@engine.vk_end, @engine.KeyPhase::Down, 1UL),
      (@engine.vk_end, Up, 0UL),
      (@engine.vk_page_up, Down, 2UL),
    ] {
    if !(phase is Up) {
      d.push_host_key(Window, code, 0U, session~, seq~, batch=1UL)
    }
  }
  r.frame()
  r.visible_line(99988)
  r.press(@engine.vk_home) |> ignore
  r.visible_line(1)
  r.press(@engine.vk_page_down) |> ignore
  r.visible_line(13)
}

///|
test "filtered navigation and keyboard copy keep the appended anchor through an empty search" {
  let r = rig()
  r.search_and_next()
  r.tab_to(role_button, "Clear")
  r.tab_to(role_list, "Log entries")
  r.scroll_list(420.0)
  r.results(1000)
  assert_eq(selected_id(r.state()), 200)
  r.press(@engine.vk_down) |> ignore
  r.results(1000)
  r.visible_line(300)
  r.press(@engine.vk_up) |> ignore
  r.results(1000)
  r.visible_line(200)
  r.tab_to(role_button, "Copy line")
  r.press(@engine.vk_return) |> ignore
  assert_eq(r.copies.length(), 1)
  assert_eq(r.copies[0].0, "#200 ERROR 请求超时 🚀")
  assert_false(r.has_node(role_static, "Copied"))
  (r.copies[0].1)(Done)
  r.frame()
  let _ = r.node(role_static, "Copied")
  assert_eq(r.copies.length(), 1)

  r.click_node(role_button, "Append 100")
  r.results(1001)
  r.visible_line(200)
  r.click_node(role_row, source(200))
  r.press(@engine.vk_end) |> ignore
  r.results(1001)
  r.visible_line(100100)
  r.click_node(role_button, "Clear")
  r.results(100100)
  r.visible_line(100100)
  assert_eq(r.node(role_text_field, "Search logs").value, "")
  r.replace_search("no-such-entry")
  assert_eq(r.node(role_text_field, "Search logs").value, "no-such-entry")
  r.results(100100)
  r.visible_line(100100)
  r.click_node(role_button, "Search")
  r.empty_results()
  r.click_node(role_button, "Clear")
  r.results(100100)
  r.visible_line(100100)
}

///|
fn Rig::expect_idle(self : Rig) -> Unit raise {
  let d = self.driver()
  let staged = d.staged_frames()
  assert_false(d.needs_frame())
  for _ in 0..<10 {
    assert_true(self.step() is Frame(Unchanged, None))
    assert_eq(d.staged_frames(), staged)
    assert_false(d.needs_frame())
  }
}

///|
test "log viewer stays idle after mount, search and viewport changes" {
  let r = rig()
  r.expect_idle()
  r.replace_search("超时")
  r.click_node(role_button, "Search")
  r.results(1000)
  r.visible_line(100)
  r.expect_idle()
  r.resize(390.0, 600.0)
  r.visible_line(100)
  r.expect_idle()
  r.resize(1060.0, 720.0)
  r.visible_line(100)
  r.expect_idle()
}

///|
fn Rig::scroll_away(self : Rig, id : Int32, dy : Float) -> Unit raise {
  self.visible_line(id)
  let list = self.node(role_list, "Log entries")
  let before = self.scroll_y()
  self.scroll_list(dy)
  let delta = self.scroll_y() - before
  assert_true(
    if dy > 0.0 {
      delta > list.h.to_double()
    } else {
      delta < -list.h.to_double()
    },
  )
  assert_eq(selected_id(self.state()), id)
  let label = ax_label(source(id))
  assert_false(
    self
    .ax()
    .any(row => {
      row.role == role_row &&
      row.label == label &&
      row.y < list.y + list.h &&
      row.y + row.h > list.y
    }),
  )
}

///|
fn Rig::reselect_edges(self : Rig) -> Unit raise {
  self.click_node(role_row, source(1))
  self.scroll_away(1, 1800.0)
  self.press(@engine.vk_home) |> ignore
  self.visible_line(1)

  self.scroll_away(1, 1800.0)
  self.replace_search("ERROR")
  self.press(@engine.vk_return) |> ignore
  self.results(1000)
  self.visible_line(100)

  self.click_node(role_row, source(100))
  self.press(@engine.vk_end) |> ignore
  self.scroll_away(100000, -1800.0)
  self.press(@engine.vk_end) |> ignore
  self.visible_line(100000)
}

///|
test "Home, search and End reveal an unchanged cursor on a wide page" {
  rig(w=1060.0, h=720.0).reselect_edges()
}

///|
test "Home, search and End reveal an unchanged cursor on a compact page" {
  rig(w=390.0, h=600.0).reselect_edges()
}

///|
test "PageUp reveals the first row when already at the start" {
  let r = rig()
  r.click_node(role_row, source(1))
  r.scroll_away(1, 1800.0)
  r.press(@engine.vk_page_up) |> ignore
  r.visible_line(1)
}

///|
test "PageDown reveals the last row when already at the end" {
  let r = rig()
  r.click_node(role_row, source(1))
  r.press(@engine.vk_end) |> ignore
  r.scroll_away(100000, -1800.0)
  r.press(@engine.vk_page_down) |> ignore
  r.visible_line(100000)
}

///|
test "Clear reveals the anchor even when both lists select row zero" {
  let r = rig()
  r.replace_search("INFO")
  r.press(@engine.vk_return) |> ignore
  r.scroll_away(1, 1800.0)
  assert_eq(r.state().cursor.peek(), 0)
  r.click_node(role_button, "Clear")
  r.results(100000)
  assert_eq(r.state().cursor.peek(), 0)
  r.visible_line(1)
}

///|
test "Next reselects the only result after a wheel event" {
  let r = rig()
  r.replace_search("#37 ")
  r.press(@engine.vk_return) |> ignore
  r.results(1)
  r.visible_line(37)
  r.click_node(role_button, "Copy line")
  assert_eq(r.copies.length(), 1)
  (r.copies[0].1)(Done)
  r.frame()
  let _ = r.node(role_static, "Copied")
  // One row fits even in the minimum viewport. Next clearing the notice
  // distinguishes a real reselection from an ignored click.
  let list = r.node(role_list, "Log entries")
  assert_false(
    r
    .driver()
    .push_scroll(list.x + list.w / 2.0, list.y + list.h / 2.0, 0.0, 1800.0),
  )
  r.frame()
  assert_eq(r.scroll_y(), 0.0)
  r.click_node(role_button, "Next")
  assert_false(r.has_node(role_static, "Copied"))
  r.results(1)
  r.visible_line(37)
}

///|
test "an empty search leaves no reveal pending and Clear restores the anchor" {
  let r = rig()
  r.search_and_next()
  r.scroll_away(200, 1800.0)
  r.replace_search("no-such-entry")
  r.press(@engine.vk_return) |> ignore
  r.empty_results()
  assert_eq(r.state().cursor.peek(), -1)
  assert_eq(r.scroll_y(), 0.0)
  r.expect_idle()
  r.click_node(role_button, "Clear")
  r.results(100000)
  r.visible_line(200)
}

///|
test "Home wins over End in one input batch even when the first row was selected" {
  let r = rig()
  r.click_node(role_row, source(1))
  r.scroll_away(1, 1800.0)
  let d = r.driver()
  let session = d.ime_session()
  d.push_host_key(Window, @engine.vk_end, 0U, session~, seq=1UL, batch=1UL)
  d.push_host_key(Window, @engine.vk_home, 0U, session~, seq=2UL, batch=1UL)
  r.frame()
  r.visible_line(1)
}

///|
test "exposing the log viewer presents scroll input received while occluded" {
  let r = rig()
  let d = r.driver()
  r.click_node(role_row, source(1))
  r.scroll_away(1, 1800.0)
  let list = r.node(role_list, "Log entries")
  let before = d.accepted_frames()
  d.set_occluded(true)
  assert_true(
    d.push_scroll(list.x + list.w / 2.0, list.y + list.h / 2.0, 0.0, -1800.0),
  )
  assert_true(r.step() is Frame(Unchanged, None))
  assert_eq(d.accepted_frames(), before)
  d.set_occluded(false)
  r.frame()
  assert_true(d.accepted_frames() > before)
  assert_eq(r.scroll_y(), 0.0)
  r.visible_line(1)
  r.expect_idle()
}

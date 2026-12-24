///|
test "terminal view is read only and exposes live output, selection, AX and find" {
  let f = fx()
  let term = @terminal.Terminal::new(2, 12, scrollback=3)
  let ui = f.ui.with_words((word, s) => {
    match word {
      TerminalOutput => "Console"
      _ => s
    }
  })
  let view = ui.terminal_view(f.scope, f.root, 4UL, term, viewport_h=120)
  f.frame()
  term.feed(b"\x1b[32mgreen\x1b[0m\r\nnext\r\nlast\x1b[6n")
  assert_eq(term.take_replies(), b"")
  f.frame()
  f.frame()
  assert_true(f.ax().any(r => r.label == "Console"))
  assert_eq(f.p36_copy(view.pane), "green\nnext\nlast")
  f.driver.push_key(@signal.KeyInput::key(0x58U, chars="x")) |> ignore
  f.frame()
  assert_eq(term.transcript(), ["green", "next", "last"])
  let finder = view.finder
  finder.find("last")
  assert_true(finder.step())
  term.feed(b"\x1b[1;1Hedited\x1b[2;1Hdone")
  f.frame()
  assert_true(finder.matches().is_empty())
  assert_eq(finder.plain_text(), "green\nedited\ndone")
  term.resize(1, 12)
  f.frame()
  assert_eq(finder.plain_text(), "green\nedited\ndone")
  term.feed(b"\x1b[3J")
  f.frame()
  assert_eq(finder.plain_text(), "done")
}

///|
test "a paused terminal follows the same row as history rolls over" {
  let f = fx()
  let term = @terminal.Terminal::new(2, 12, scrollback=8)
  let view = f.ui.terminal_view(f.scope, f.root, 2UL, term, viewport_h=88)
  f.frame()
  term.feed(b"1\r\n2\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9\r\n10")
  f.frame()
  f.frame()
  let scroll = view.pane.scroll
  assert_true(view.follows_end() && scroll.at_edge().3)
  assert_true(f.p36r_wheel(view.pane.list.node(), -44.0))
  f.frame()
  let y = scroll.offset().1
  assert_false(view.follows_end())
  assert_true(
    view.pane.region.select({ key: 5UL, offset: 0, }, { key: 5UL, offset: 1, }),
  )
  term.feed(b"\r\n11")
  f.frame()
  f.frame()
  assert_eq(scroll.offset().1, y - 22)
  assert_eq(view.pane.region.selected_text(), "5")
  view.jump_to_latest()
  f.frame()
  assert_true(view.follows_end() && scroll.at_edge().3)
}

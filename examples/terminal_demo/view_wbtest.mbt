///|
test "row runs isolate the cursor and preserve inverse colors and underline" {
  let terminal = @terminal.Terminal::new(1, 6)
  terminal.feed(b"\x1b[4;7mABCDE\x1b[0mF")
  let runs = row_runs(terminal.screen()[0], 2)
  assert_eq(runs.map(r => r.text), ["AB", "C", "DE", "F"])
  assert_eq(runs.map(r => r.cells), [2, 1, 2, 1])
  assert_eq(runs.map(r => r.underline), [true, true, true, false])
  assert_true(runs[0].fg == background && runs[0].bg == foreground)
  assert_true(runs[1].fg == background && runs[1].bg == cursor_color)
  assert_true(runs[3].fg == foreground && runs[3].bg == background)
}

///|
test "screen rows switch from a live cursor to plain scrollback and back" {
  let shell = @pty.Session::start(2, 8)
  defer shell.close()
  let demo = Demo::new(shell, 8.0, 2, 8)
  demo.terminal.feed(b"\x1b[4;7mone\x1b[0m\r\ntwo\r\nthree")
  let live = demo.screen_rows()
  assert_eq(live[1].map(r => r.text), ["three", " ", "  "])
  assert_true(live[1][1].bg == cursor_color)
  demo.history_move(1)
  let history = demo.screen_rows()
  assert_eq(history.map(row => row.map(r => r.text)), [["one"], ["two"]])
  for row in history {
    let run = row[0]
    assert_eq(run.cells, 0)
    assert_true(run.fg == foreground && run.bg == background && !run.underline)
  }
  demo.history_move(-1)
  assert_true(demo.screen_rows() == live)
  demo.status = Exited(0)
  assert_eq(demo.screen_rows()[1].map(r => r.text), ["three   "])
}

///|
test "terminal row keys change only for rows whose rendered content changes" {
  let shell = @pty.Session::start(2, 8)
  defer shell.close()
  let demo = Demo::new(shell, 8.0, 2, 8)
  let view = TerminalView::load(demo, 320.0, 240.0)
  defer view.host.close() |> ignore
  demo.terminal.feed(b"one\r\ntwo")
  let before = view.row_keys()
  assert_eq(before.length(), 2)
  assert_true(before[0] != before[1])
  demo.terminal.feed(b"\rtwo")
  assert_eq(view.row_keys(), before)
  demo.terminal.feed(b"\rnew")
  let after = view.row_keys()
  assert_eq(after[0], before[0])
  assert_true(after[1] != before[1])
  assert_eq(view.row_keys(), after)
}

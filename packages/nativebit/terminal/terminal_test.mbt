///|
test "terminal keeps split UTF-8 and flushes a partial character at EOF" {
  let terminal = @terminal.Terminal::new(2, 12)
  terminal.feed(b"A\xe7")
  assert_eq(terminal.cursor(), (0, 1))
  terminal.feed(b"\x95")
  assert_eq(terminal.transcript(), ["A", ""])
  terminal.feed(b"\x8c\xf0\x9f")
  terminal.feed(b"\x98\x80")
  assert_eq(terminal.transcript(), ["A界😀", ""])
  terminal.feed(b"\xe2\x82")
  assert_eq(terminal.transcript(), ["A界😀", ""])
  terminal.finish()
  terminal.finish()
  assert_eq(terminal.transcript(), ["A界😀�", ""])
}

///|
test "terminal applies carriage return, line feed, and backspace separately" {
  let terminal = @terminal.Terminal::new(3, 8)
  terminal.feed(b"abc\rX\nYZ\x08!")
  assert_eq(terminal.transcript(), ["Xbc", " Y!", ""])
  assert_eq(terminal.cursor(), (1, 3))
}

///|
test "terminal keeps split CSI and applies and resets SGR per cell" {
  let terminal = @terminal.Terminal::new(2, 12)
  terminal.feed(b"n\x1b")
  terminal.feed(b"[1;31")
  assert_eq(terminal.transcript(), ["n", ""])
  terminal.feed(b"mAB\x1b[")
  terminal.feed(b"0mC")
  let row = terminal.screen()[0]
  assert_eq(terminal.transcript(), ["nABC", ""])
  assert_true(row[1].style.bold)
  assert_true(row[1].style.foreground is @terminal.Indexed(1))
  assert_eq(row[2].style, row[1].style)
  assert_eq(row[3].style, row[0].style)
}

///|
test "terminal moves and erases on the active screen" {
  let terminal = @terminal.Terminal::new(3, 10)
  terminal.feed(b"alpha\r\nbravo\r\ncharlie\x1b[2;3H\x1b[K")
  assert_eq(terminal.transcript(), ["alpha", "br", "charlie"])
  terminal.feed(b"\x1b[1A\x1b[1D!\x1b[1B\x1b[1C?")
  assert_eq(terminal.transcript(), ["a!pha", "br ?", "charlie"])
  assert_eq(terminal.cursor(), (1, 4))
  terminal.feed(b"\x1b[2J")
  assert_eq(terminal.transcript(), ["", "", ""])
}

///|
test "terminal scrolls completed rows into bounded history" {
  let terminal = @terminal.Terminal::new(2, 12, scrollback=2)
  terminal.feed(b"one\r\ntwo\r\nthree\r\nfour\r\nfive")
  assert_eq(terminal.transcript(), ["two", "three", "four", "five"])
  assert_eq(terminal.screen()[0][0].character, 'f')
  terminal.feed(b"\x1b[2J")
  assert_eq(terminal.transcript(), ["two", "three", "", ""])

  let no_history = @terminal.Terminal::new(1, 8, scrollback=0)
  no_history.feed(b"old\r\nnew")
  assert_eq(no_history.transcript(), ["new"])
}

///|
test "terminal discards oversized OSC until BEL or a split string terminator" {
  let terminal = @terminal.Terminal::new(1, 12)
  let payload = Bytes::make(64 * 1024, b'x')
  terminal.feed(b"A\x1b]0;")
  terminal.feed(payload)
  assert_eq(terminal.transcript(), ["A"])
  terminal.feed(b"still hidden\x07B\x1b]0;")
  terminal.feed(payload)
  terminal.feed(b"\x1b")
  terminal.feed(b"\\C")
  assert_eq(terminal.transcript(), ["ABC"])
}

///|
test "terminal wraps at the right edge and preserves screen snapshots across resize" {
  let terminal = @terminal.Terminal::new(2, 4)
  terminal.feed(b"abcd")
  assert_eq(terminal.transcript(), ["abcd", ""])
  terminal.feed(b"e")
  assert_eq(terminal.transcript(), ["abcd", "e"])
  assert_eq(terminal.cursor(), (1, 1))

  let snapshot = terminal.screen()
  terminal.feed(b"F")
  terminal.resize(3, 6)
  terminal.feed(b"G")
  assert_eq(terminal.transcript(), ["abcd", "eFG", ""])
  assert_eq(terminal.screen()[0].length(), 6)
  assert_eq(snapshot.length(), 2)
  assert_eq(snapshot[0].length(), 4)
  assert_eq(snapshot[1][1].character, ' ')

  terminal.resize(2, 1)
  assert_eq(terminal.screen().length(), 2)
  assert_eq(terminal.screen()[0].length(), 1)
  assert_eq(terminal.cursor(), (1, 0))
}

///|
test "terminal clamps nonpositive dimensions to a usable screen" {
  let terminal = @terminal.Terminal::new(0, -3)
  terminal.feed(b"a")
  assert_eq(terminal.screen().length(), 1)
  assert_eq(terminal.screen()[0].length(), 1)
  assert_eq(terminal.transcript(), ["a"])
}

///|
test "terminal preserves pending wrap when only the height changes" {
  let terminal = @terminal.Terminal::new(2, 3)
  terminal.feed(b"abc")
  terminal.resize(3, 3)
  terminal.feed(b"d")
  assert_eq(terminal.transcript(), ["abc", "d", ""])
}

///|
test "terminal continues in the new column when the screen widens" {
  let terminal = @terminal.Terminal::new(2, 3)
  terminal.feed(b"abc")
  terminal.resize(2, 4)
  terminal.feed(b"d")
  assert_eq(terminal.transcript(), ["abcd", ""])
}

///|
test "terminal restores pending wrap with both cursor save sequences" {
  for pair in [(b"\x1b7", b"\x1b8"), (b"\x1b[s", b"\x1b[u")] {
    let (save, restore) = pair
    let terminal = @terminal.Terminal::new(2, 3)
    terminal.feed(b"abc")
    terminal.feed(save)
    terminal.feed(b"\x1b[2;3H")
    terminal.feed(restore)
    terminal.feed(b"d")
    assert_eq(terminal.transcript(), ["abc", "d"])
  }
}

///|
test "terminal restores a saved pending wrap at the new column after widening" {
  let terminal = @terminal.Terminal::new(2, 3)
  terminal.feed(b"abc\x1b7\x1b[2;3H")
  terminal.resize(2, 4)
  terminal.feed(b"\x1b8d")
  assert_eq(terminal.transcript(), ["abcd", ""])
}

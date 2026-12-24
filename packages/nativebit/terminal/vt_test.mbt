///|
test "1049 isolates scrollback and resizes the main and alternate grids" {
  let t = @terminal.Terminal::new(2, 6)
  t.feed(b"one\r\ntwo\r\nabc")
  let key = t.first_key()
  t.feed(b"\x1b[?1049h\x1b[Hfoo\r\nbar\r\nbaz")
  assert_true(t.alternate() && t.first_key() != key)
  assert_eq(t.transcript(), ["bar", "baz"])
  t.resize(3, 8)
  t.feed(b"\x1b[3J\x1b[?1049l")
  assert_eq(t.first_key(), key)
  assert_eq(t.transcript(), ["one", "two", "abc", ""])
  assert_eq(t.cursor(), (1, 3))
  t.feed(b"\t\x1b[?1049l")
  assert_eq(t.cursor(), (1, 3))
}

///|
test "margin scroll, reverse index, insert, delete and row version" {
  let t = @terminal.Terminal::new(5, 5)
  t.feed(b"top\r\nab\r\ncd\r\nef\r\nend")
  let v = t.row_version(0)
  t.feed(b"\x1b[2;4r\x1b[4;1H\x1b[31m\n")
  assert_eq(t.transcript(), ["top", "cd", "ef", "", "end"])
  assert_eq(t.screen()[3][0].style.foreground, @terminal.Default)
  t.feed(b"\x1b[2;1H\x1bM")
  assert_eq(t.transcript(), ["top", "", "cd", "ef", "end"])
  t.feed(b"\x1b[M\x1b[3;1H\x1b[L")
  assert_eq(t.transcript(), ["top", "cd", "", "ef", "end"])
  t.feed(b"\x1b[2;1H\x1b[@x\x1b[P\x1b[4hy\x1b[4l")
  assert_eq(t.output_line(1).unwrap().text, "xyd")
  assert_eq(t.row_version(0), v)
  assert_eq(t.history_length(), 0)
  t.feed(b"\x1b[2;3H\x1b[2K")
  assert_eq(t.output_line(1).unwrap().text, "")
}

///|
test "wide and joined cells survive byte splits, right edge, half erasure and clipping" {
  let t = @terminal.Terminal::new(2, 20)
  let s = "a\u0301界·👩🏽‍💻⚙️🇨🇳"
  let bytes = @utf8.encode(s)
  for b in bytes {
    t.feed(Bytes::make(1, b))
  }
  assert_eq(t.output_line(0).unwrap().text, s)
  assert_eq(t.cursor(), (0, 10))
  let row = t.screen()[0]
  assert_eq(row[4].text(), "👩🏽‍💻")
  assert_eq(row[5].width, 0)
  assert_eq(row[6].width, 2)
  t.feed(b"\x1b[1;3H\x1b[X")
  assert_eq(t.transcript()[0], "a\u0301  ·👩🏽‍💻⚙️🇨🇳")
  t.resize(2, 5)
  assert_eq(t.transcript()[0], "a\u0301  ·")
  t.feed(@utf8.encode("\u001b[1;5H♥️"))
  assert_eq(t.transcript(), ["a\u0301  ·", "♥️"])
  t.feed(b"\r\x1b[P")
  assert_eq(t.transcript()[1], "")
}

///|
test "only DA1, status and position produce bounded numeric answers" {
  let t = @terminal.Terminal::new(999, 999)
  assert_eq(t.size(), (300, 500))
  t.feed(b"\x1b[999;999H\x1b[c\x1b[5n\x1b[6n")
  assert_eq(t.take_replies(), b"\x1b[?1;2c\x1b[0n\x1b[300;500R")
  t.feed(
    b"\x1b[>c\x1b[1c\x1b[?6n\x1b[6;2n\x1b[21t\x1b]52;c;?\x07\x1b]10;?\x07\x1bP$qm\x1b\\",
  )
  assert_eq(t.take_replies(), b"")
  for _ in 0..<300 {
    t.feed(b"\x1b[6n")
  }
  let answers = t.take_replies()
  assert_true(answers.length() <= 1024 && answers.length() > 990)
  assert_eq(t.take_replies(), b"")
}

///|
test "title and link are inert and bounded, unsupported strings consume through ST" {
  let t = @terminal.Terminal::new(1, 12, scrollback_bytes=200)
  t.feed(b"\x1b]2;hello\x1b")
  t.feed(b"\\\x1b]8;id=a;https://test/x\x1b\\\x1b[0mA\x1b]8;;\x07B")
  assert_eq(t.title(), "hello")
  assert_eq(t.screen()[0][0].style.link, Some("https://test/x"))
  assert_eq(t.screen()[0][1].style.link, None)
  t.feed(b"\r\n\x1b]0;")
  t.feed(Bytes::make(300, b'x'))
  t.feed(b"\x07\x1bP\x1b[6n\x1b\\\x1b]2;")
  t.feed(Bytes::make(4500, b'y'))
  t.feed(b"\x07\x1b[")
  t.feed(Bytes::make(4500, b'0'))
  t.feed(b"c!")
  assert_eq(t.title().length(), 256)
  assert_eq(t.take_replies(), b"")
  assert_eq(t.transcript(), ["!"])
}

///|
test "private input modes and cursor shapes reset independently" {
  let t = @terminal.Terminal::new(2, 5)
  t.feed(b"\x1b[?1;1002;1004;1006;2004h\x1b[6 q\x1b[?25l")
  let m = t.modes()
  assert_true(
    m.application_cursor &&
    m.bracketed_paste &&
    m.focus &&
    m.mouse == 1002 &&
    m.sgr_mouse,
  )
  assert_true(m.shape is Bar && !m.blink && !t.cursor_visible())
  t.feed(b"\x1b[3 q\x1b[?1;1002l")
  assert_true(
    t.modes().shape is Underline && t.modes().blink && t.modes().mouse == 0,
  )
  t.feed(b"\x1bc")
  assert_true(
    t.modes().shape is Block && !t.modes().bracketed_paste && t.cursor_visible(),
  )
}

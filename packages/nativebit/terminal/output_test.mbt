///|
test "styled rows keep identity and offsets through scrolling, resize and history erase" {
  let term = @terminal.Terminal::new(2, 12, scrollback=2)
  let calls = Ref(0)
  let stop = term.subscribe(() => calls.val += 1)
  term.feed(b"\x1b[1;31ma\xf0\x9f\x98\x80\x1b[0mb\r\nnext")
  let live = term.output_line(0).unwrap()
  term.resize(1, 12)
  assert_eq(term.history_length(), 1)
  assert_eq(term.length(), 2)
  let row = term.output_line(0).unwrap()
  assert_eq(row.key, live.key)
  assert_eq(row.text, "a😀b")
  assert_eq(row.spans.length(), 2)
  assert_eq(row.spans[0].end, 3)
  assert_true(
    row.spans[0].style.bold && row.spans[0].style.foreground is Indexed(1),
  )
  row.spans.clear()
  assert_eq(term.output_line(0).unwrap().spans.length(), 2)
  term.feed(b"\r\n\x1b[44mblue  \x1b[0m\r\nlast")
  assert_eq(term.transcript(), ["next", "blue", "last"])
  assert_eq(term.output_line(1).unwrap().text, "blue  ")
  let last = term.output_line(2).unwrap().key
  term.feed(b"\x1b[3J")
  assert_eq(term.first_key(), last)
  assert_eq(term.history_length(), 0)
  assert_true(term.output_line(-1) is None && term.output_line(1) is None)
  term.finish()
  stop()
  term.feed(b"x")
  assert_eq(calls.val, 5)
}

///|
test "byte budget evicts a contiguous prefix even if one multi-style row exceeds it" {
  for size in [-10, 0, 330] {
    let t = @terminal.Terminal::new(1, 12, scrollback=20, scrollback_bytes=size)
    t.feed(b"a\r\nb\r\nc\r\nd")
    assert_eq(t.history_length(), if size > 0 { 2 } else { 0 })
    t.feed(b"\x1b[31me\x1b[32mf\x1b[0m\r\ng")
    assert_eq(t.history_length(), 0)
    assert_eq(t.first_key(), 5UL)
    t.feed(b"\r\nh")
    assert_eq(t.transcript(), if size > 0 { ["g", "h"] } else { ["h"] })
  }
}

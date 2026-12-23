///|
test "P1-9 erase in line preserves cursor and discards stale progress" {
  for
    pair in [
      ("compiling very long\r\u001b[Kdone", "done"),
      ("downloading 100%\u001b[2K\rdone", "done"),
      ("abc\u001b[2Kx", "   x"),
      ("abcd\rA\u001b[1K", "  cd"),
      ("abcdef\rAB\u001b[0K", "AB"),
    ] {
    let b = @terminal.LogBuffer::new()
    b.append_text(pair.0)
    assert_eq(b.line(0).unwrap().text, pair.1)
  }
}

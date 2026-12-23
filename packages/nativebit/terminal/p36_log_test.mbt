///|
fn check_stream(log : @terminal.LogBuffer) -> Unit raise {
  log.finish()
  assert_eq(log.length(), 2)
  let line = log.line(0).unwrap()
  assert_eq(line.text, "A界😀Z")
  assert_eq(line.spans.map(s => (s.start, s.end)), [(0, 1), (1, 4), (4, 5)])
  let style = line.spans[1].style
  assert_true(
    style.bold && style.italic && style.underline && style.strikethrough,
  )
  assert_eq(style.foreground, @terminal.Rgb(4, 5, 6))
  assert_eq(style.background, @terminal.Indexed(123))
  assert_eq(line.spans[0].style, line.spans[2].style)
  assert_eq(log.line(1).unwrap().text, "100%")
}

///|
test "P36 split ANSI, UTF-8 and OSC at every byte boundary" {
  let input = @utf8.encode(
    "A\u{1b}[1;3;4;9;38;2;4;5;6;48;5;123m界😀\u{1b}[0mZ\r\n" +
    "\u{1b}]0;hidden\u{1b}\\000%\r10x\u{8}0%\u{1b}[2J",
  )
  for i in 0..<=input.length() {
    let log = @terminal.LogBuffer::new()
    log.append(input[:i].to_owned())
    log.append(input[i:].to_owned())
    check_stream(log)
  }
  let single = @terminal.LogBuffer::new()
  for i in 0..<input.length() {
    single.append(input[i:i + 1].to_owned())
  }
  check_stream(single)
}

///|
test "P36 ring eviction includes the active line and keeps stable keys" {
  let log = @terminal.LogBuffer::new(line_limit=3, max_columns=4)
  log.append_text("one\ntwo\n\n")
  assert_eq(log.first_key(), 1UL)
  log.append_text("three")
  assert_eq(log.length(), 3)
  assert_eq(log.first_key(), 2UL)
  assert_eq(log.line(0).unwrap().text, "two")
  assert_eq(log.line(1).unwrap().text, "")
  let active = log.line(2).unwrap()
  assert_eq((active.key, active.text), (4UL, "thre"))
  log.append_text("\r\u{1b}[31mF\n")
  assert_eq(active.text, "thre")
  assert_eq(log.first_key(), 2UL)
  let committed = log.line(2).unwrap()
  assert_eq((committed.key, committed.text), (4UL, "Fhre"))
  assert_eq(committed.spans[0].style.foreground, @terminal.Indexed(1))
  assert_eq(committed.spans[1].style.foreground, @terminal.Default)
  log.append_text("5\n6\n7\n8\n9")
  assert_eq(log.first_key(), 7UL)
  for i in 0..<3 {
    let line = log.line(i).unwrap()
    assert_eq(line.key, 7UL + i.to_uint64())
    assert_eq(line.text, (i + 7).to_string())
  }
  assert_true(log.line(-1) is None && log.line(3) is None)
}

///|
test "P36 log flushes incomplete UTF-8 once and detaches subscriptions" {
  let log = @terminal.LogBuffer::new()
  let mut calls = 0
  let unsubscribe = log.subscribe(() => calls += 1)
  log.append(b"a\tb\xe2\x82")
  assert_eq(log.line(0).unwrap().text, "a       b")
  assert_eq(calls, 1)
  unsubscribe()
  log.finish()
  log.finish()
  assert_eq(log.line(0).unwrap().text, "a       b�")
  log.append_text("\n")
  assert_eq(calls, 1)
}

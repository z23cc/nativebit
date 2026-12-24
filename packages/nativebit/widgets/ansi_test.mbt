///|
test "clear drops selection and hits, preserves subscribers and never reuses a partial line" {
  let f = fx()
  let b = @terminal.LogBuffer::new()
  let extra = f.scope.signal(false)
  b.append_text("ok\nskip\nok too\n\u001b[31mok skip")
  let v = f.ui.log_view(
    f.scope,
    f.root,
    2UL,
    b,
    viewport_h=120.0,
    filter=() => "ok",
    include_line=line => extra.get() || !line.text.contains("skip"),
  )
  f.frame()
  assert_eq(v.finder.plain_text(), "ok\nok too")
  extra.set(true)
  f.frame()
  assert_eq(v.finder.plain_text(), "ok\nok too\nok skip")
  v.finder.find("ok")
  assert_eq(v.finder.matches().length(), 3)
  assert_true(
    v.pane.region.select({ key: 4UL, offset: 0, }, { key: 4UL, offset: 2, }),
  )
  b.append(b"\x1b[3")
  b.clear()
  f.frame()
  assert_true(!v.pane.region.has_selection())
  assert_true(v.finder.matches().is_empty())
  assert_eq(b.length(), 0)
  b.append_text("ok")
  f.frame()
  assert_eq(v.finder.plain_text(), "ok")
  let line = b.line(0).unwrap()
  assert_true(line.key > 4UL)
  assert_true(line.spans[0].style.foreground is Default)
  b.append(b"\xe2")
  b.clear()
  b.append_text("ok")
  assert_eq(b.line(0).unwrap().text, "ok")
}

///|
test "an invalid title with nested parentheses leaves following prose visible" {
  let s = @markdown.Stream::new()
  s.update("[a](foo (nested")
  assert_eq(dump(s.blocks()), "p[{:a}]")
  let source = "[a](foo (nested (round))) rest"
  s.update(source)
  assert_eq(dump(s.blocks()), dump(@markdown.parse(source).blocks))
}

///|
test "a negative block start reads from the beginning" {
  let s = @markdown.Stream::new()
  s.update("one\n\ntwo\n\nthree\n\nfour")
  assert_eq(dump(s.blocks(start=-1)), dump(s.blocks(start=0)))
}

///|
test "line-local AX break updates match full maps when joining and splitting lines" {
  let mut old : AxText? = None
  for
    text in [
      "", "a\nb\nc", "a\n👨‍👩‍👧‍👦b\nc", "a👨‍👩‍👧‍👦b\nc",
      "a\r\nb\nc", "a\r\né\nc", "a\r\né\n", "a\r\né", "a", "",
    ] {
    let (marks, splice) = ax_breaks(text, old)
    assert_eq(marks, ax_breaks(text, None).0)
    if old is Some(prior) {
      let (a, removed, inserted) = splice
      assert_eq(prior.value.length() - removed + inserted, text.length())
      assert_eq(prior.value[:a], text[:a])
      assert_eq(prior.value[a + removed:], text[a + inserted:])
    }
    old = Some({
      id: 1UL,
      value: text,
      marks,
      splice,
      lines: [],
      boxes: [],
      focus: 0,
      upstream: false,
    })
  }
}

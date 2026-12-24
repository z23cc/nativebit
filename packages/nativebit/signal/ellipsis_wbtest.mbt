///|
test "path shortening never separates a joined emoji, combining mark or flag" {
  for cluster in ["👩🏽‍💻", "a\u{301}", "🇲🇽"] {
    let count = (s : String) => {
      let mut n = 0
      let mut i = 0
      while i < s.length() {
        i = @graphemes.next_boundary(s, i)
        n += 1
      }
      n <= 4
    }
    let text = cluster + "ab" + cluster + "."
    assert_eq(fit_label(text, Start, count), "…b" + cluster + ".")
    assert_eq(fit_label(text, Middle, count), cluster + "…" + cluster + ".")
    assert_eq(fit_label(text, End, count), cluster + "ab…")
    assert_eq(fit_label(text, End, _ => false), "")
    assert_eq(fit_label(text, End, _ => true), text)
  }
}

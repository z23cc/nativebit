///|
test "smart punctuation pure cases" {
  let q = @graphemes.SmartQuotes::english()
  assert_eq(@graphemes.smart_punctuate("", "\"", q), Some((0, "“")))
  assert_eq(@graphemes.smart_punctuate("say ", "\"", q), Some((0, "“")))
  assert_eq(@graphemes.smart_punctuate("say \"hi", "\"", q), Some((0, "”")))
  assert_eq(@graphemes.smart_punctuate("don", "'", q), Some((0, "’")))
  assert_eq(@graphemes.smart_punctuate("", "'", q), Some((0, "‘")))
  assert_eq(@graphemes.smart_punctuate("a-", "-", q), Some((1, "–")))
  assert_eq(@graphemes.smart_punctuate("a–", "-", q), Some((1, "—")))
  assert_eq(@graphemes.smart_punctuate("a", "-", q), None)
  assert_eq(@graphemes.smart_punctuate("wait..", ".", q), Some((2, "…")))
  assert_eq(@graphemes.smart_punctuate("wait.", ".", q), None)
  assert_eq(@graphemes.smart_punctuate("word ", " ", q), Some((1, ". ")))
  assert_eq(@graphemes.smart_punctuate("word  ", " ", q), None)
  assert_eq(@graphemes.smart_punctuate("end. ", " ", q), None)
  assert_eq(@graphemes.smart_punctuate("Hello! ", " ", q), None)
  assert_eq(@graphemes.smart_punctuate("Wait\u{2026} ", " ", q), None)
  assert_eq(@graphemes.smart_punctuate("(see ) ", " ", q), Some((1, ". ")))
  assert_eq(@graphemes.smart_punctuate("", "x", q), None)
  assert_eq(@graphemes.smart_punctuate("", "--", q), None)
}

///|
test "quotes balance in CJK and double spaces end only words" {
  let q = @graphemes.SmartQuotes::english()
  let type_one = (s : String, ch : String) => {
    @graphemes.smart_punctuate(s, ch, q)
  }
  assert_eq(type_one("他说", "\""), Some((0, "“")))
  assert_eq(type_one("他说“你好", "\""), Some((0, "”")))
  assert_eq(type_one("中", "'"), Some((0, "‘")))
  assert_eq(type_one("中‘文", "'"), Some((0, "’")))
  assert_eq(type_one("Don’t 说", "'"), Some((0, "‘")))
  for c in "“‘«‹„‚\u{202F}" {
    assert_eq(type_one(c.to_string(), "'"), Some((0, "‘")))
  }
  for c in "。你！،—🙂・“‘" {
    assert_eq(type_one(c.to_string() + " ", " "), None)
  }
  for c in "éβяשع7)’" {
    assert_eq(type_one(c.to_string() + " ", " "), Some((1, ". ")))
  }
}

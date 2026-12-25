///|
test "smart punctuation pure cases" {
  let q = @signal.SmartQuotes::english()
  assert_eq(@signal.smart_punctuate("", "\"", q), Some((0, "“")))
  assert_eq(@signal.smart_punctuate("say ", "\"", q), Some((0, "“")))
  assert_eq(@signal.smart_punctuate("say \"hi", "\"", q), Some((0, "”")))
  assert_eq(@signal.smart_punctuate("don", "'", q), Some((0, "’")))
  assert_eq(@signal.smart_punctuate("", "'", q), Some((0, "‘")))
  assert_eq(@signal.smart_punctuate("a-", "-", q), Some((1, "–")))
  assert_eq(@signal.smart_punctuate("a–", "-", q), Some((1, "—")))
  assert_eq(@signal.smart_punctuate("a", "-", q), None)
  assert_eq(@signal.smart_punctuate("wait..", ".", q), Some((2, "…")))
  assert_eq(@signal.smart_punctuate("wait.", ".", q), None)
  assert_eq(@signal.smart_punctuate("word ", " ", q), Some((1, ". ")))
  assert_eq(@signal.smart_punctuate("word  ", " ", q), None)
  assert_eq(@signal.smart_punctuate("end. ", " ", q), None)
  assert_eq(@signal.smart_punctuate("Hello! ", " ", q), None)
  assert_eq(@signal.smart_punctuate("Wait\u{2026} ", " ", q), None)
  assert_eq(@signal.smart_punctuate("(see ) ", " ", q), Some((1, ". ")))
  assert_eq(@signal.smart_punctuate("", "x", q), None)
  assert_eq(@signal.smart_punctuate("", "--", q), None)
}

///|
test "smart punctuation types, undoes the replacement first, and skips composition" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let buffer = @signal.TextBuffer::new(scope)
  buffer.set_smart_punctuation(Some(@signal.SmartQuotes::english()))
  let type_all = (s : String) => {
    for c in s {
      buffer.insert_text(c.to_string()) |> ignore
    }
  }
  type_all("say \"hi\" -- wait... done ")
  assert_eq(buffer.text(), "say “hi” – wait… done ")
  // Typing one more space replaces the pair with ". "; the first undo
  // takes back only that replacement and shows the spaces as typed.
  type_all(" ")
  assert_eq(buffer.text(), "say “hi” – wait… done. ")
  // The replacement is its own history step: undo takes it back first.
  assert_true(buffer.undo())
  assert_eq(buffer.text(), "say “hi” – wait… done ")
  assert_true(buffer.redo())
  assert_eq(buffer.text(), "say “hi” – wait… done. ")
  // Composition is never converted.
  buffer.set_marked(" \"") |> ignore
  assert_true(buffer.is_composing())
  buffer.commit(" \"") |> ignore
  assert_true(buffer.text().has_suffix(" \""))
}

///|
test "smart punctuation respects the field filter and length limit" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let digits = @signal.TextBuffer::new(
    scope,
    filter={
      max_utf16_len: 1024,
      allow: AsciiDigitsAndDot,
      drop_rejected: true,
    },
  )
  digits.set_smart_punctuation(Some(@signal.SmartQuotes::english()))
  for c in "12..." {
    digits.insert_text(c.to_string()) |> ignore
  }
  // The filter refuses the ellipsis, so the dots stay as typed.
  assert_eq(digits.text(), "12...")
  // French opening quotes grow the text (quote plus narrow space), so a
  // length limit that the typed character fits refuses the replacement.
  let short = @signal.TextBuffer::new(
    scope,
    filter={
      max_utf16_len: 3,
      allow: NoControl,
      drop_rejected: true,
    },
  )
  short.set_smart_punctuation(
    Some(@signal.SmartQuotes::new("«\u{202F}", "\u{202F}»", "‹", "›")),
  )
  for c in "ab\"" {
    short.insert_text(c.to_string()) |> ignore
  }
  assert_eq(short.text(), "ab\"")
}

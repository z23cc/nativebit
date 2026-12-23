///|
test "text splits into the characters a reader counts" {
  let cases : Array[(String, Array[String])] = [
    ("", []),
    ("$1,204", ["$", "1", ",", "2", "0", "4"]),
    ("e\u{301}x\u{20DD}", ["e\u{301}", "x\u{20DD}"]),
    ("\u{301}a", ["\u{301}", "a"]),
    (
      "👍🏾👩‍💻❤️1️⃣",
      ["👍🏾", "👩‍💻", "❤️", "1️⃣"],
    ),
    ("👨‍👩‍👧‍👦0", ["👨‍👩‍👧‍👦", "0"]),
    ("🇫🇷🇩🇪🇯", ["🇫🇷", "🇩🇪", "🇯"]),
    ("🏴󠁧󠁢󠁷󠁬󠁳󠁿5", ["🏴󠁧󠁢󠁷󠁬󠁳󠁿", "5"]),
    ("a\u{200D}b", ["a\u{200D}", "b"]),
    ("각가\u{11A8}한글", ["각", "가\u{11A8}", "한", "글"]),
    (
      "\u{1100}\u{1161}\u{11A8}\u{1100}",
      ["\u{1100}\u{1161}\u{11A8}", "\u{1100}"],
    ),
    ("\r\n\n", ["\r\n", "\n"]),
    ("กำนี้", ["กำ", "นี้"]),
  ]
  for (text, parts) in cases {
    assert_eq(graphemes(text), parts)
    assert_eq(graphemes(text).join(""), text)
  }
}

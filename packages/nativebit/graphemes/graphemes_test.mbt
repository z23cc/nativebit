///|
/// The text of a line of the test data, and its boundaries.
fn read_case(line : String) -> (String, Array[Int32]) {
  let text = StringBuilder()
  let bounds = []
  let mut length = 0
  for part in line.split(" ") {
    match part {
      "÷" => bounds.push(length)
      "×" => ()
      code => {
        let mut n = 0
        for digit in code {
          n = n * 16 +
            (match digit {
              '0'..<='9' => digit.to_int() - '0'.to_int()
              _ => digit.to_int() - 'A'.to_int() + 10
            })
        }
        text.write_char(n.unsafe_to_char())
        length += if n > 0xFFFF { 2 } else { 1 }
      }
    }
  }
  (text.to_string(), bounds)
}

///|
test "GraphemeBreakTest of Unicode 18.0, forward, backward and from any offset" {
  let mut cases = 0
  for line in break_tests.split("\n") {
    let (text, bounds) = read_case(line.to_owned())
    cases += 1
    let found = [0]
    while found[found.length() - 1] < text.length() {
      found.push(@graphemes.next_boundary(text, found[found.length() - 1]))
    }
    assert_eq(found, bounds, msg=line.to_owned())
    let back = [text.length()]
    while back[back.length() - 1] > 0 {
      back.push(@graphemes.prev_boundary(text, back[back.length() - 1]))
    }
    back.rev_in_place()
    assert_eq(back, bounds, msg=line.to_owned())
    for at in 0..<text.length() {
      assert_eq(
        @graphemes.next_boundary(text, at),
        bounds.iter().find_first(b => b > at).unwrap(),
        msg=line.to_owned(),
      )
      assert_eq(
        @graphemes.prev_boundary(text, at + 1),
        bounds.rev().iter().find_first(b => b <= at).unwrap(),
        msg=line.to_owned(),
      )
    }
  }
  assert_eq(cases, 853)
}

///|
test "offsets outside the text and lone surrogates" {
  assert_eq(@graphemes.next_boundary("", 0), 0)
  assert_eq(@graphemes.prev_boundary("", 0), 0)
  assert_eq(@graphemes.next_boundary("", -1), 0)
  assert_eq(@graphemes.prev_boundary("", 1), 0)
  assert_eq(@graphemes.next_boundary("ab", -5), 1)
  assert_eq(@graphemes.next_boundary("ab", 9), 2)
  assert_eq(@graphemes.prev_boundary("ab", 9), 1)
  assert_eq(@graphemes.prev_boundary("ab", -1), 0)
  let pair = "👍"
  let halves = pair.unsafe_substring(start=1, end=2) +
    pair.unsafe_substring(start=0, end=1)
  assert_eq(@graphemes.next_boundary(halves, 0), 1)
  assert_eq(@graphemes.next_boundary(halves, 1), 2)
  assert_eq(@graphemes.prev_boundary(halves, 2), 1)
}

///|
test "what a user takes for one character" {
  for
    text in [
      "é", "👨‍👩‍👧‍👦", "👍🏽", "🇩🇪", "❤️", "1️⃣",
      "한", "각", "क्षि", "ക്ഷ", "🏴󠁧󠁢󠁥󠁮󠁧󠁿",
      "\r\n",
    ] {
    assert_eq(@graphemes.next_boundary(text, 0), text.length(), msg=text)
    assert_eq(@graphemes.prev_boundary(text, text.length()), 0, msg=text)
  }
  // An object in the text stays one of its own.
  assert_eq(@graphemes.next_boundary("\u{FFFC}\u{301}a", 0), 1)
  assert_eq(@graphemes.prev_boundary("\u{FFFC}\u{200D}", 2), 1)
}

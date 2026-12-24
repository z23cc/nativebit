///|
/// The first boundary of an extended grapheme cluster after `offset`, or the end of `text`. A
/// cluster is what a reader takes for one character: UAX #29 of Unicode 18.0, tailored in one place.
/// U+FFFC stands for a picture or a formula in the text, so a mark behind it does not join it.
///
/// Offsets are UTF-16 code units. One outside the text counts as the nearest end, and one inside a
/// surrogate pair as the start of the pair. Half a pair alone is read as a letter is, so a mark
/// behind it belongs to it.
///
/// `offset` need not be a boundary: the rules see the text before it where they ask for it. That
/// is the flags right before a flag and the marks before a joined character, so a call is linear in
/// the cluster and in those.
pub fn next_boundary(text : String, offset : Int32) -> Int32 {
  let end = text.length()
  let mut at = if offset < 0 { 0 } else { offset }
  if at >= end {
    return end
  }
  if at > 0 && is_pair(text, at - 1) {
    at -= 1
  }
  let mut before = class_at(text, at)
  while true {
    at += if is_pair(text, at) { 2 } else { 1 }
    if at >= end {
      return end
    }
    let after = class_at(text, at)
    if breaks(text, at, before, after) {
      return at
    }
    before = after
  }
  end
}

///|
/// The last boundary before `offset`, or 0. An offset inside a surrogate pair counts as its end.
/// See `next_boundary`.
pub fn prev_boundary(text : String, offset : Int32) -> Int32 {
  let end = text.length()
  let mut at = if offset > end { end } else { offset }
  if at <= 0 {
    return 0
  }
  if is_pair(text, at - 1) {
    at += 1
  }
  at = start_before(text, at)
  let mut after = class_at(text, at)
  while at > 0 {
    let start = start_before(text, at)
    let before = class_at(text, start)
    if breaks(text, at, before, after) {
      break
    }
    at = start
    after = before
  }
  at
}

///|
/// Whether a surrogate pair begins at `i`.
fn is_pair(text : String, i : Int32) -> Bool {
  i + 1 < text.length() &&
  text.code_unit_at(i).to_int() is (0xD800..<0xDC00) &&
  text.code_unit_at(i + 1).to_int() is (0xDC00..<0xE000)
}

///|
/// Where the character that ends at `i > 0` starts.
fn start_before(text : String, i : Int32) -> Int32 {
  if i >= 2 && is_pair(text, i - 2) {
    i - 2
  } else {
    i - 1
  }
}

// What the rules need to know of a character: its grapheme cluster break, Indic conjunct break and
// extended pictographic properties in one. scripts/generate_graphemes.py has the same numbers in
// `CLASSES`, without the two for Hangul syllables, which are computed.

///|
const Other : Int32 = 0

///|
const Control : Int32 = 1

///|
const Cr : Int32 = 2

///|
const Lf : Int32 = 3

///|
/// Extend, also in a conjunct.
const Extend : Int32 = 4

///|
/// Extend that ends a conjunct: ZERO WIDTH NON-JOINER.
const NonJoiner : Int32 = 5

///|
const Zwj : Int32 = 6

///|
/// Extend that links consonants.
const Linker : Int32 = 7

///|
/// A letter that links the consonant after it.
const LinkerLetter : Int32 = 8

///|
const Consonant : Int32 = 9

///|
const SpacingMark : Int32 = 10

///|
const Prepend : Int32 = 11

///|
const Flag : Int32 = 12

///|
const HangulL : Int32 = 13

///|
const HangulV : Int32 = 14

///|
const HangulT : Int32 = 15

///|
const Picture : Int32 = 16

///|
const HangulLV : Int32 = 17

///|
const HangulLVT : Int32 = 18

///|
fn class_at(text : String, i : Int32) -> Int32 {
  let unit = text.code_unit_at(i).to_int()
  if is_pair(text, i) {
    let low = text.code_unit_at(i + 1).to_int()
    class_in_runs(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00))
  } else if unit is (0x20..<0x7F) || unit is (0x4E00..<0xA000) {
    Other
  } else if unit == 0xFFFC {
    Control
  } else if unit is (0xAC00..<=0xD7A3) {
    if (unit - 0xAC00) % 28 == 0 {
      HangulLV
    } else {
      HangulLVT
    }
  } else {
    class_in_runs(unit)
  }
}

///|
fn unpack_runs(n : Int32, bytes : Bytes) -> FixedArray[Int32] {
  let mut i = 0
  let mut base = 0
  FixedArray::makei(n, _ => {
    let mut v = 0
    let mut shift = 0
    while true {
      let b = bytes[i].to_int()
      i += 1
      v = v | ((b & 127) << shift)
      if b < 128 {
        break
      }
      shift += 7
    }
    let run = base + v
    base = run & -32
    run
  })
}

///|
fn class_in_runs(code : Int32) -> Int32 {
  let mut low = 0
  let mut high = runs.length() - 1
  while low < high {
    let mid = (low + high + 1) / 2
    if runs[mid] >> 5 <= code {
      low = mid
    } else {
      high = mid - 1
    }
  }
  runs[low] & 31
}

///|
/// Whether a cluster ends at `at`, between characters of the classes `before` and `after`.
fn breaks(text : String, at : Int32, before : Int32, after : Int32) -> Bool {
  match (before, after) {
    (Cr, Lf) => false
    (Control | Cr | Lf, _) | (_, Control | Cr | Lf) => true
    (HangulL, HangulL | HangulV | HangulLV | HangulLVT)
    | (HangulV | HangulLV, HangulV | HangulT)
    | (HangulT | HangulLVT, HangulT) => false
    (_, Extend | NonJoiner | Zwj | Linker | SpacingMark) => false
    (Prepend, _) => false
    (Extend | Zwj | Linker | LinkerLetter, Consonant) => {
      // GB9c: a linker, then any extenders.
      let start = skip_back(text, at, class => class is (Extend | Zwj))
      !(start > 0 &&
      class_at(text, start_before(text, start)) is (Linker | LinkerLetter))
    }
    (Zwj, Picture) => {
      // GB11: a picture, any extenders and one joiner.
      let start = skip_back(text, at - 1, class => {
        class is (Extend | NonJoiner | Linker)
      })
      !(start > 0 && class_at(text, start_before(text, start)) is Picture)
    }
    (Flag, Flag) => {
      // GB12 and GB13: flags pair up from the first of them.
      let start = skip_back(text, at, class => class is Flag)
      (at - start) / 2 % 2 == 0
    }
    _ => true
  }
}

///|
/// The start of the characters before `at` whose classes pass.
fn skip_back(text : String, at : Int32, passes : (Int32) -> Bool) -> Int32 {
  let mut at = at
  while at > 0 {
    let start = start_before(text, at)
    guard passes(class_at(text, start)) else { break }
    at = start
  }
  at
}

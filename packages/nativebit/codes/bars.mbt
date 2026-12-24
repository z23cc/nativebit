///|
/// A one-dimensional code as modules: true is a bar, false a space, one
/// module wide each. Draw a quiet zone around it (ten modules at the
/// sides for Code 128, nine for EAN) in the background colour.
#derive(Eq)
pub struct Bars {
  modules : FixedArray[Bool]
}

///|
pub fn Bars::length(self : Bars) -> Int32 {
  self.modules.length()
}

///|
pub fn Bars::at(self : Bars, i : Int32) -> Bool {
  self.modules[i]
}

///|
/// Appends `len` modules of `bits` (characters '1' and '0') from `offset`.
fn push_modules(
  modules : Array[Bool],
  bits : String,
  offset : Int32,
  len : Int32,
) -> Unit {
  let chars : Array[Char] = []
  for c in bits {
    chars.push(c)
  }
  for i in 0..<len {
    modules.push(chars[offset + i] == '1')
  }
}

///|
/// The 106 Code 128 patterns of eleven modules, in value order.
let code128_patterns : String = "11011001100110011011001100110011010010011000100100011001000100110010011001000100110001001000110010011001001000110010001001100010010010110011100100110111001001100111010111001100100111011001001110011011001110010110010111001100100111011011100100110011101001110110111011101001100111001011001110010011011101100100111001101001110011001011011011000110110001101100011011010100011000100010110001000100011010110001000100011010001000110001011010001000110001010001100010001010110111000101100011101000110111010111011000101110001101000111011011101110110110100011101100010111011011101000110111000101101110111011101011000111010001101110001011011101101000111011000101110001101011101111010110010000101111000101010100110000101000011001001011000010010000110100001011001000010011010110010000101100001001001101000010011000010100001101001000011001011000010010110010100001111011101011000010100100011110101010011110010010111100100100111101011110010010011110100100111100101111010010011110010100111100100101101101111011011110110111101101101010111100010100011110100010111101011110100010111100010111101010001111010001010111011110101111011101110101111011110101110110100001001101001000011010011100"

///|
/// Encodes `text` as Code 128, switching between set B (printable ASCII)
/// and set C (digit pairs) wherever pairs shorten the code. Raises
/// `CodeError` for characters outside printable ASCII and for empty text.
pub fn code128(text : String) -> Bars raise CodeError {
  let chars : Array[Char] = []
  for c in text {
    if c < ' ' || c > '~' {
      raise BadChar("code 128 here takes printable ASCII")
    }
    chars.push(c)
  }
  guard chars.length() > 0 else { raise BadChar("empty text") }
  let digit = (i : Int32) => chars[i] >= '0' && chars[i] <= '9'
  let run_at = (from : Int32) => {
    let mut n = 0
    while from + n < chars.length() && digit(from + n) {
      n += 1
    }
    n
  }
  let values : Array[Int32] = []
  let head = run_at(0)
  let mut in_c = head >= 4 ||
    (head >= 2 && head == chars.length() && head % 2 == 0)
  values.push(if in_c { 105 } else { 104 })
  let mut i = 0
  while i < chars.length() {
    let run = run_at(i)
    if in_c {
      if run >= 2 {
        values.push((chars[i].to_int() - 48) * 10 + chars[i + 1].to_int() - 48)
        i += 2
      } else {
        values.push(100) // switch to B
        in_c = false
      }
      continue
    }
    if run >= 4 || (run >= 2 && i + run == chars.length() && run % 2 == 0) {
      if run % 2 == 1 {
        values.push(chars[i].to_int() - 32)
        i += 1
      }
      values.push(99) // switch to C
      in_c = true
      continue
    }
    values.push(chars[i].to_int() - 32)
    i += 1
  }
  let mut check = values[0]
  for j in 1..<values.length() {
    check += j * values[j]
  }
  values.push(check % 103)
  let modules : Array[Bool] = []
  for v in values {
    push_modules(modules, code128_patterns, v * 11, 11)
  }
  push_modules(modules, "1100011101011", 0, 13)
  { modules: FixedArray::from_array(modules), }
}

///|
/// The seven-module left-hand patterns of EAN digits, odd parity.
let ean_left_odd : FixedArray[String] = [
  "0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011",
  "0110111", "0001011",
]

///|
/// Which left-hand digits use odd (L) or even (G) parity, by first digit.
let ean_parity : FixedArray[String] = [
  "LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG",
  "LGLGGL", "LGGLGL",
]

///|
/// The pattern of one digit: L as tabled, R the complement of L, G the
/// reverse of R.
fn ean_pattern(digit : Int32, kind : Char) -> String {
  let left : Array[Char] = []
  for c in ean_left_odd[digit] {
    left.push(c)
  }
  let chars : Array[Char] = []
  for i in 0..<7 {
    chars.push(
      match kind {
        'L' => left[i]
        'R' => if left[i] == '1' { '0' } else { '1' }
        _ => if left[6 - i] == '1' { '0' } else { '1' }
      },
    )
  }
  let mut s = ""
  for c in chars {
    s = s + (if c == '1' { "1" } else { "0" })
  }
  s
}

///|
fn parse_digits(
  text : String,
  want : Array[Int32],
) -> Array[Int32] raise CodeError {
  let out : Array[Int32] = []
  for c in text {
    if c < '0' || c > '9' {
      raise BadChar("only digits fit an EAN or UPC code")
    }
    out.push(c.to_int() - 48)
  }
  let mut ok = false
  for w in want {
    if out.length() == w {
      ok = true
    }
  }
  guard ok else { raise BadChar("wrong number of digits") }
  out
}

///|
fn ean13_modules(digits : Array[Int32]) -> Bars {
  let modules : Array[Bool] = []
  let parity : Array[Char] = []
  for c in ean_parity[digits[0]] {
    parity.push(c)
  }
  push_modules(modules, "101", 0, 3)
  for i in 1..<=6 {
    let p = ean_pattern(digits[i], parity[i - 1])
    push_modules(modules, p, 0, 7)
  }
  push_modules(modules, "01010", 0, 5)
  for i in 7..<=12 {
    let p = ean_pattern(digits[i], 'R')
    push_modules(modules, p, 0, 7)
  }
  push_modules(modules, "101", 0, 3)
  { modules: FixedArray::from_array(modules), }
}

///|
/// Encodes EAN-13. Give twelve digits and the check digit is computed,
/// or all thirteen and it is verified. Raises `CodeError` otherwise.
pub fn ean13(text : String) -> Bars raise CodeError {
  let digits = parse_digits(text, [12, 13])
  let mut sum = 0
  for i in 0..<12 {
    sum += digits[i] * (if i % 2 == 0 { 1 } else { 3 })
  }
  let check = (10 - sum % 10) % 10
  if digits.length() == 12 {
    digits.push(check)
  } else if digits[12] != check {
    raise BadChar("check digit does not match")
  }
  ean13_modules(digits)
}

///|
/// Encodes UPC-A. Give eleven digits and the check digit is computed,
/// or all twelve and it is verified. Raises `CodeError` otherwise.
pub fn upca(text : String) -> Bars raise CodeError {
  let digits = parse_digits(text, [11, 12])
  let mut sum = 0
  for i in 0..<11 {
    sum += digits[i] * (if i % 2 == 0 { 3 } else { 1 })
  }
  let check = (10 - sum % 10) % 10
  if digits.length() == 11 {
    digits.push(check)
  } else if digits[11] != check {
    raise BadChar("check digit does not match")
  }
  let full : Array[Int32] = [0]
  for d in digits {
    full.push(d)
  }
  ean13_modules(full)
}

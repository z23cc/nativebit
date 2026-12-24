///|
/// The exact decimal number `coef / 10^scale`, with `scale >= 0`. Rounding and limits work on what
/// a number looks like in text, which a `Double` holds only nearly.
priv struct Decimal {
  coef : BigInt
  scale : Int32
}

///|
fn ten_to(n : Int32) -> BigInt {
  10N.pow(BigInt::from_int(n))
}

///|
/// The number `text` spells: an optional sign, digits and at most one decimal point, in ASCII or
/// full-width forms. A comma is refused, since it groups digits in one locale and starts the
/// decimals in another. `exponent` also takes the `e+21` of `Double::to_string`.
fn Decimal::parse(text : String, exponent~ : Bool = false) -> Decimal? {
  let digits = StringBuilder()
  let mut some = false
  let mut started = false
  let mut negative = false
  let mut point = false
  let mut scale = 0
  // The exponent: its sign, 0 before there is one, and its size.
  let mut power_sign = 0
  let mut power = 0
  for c in trim_spaces(text) {
    let c = digit_form(c)
    match c {
      '0'..<='9' =>
        if power_sign != 0 {
          power = power * 10 + (c.to_int() - '0'.to_int())
        } else {
          digits.write_char(c)
          some = true
          if point {
            scale += 1
          }
        }
      '.' if !point && power_sign == 0 => point = true
      '-' | '+' if !started => negative = c == '-'
      'e' if exponent && power_sign == 0 => power_sign = 1
      '-' if power_sign == 1 && power == 0 => power_sign = -1
      '+' if power_sign == 1 && power == 0 => ()
      _ => return None
    }
    started = true
  }
  guard some else { return None }
  let coef = @string.parse_bigint(digits.to_string()) catch { _ => return None }
  let coef = if negative { -coef } else { coef }
  let scale = scale - power_sign * power
  Some(
    if scale < 0 {
      { coef: coef * ten_to(-scale), scale: 0, }
    } else {
      { coef, scale, }
    },
  )
}

///|
/// The shortest decimal that reads back as `v`; `None` for NaN and the infinities.
fn Decimal::of(v : Double) -> Decimal? {
  if v.is_nan() || v.is_inf() {
    None
  } else {
    Decimal::parse(v.to_string(), exponent=true)
  }
}

///|
/// Plain notation, with all `scale` decimals.
fn Decimal::text(self : Decimal) -> String {
  let sign = if self.coef < 0N { "-" } else { "" }
  let digits = self.coef.abs().to_string()
  guard self.scale > 0 else { return sign + digits }
  let digits = "0".repeat((self.scale + 1 - digits.length()).max(0)) + digits
  let whole = digits.length() - self.scale
  sign + digits[:whole].to_owned() + "." + digits[whole:].to_owned()
}

///|
/// The nearest `Double`; `None` when that is not finite.
fn Decimal::to_double(self : Decimal) -> Double? {
  let v = @string.parse_double(self.text()) catch { _ => return None }
  if v.is_inf() || v.is_nan() {
    None
  } else {
    Some(v)
  }
}

///|
/// How a decimal loses digits: to the nearest, a tie away from zero, or never past the value.
priv enum DecimalRound {
  Nearest
  Down
  Up
}

///|
/// The same number, or the one `how` picks, with exactly `scale` decimals.
fn Decimal::round(self : Decimal, scale : Int32, how : DecimalRound) -> Decimal {
  if scale >= self.scale {
    return { coef: self.coef * ten_to(scale - self.scale), scale, }
  }
  let unit = ten_to(self.scale - scale)
  let negative = self.coef < 0N
  let size = self.coef.abs()
  let rest = size % unit
  let away = match how {
    Nearest => rest * 2N >= unit
    Down => negative && !rest.is_zero()
    Up => !negative && !rest.is_zero()
  }
  let size = size / unit + (if away { 1N } else { 0N })
  { coef: if negative { -size } else { size }, scale, }
}

///|
/// Without the zeros at the end of its decimals.
fn Decimal::trimmed(self : Decimal) -> Decimal {
  let mut at = self
  while at.scale > 0 && (at.coef % 10N).is_zero() {
    at = { coef: at.coef / 10N, scale: at.scale - 1, }
  }
  at
}

///|
/// `self + n * other`.
fn Decimal::plus(self : Decimal, n : Int32, other : Decimal) -> Decimal {
  let scale = self.scale.max(other.scale)
  {
    coef: self.round(scale, Nearest).coef +
    other.round(scale, Nearest).coef * BigInt::from_int(n),
    scale,
  }
}

///|
impl Eq for Decimal with fn equal(self, other) {
  Compare::compare(self, other) == 0
}

///|
impl Compare for Decimal with fn compare(self, other) {
  let scale = self.scale.max(other.scale)
  self.round(scale, Nearest).coef.compare(other.round(scale, Nearest).coef)
}

///|
fn digit_form(c : Char) -> Char {
  let code = c.to_int()
  if code >= 0x660 && code <= 0x669 {
    return (code - 0x660 + 48).unsafe_to_char()
  }
  if code >= 0xFF01 && code <= 0xFF5E {
    (code - 0xFEE0).unsafe_to_char()
  } else if c == '。' {
    '.'
  } else if c is ('−' | '﹣') {
    '-'
  } else {
    c
  }
}

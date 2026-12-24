///|
test "ean13 computes and verifies the check digit" {
  let bars = @codes.ean13("590123412345")
  assert_eq(bars.length(), 95)
  assert_true(bars.at(0) && !bars.at(1) && bars.at(2))
  ignore(@codes.ean13("5901234123457"))
  let bad = try {
    ignore(@codes.ean13("5901234123458"))
    false
  } catch {
    BadChar(_) => true
    _ => false
  }
  assert_true(bad)
}

///|
test "upca computes its check digit" {
  let bars = @codes.upca("03600029145")
  assert_eq(bars.length(), 95)
  ignore(@codes.upca("036000291452"))
}

///|
test "code128 encodes text and digit pairs" {
  let plain = @codes.code128("ABC")
  // Start B, three letters, check, stop.
  assert_eq(plain.length(), 11 * 5 + 13)
  let pairs = @codes.code128("123456")
  // Start C, three pairs, check, stop.
  assert_eq(pairs.length(), 11 * 5 + 13)
  let mixed = @codes.code128("AB123456CD")
  // Start B, two letters, to C, three pairs, to B, two letters, check.
  assert_eq(mixed.length(), 11 * 11 + 13)
}

///|
test "wrong characters are errors with a reason" {
  let bad = try {
    ignore(@codes.code128("café"))
    false
  } catch {
    BadChar(_) => true
    _ => false
  }
  assert_true(bad)
  let short = try {
    ignore(@codes.ean13("123"))
    false
  } catch {
    BadChar(_) => true
    _ => false
  }
  assert_true(short)
}

///|
// Two explicit transitions in 2026, then recurring US rules.
let fixture : Bytes = b"\x54\x5a\x69\x66\x32\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x00\x00\x02\x00\x00\x00\x08\x69\xad\x1e\x70\x6a\xe6\xd5\x60\x01\x00\xff\xff\xb9\xb0\x00\x00\xff\xff\xc7\xc0\x01\x04\x45\x53\x54\x00\x45\x44\x54\x00\x54\x5a\x69\x66\x32\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x00\x00\x02\x00\x00\x00\x08\x00\x00\x00\x00\x69\xad\x1e\x70\x00\x00\x00\x00\x6a\xe6\xd5\x60\x01\x00\xff\xff\xb9\xb0\x00\x00\xff\xff\xc7\xc0\x01\x04\x45\x53\x54\x00\x45\x44\x54\x00\x0a\x45\x53\x54\x35\x45\x44\x54\x2c\x4d\x33\x2e\x32\x2e\x30\x2c\x4d\x31\x31\x2e\x31\x2e\x30\x0a"

///|
test "untrusted zone names and every truncated prefix" {
  for
    s in [
      "", ".", "..", "/etc/passwd", "a/../b", "a//b", "a/", "C:/file", "a\\b", "a\u0000b",
      "é",
    ] {
    assert_false(@zone.valid_name(s))
  }
  assert_true(@zone.valid_name("Etc/GMT+11"))
  for i in 0..<fixture.length() {
    assert_true(
      (Ok(@zone.parse(fixture[:i].to_owned())) catch { e => Err(e) }) is Err(_),
    )
  }
  for i in [32, 36, 40, 106, 110, 114, 134, 141] {
    let bad = Bytes::makei(fixture.length(), j => {
      if j == i {
        255
      } else {
        fixture[j]
      }
    })
    assert_true((Ok(@zone.parse(bad)) catch { e => Err(e) }) is Err(_))
  }
}

///|
test "16 UTC in winter and summer, gap and repeated hour" {
  let ny = @zone.parse(fixture)
  for t in [1767283200L, 2524665600L] {
    assert_eq(ny.at(t).civil.time.hour, 11)
  }
  for t in [1782921600L, 2540304000L] {
    assert_eq(ny.at(t).civil.time.hour, 12)
  }
  let repeated = ny.at(1793511000L).civil
  assert_eq(repeated.time.hour, 1)
  assert_true(ny.resolve(repeated) is Fold(1793511000L, 1793514600L))
  let gap : @widgets.CalendarDateTime = {
    date: @widgets.CalendarDate::new(2026, 3, 8).unwrap(),
    time: @widgets.TimeOfDay::new(2, 30).unwrap(),
  }
  assert_true(ny.resolve(gap) is Gap)
  assert_eq(ny.at(-1L).civil.date.iso(), "1969-12-31")
  assert_true(
    (Ok(ny.at(9223372036854775807L)) catch { e => Err(e) })
    is Err(@zone.OutOfRange),
  )
}

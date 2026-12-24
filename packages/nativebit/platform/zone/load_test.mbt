///|
test "system database resolves aliases, rejects unknown zones and paths" {
  assert_true(
    (Ok(@zone.load("../etc")) catch { e => Err(e) }) is Err(@api.InvalidName),
  )
  assert_true(
    (Ok(@zone.load("Bogus/Unknown")) catch { e => Err(e) })
    is Err(@api.UnknownZone),
  )
  let z = @zone.load("America/New_York")
  for t in [-1L, 1767283200L, 1782921600L, 2540304000L] {
    assert_true(z.resolve(z.at(t).civil) is Unique(x) && x == t)
  }
  assert_eq(@zone.load("UTC").at(0L).offset_seconds, 0)
}

///|
test "200 instant conversions on one loaded zone" (b : @bench.T) {
  let ny = @zone.load("America/New_York")
  b.bench(fn() {
    for i in 0..<200 {
      b.keep(ny.at(1767283200L + 3600L * i.to_int64()) catch { _ => panic() })
    }
  })
}

///|
test "accepting a retried frame staged before the smoke result does not pass" {
  let probe : SmokeProbe = { staged: false, presented: false, }
  probe.observe(false, Frame(Staged(1), Some(Retry)))
  assert_false(probe.staged)
  probe.observe(true, Frame(HeldForRetry, Some(Accepted)))
  assert_false(probe.presented)
}

///|
test "a ready smoke frame passes on immediate acceptance" {
  let probe : SmokeProbe = { staged: false, presented: false, }
  probe.observe(true, Frame(Staged(1), Some(Accepted)))
  assert_true(probe.presented)
}

///|
test "a ready smoke frame passes when its retry is accepted" {
  let probe : SmokeProbe = { staged: false, presented: false, }
  probe.observe(true, Frame(Staged(1), Some(Retry)))
  assert_true(probe.staged)
  assert_false(probe.presented)
  probe.observe(true, Frame(HeldForRetry, Some(Accepted)))
  assert_true(probe.presented)
}

///|
test "staging a frame without the smoke result clears the earlier ready flag" {
  let probe : SmokeProbe = { staged: false, presented: false, }
  probe.observe(true, Frame(Staged(1), Some(Retry)))
  assert_true(probe.staged)
  probe.observe(false, Frame(Staged(2), Some(Retry)))
  assert_false(probe.staged)
  probe.observe(true, Frame(HeldForRetry, Some(Accepted)))
  assert_false(probe.presented)
}

///|
test "mute gates alerts, recording and replay keep time and host failure" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let calls = Ref(0)
  let saved = []
  let clock = Ref(1UL)
  let a = @sound.Audio::new(
    sc,
    port=@sound.Port::new(() => {
      calls.val += 1
      Err(Unsupported)
    }),
    now_ns=() => clock.val,
    record=e => saved.push(e),
  )
  a.mute(true)
  assert_true(a.muted())
  assert_true(a.alert() is Err(Muted))
  assert_eq(calls.val, 0)
  clock.val = 20UL
  a.mute(false)
  assert_true(a.alert() is Err(Unsupported))
  assert_eq(calls.val, 1)
  assert_eq(saved.length(), 4)
  clock.val = 1UL
  let b = @sound.Audio::replay(sc, saved, now_ns=() => clock.val)
  b.mute(true)
  assert_true(b.alert() is Err(Muted))
  clock.val = 20UL
  b.mute(false)
  assert_false(b.replayed())
  assert_true(b.alert() is Err(Unsupported))
  assert_true(b.replayed())
  assert_true(b.alert() is Err(ReplayMismatch))
  assert_false(b.replayed())
  let bad = @sound.Audio::replay(sc, saved, now_ns=() => 21UL)
  bad.mute(true)
  assert_true(bad.alert() is Err(ReplayMismatch))
  sc.dispose()
  assert_true(a.alert() is Err(Closed))
  assert_eq(calls.val, 1)
}

///|
test "silent and replay ports never open a device, live mute restores the latest gain" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let opens = Ref(0)
  let closes = Ref(0)
  let gains = []
  let device : @signal.MediaPort = {
    base: Page,
    open: (_, _, _) => {
      opens.val += 1
      Some({
        control: (p, v, r) => gains.push((p, v, r)),
        seek: (_, _) => abort("seek"),
        changed: _ => abort("changed"),
        sample: () => abort("sample"),
        place: _ => abort("place"),
        close: () => closes.val += 1,
      })
    },
  }
  for
    a in [@sound.Audio::new(sc), @sound.Audio::replay(sc, [], now_ns=() => 0UL)] {
    let port = a.video_port(device)
    assert_true((port.open)(1L, "one", 1) is None)
  }
  assert_eq(opens.val, 0)
  let a = @sound.Audio::new(
    sc,
    port=@sound.Port::new(() => abort("unexpected bell")),
  )
  let port = a.video_port(device)
  let p = (port.open)(1L, "one", 1).unwrap()
  (p.control)(true, 0.8, 1.5)
  a.mute(true)
  (p.control)(true, 0.2, 1.0)
  let q = (port.open)(1L, "two", 1).unwrap()
  (q.control)(false, 0.4, 1.0)
  (q.close)()
  a.mute(false)
  assert_true(
    gains ==
    [
      (true, 0.8, 1.5),
      (true, 0.0, 1.5),
      (true, 0.0, 1.0),
      (false, 0.0, 1.0),
      (true, 0.2, 1.0),
    ],
  )
  sc.dispose()
  (p.close)()
  assert_false((p.changed)(0))
  assert_true((p.sample)().error is Some(LoadFailed))
  assert_eq(closes.val, 2)
}

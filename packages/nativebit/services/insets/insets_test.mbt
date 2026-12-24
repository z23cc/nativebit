///|
test "decode reads hundredths and rejects junk" {
  let snap = @insets.decode("4700\n0\n3400\n0\n30000").unwrap()
  assert_eq(snap.top, 47.0)
  assert_eq(snap.bottom, 34.0)
  assert_eq(snap.keyboard, 300.0)
  assert_true(@insets.decode("1\n2\n3") is None)
  assert_true(@insets.decode("-1\n0\n0\n0\n0") is None)
  assert_true(@insets.decode("x\n0\n0\n0\n0") is None)
  assert_eq(@insets.Snapshot::zero().keyboard, 0.0)
}

///|
test "publish only notifies on change and watch follows" {
  let source = @insets.Source::new(@insets.Snapshot::zero())
  let sc = @signal.Scope::root(@signal.Graph::new())
  let window = source.watch(sc)
  let seen : Array[Double] = []
  let off = (source.changes().listen)(s => seen.push(s.keyboard))
  source.publish(@insets.Snapshot::zero())
  source.publish({ ..@insets.Snapshot::zero(), keyboard: 300.0, })
  source.publish({ ..@insets.Snapshot::zero(), keyboard: 300.0, })
  sc.graph().flush() |> ignore
  assert_eq(seen, [300.0])
  assert_eq(window.keyboard.get(), 300.0)
  assert_eq(window.top.get(), 0.0)
  off()
  sc.dispose()
  assert_eq(source.snapshot().keyboard, 300.0)
}

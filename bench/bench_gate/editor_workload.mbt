///|
priv struct BenchIme {
  discard : Int32
  preserved : Bool
  dispatches : Int32?
}

///|
fn bench_ime_dispatches(driver : @signal.SceneDriver) -> Int32 {
  let log = driver.dispatch_log()
  log.non_ime_dispatches() + log.l2()
}

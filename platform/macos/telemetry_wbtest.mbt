///|
test "scroll progress starts after the opening frame and stops on missing submits or input" {
  for missing_frame in [true, false] {
    let bench = RunBench::from_env(1UL)
    bench.close_at_ns = 100UL
    bench.last_progress = Some((0, 0))
    bench.on_submit(Accepted)
    bench.check_progress("start", 2UL)
    assert_eq(bench.close_at_ns, 100UL)
    bench.scroll_events += 3
    bench.on_submit(Accepted)
    bench.check_progress("sample", 10UL)
    assert_eq(bench.close_at_ns, 100UL)
    if missing_frame {
      bench.scroll_events += 1
      bench.on_submit(Retry)
    } else {
      bench.on_submit(Accepted)
    }
    bench.check_progress("sample", 20UL)
    assert_eq(bench.close_at_ns, 20UL)
  }
}

///|
test "ordinary runs keep the original deadline during an idle sample" {
  let bench = RunBench::from_env(1UL)
  bench.close_at_ns = 100UL
  bench.last_progress = None
  bench.check_progress("sample", 10UL)
  assert_eq(bench.close_at_ns, 100UL)
}

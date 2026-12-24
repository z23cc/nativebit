///|
test "sample blocks carry signed channels and release the codec once on end" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let mut state = 0L
  let mut closed = 0
  let port = @sound.Port::new(
    () => abort("output"),
    clips=() => abort("mixer"),
    decoder=_ => {
      Some(
        @sound.PcmSource::new(
          op => {
            match op {
              0 => state
              1 => 96000L
              2 => 3L
              3 => 123L
              _ => {
                closed += 1
                0L
              }
            }
          },
          _ => {
            state = -4L
            b"\x00\x80\xff\x7f\xff\xff"
          },
        ),
      )
    },
  )
  let job = port.decode_pcm(scope, b"fLaC").unwrap()
  assert_true(job.poll() is Err(NotReady))
  state = 1
  let p = job.poll().unwrap().unwrap()
  assert_eq(
    (p.frames, p.channels, p.rate, p.total_frames),
    (1, 3, 96000, Some(123L)),
  )
  assert_eq(p.sample(0, 0), Some(-32768))
  assert_eq(p.sample(0, 1), Some(32767))
  assert_eq(p.sample(0, 2), Some(-1))
  assert_eq(p.sample(0, 3), None)
  assert_eq(p.sample(-1, 0), None)
  assert_true(job.poll() is Ok(None))
  job.cancel()
  let cancelled = port.decode_pcm(scope, b"fLaC").unwrap()
  cancelled.cancel()
  assert_true(cancelled.poll() is Err(Closed))
  let late = port.decode_pcm(scope, b"fLaC").unwrap()
  scope.dispose()
  assert_true(late.poll() is Err(Closed))
  assert_eq(closed, 3)
}

///|
test "sample jobs reject bad metadata before reading and respect platform quotas" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let port = @sound.Port::new(() => abort("output"), max_bytes=4, decoder=_ => {
    Some(@sound.PcmSource::new(_ => 16385L, _ => abort("read")))
  })
  assert_true(port.decode_pcm(scope, b"") is Err(Invalid))
  assert_true(port.decode_pcm(scope, b"12345") is Err(Limit))
  assert_true(port.decode_pcm(scope, b"fLaC").unwrap().poll() is Err(Invalid))
  assert_eq(scope.child_count(), 0)
}

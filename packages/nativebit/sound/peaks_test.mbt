///|
/// A sample that differs from its neighbours and stays within ±1.
fn wobble(i : Int32) -> Float {
  Float::from_int(i * 7919 % 2001 - 1000) / 1000
}

///|
test "peaks of any range are those of its blocks, however the samples came in" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let frames = 128 * 300 + 50
  let samples = Array::makei(frames * 2, wobble)
  let whole = @sound.Peaks::new(scope)
  assert_eq(whole.seconds(), 0)
  assert_eq(whole.range(0, 1), None)
  assert_eq(whole.range(-0.1, 0.1), None)
  assert_true(whole.push(samples, channels=2, rate=12800) is Ok(_))
  let pieces = @sound.Peaks::new(scope)
  let mut at = 0
  for size in [1, 77, 128, 5000, frames] {
    let end = (at + size).min(frames)
    assert_true(
      pieces.push(samples[at * 2:end * 2], channels=2, rate=12800) is Ok(_),
    )
    at = end
  }
  assert_eq(pieces.seconds(), frames.to_double() / 12800)
  // A block is 10 ms at this rate.
  for (a, b) in [(0, 301), (0, 1), (300, 301), (3, 270), (64, 128), (5, 6)] {
    let mut low : Float = 1
    let mut high : Float = -1
    for i in (a * 256)..<(b * 256).min(samples.length()) {
      low = low.min(samples[i])
      high = high.max(samples[i])
    }
    let from = (a.to_double() + 0.25) / 100
    let to = (b.to_double() - 0.25) / 100
    assert_eq(whole.range(from, to), Some((low, high)))
    assert_eq(pieces.range(from, to), Some((low, high)))
  }
}

///|
test "peaks refuse another rate and odd samples, and take bad numbers as silence" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let peaks = @sound.Peaks::new(scope)
  assert_true(peaks.push([1, 2, 3], channels=2, rate=100) is Err(Invalid))
  assert_true(peaks.push([1], channels=0, rate=100) is Err(Invalid))
  assert_true(peaks.push([1], channels=1, rate=0) is Err(Invalid))
  let nan = 0.0 / 0.0
  let bad = Float::from_double(nan)
  let inf = Float::from_double(1.0 / 0.0)
  assert_true(peaks.push([bad, inf, 0.5], channels=1, rate=100) is Ok(_))
  assert_true(peaks.push([1], channels=1, rate=200) is Err(Invalid))
  assert_eq(peaks.range(0, 1), Some((0, 0.5)))
  for (from, to) in [(nan, 1.0), (0, nan), (1, 0), (-2, -1), (0.03, 1)] {
    assert_eq(peaks.range(from, to), None)
  }
  assert_eq(peaks.range(-1.0 / 0.0, 1.0 / 0.0), Some((0, 0.5)))
}

///|
test "peaks follow a decoder to its end" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let mut state = 0L
  let port = @sound.Port::new(() => abort("output"), decoder=_ => {
    Some(
      @sound.PcmSource::new(
        op => {
          match op {
            0 => state
            1 => 100L
            2 => 2L
            _ => 0L
          }
        },
        _ => {
          state = -4L
          b"\x00\x80\x00\x40"
        },
      ),
    )
  })
  let job = port.decode_pcm(scope, b"fLaC").unwrap()
  let peaks = @sound.Peaks::new(scope)
  assert_true(peaks.read(job) is Err(NotReady))
  state = 1
  assert_true(peaks.read(job) is Ok(true))
  assert_true(peaks.read(job) is Ok(false))
  assert_eq(peaks.range(0, 1), Some((-1, 0.5)))
}

///|
test "a long buffer is added over several turns and stops with its scope" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap().scope()
  let mut now = 0UL
  let turn = () => {
    now += 16
    driver.set_frame_time(now)
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  }
  let samples = Array::make(300000, Float::from_double(0.5))
  let peaks = @sound.Peaks::new(root)
  let left = @sound.Peaks::new(root)
  let gone = root.child()
  assert_true(
    peaks.build(root, driver, samples, channels=1, rate=1000) is Ok(_),
  )
  assert_true(left.build(gone, driver, samples, channels=1, rate=1000) is Ok(_))
  gone.dispose()
  assert_eq(peaks.seconds(), 262.144)
  for _ in 0..<3 {
    turn()
  }
  assert_eq(peaks.seconds(), 300)
  assert_eq(left.seconds(), 262.144)
  let more = Array::makei(3, _ => @sound.Peaks::new(root))
  let kept = root.cleanup_count()
  for p in more {
    p.build(root, driver, samples, channels=1, rate=1000) |> ignore
  }
  assert_true(root.cleanup_count() > kept)
  for _ in 0..<3 {
    turn()
  }
  assert_eq(root.cleanup_count(), kept)
}

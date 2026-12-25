///|
/// A device that keeps what it is given.
priv struct FakeStream {
  log : Array[String]
  heard : Array[Float]
  mut free : Int32
  mut ended : Bool
}

///|
fn FakeStream::port(self : FakeStream) -> @sound.StreamPort {
  @sound.stream_port((rate, channels, frames, gain) => {
    self.log.push("open \{rate} \{channels} \{frames} \{gain}")
    self.free = frames
    Some({
      output: () => Ready,
      run: on => self.log.push("run \{on}"),
      room: () => self.free,
      underruns: () => 3,
      ended: () => self.ended,
      write: samples => {
        for v in samples {
          self.heard.push(v)
        }
        self.free -= samples.length() / channels
      },
      finish: () => self.log.push("finish"),
      gain: v => self.log.push("gain \{v}"),
      close: () => self.log.push("close"),
    })
  })
}

///|
fn FakeStream::new() -> FakeStream {
  { log: [], heard: [], free: 0, ended: false, }
}

///|
test "a stream takes whole frames that fit and cleans them" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let audio = @sound.Audio::new(scope, port=@sound.Port::new(() => Ok(())))
  let fake = FakeStream::new()
  let s = audio.stream(scope, fake.port(), rate=8000, seconds=0.1).unwrap()
  assert_eq(s.room(), 800)
  let nan = Float::from_double(0.0 / 0.0)
  let inf = Float::from_double(1.0 / 0.0)
  assert_eq(s.write([nan, inf, -inf, 0.5, 0.25]), 2)
  assert_eq(fake.heard, [0, 1, -1, 0.5])
  assert_eq(s.write([]), 0)
  assert_eq(s.write([1]), 0)
  assert_eq(s.write(Array::make(2000, Float::from_int(0))), 798)
  assert_eq((s.room(), s.write([1, 1]), s.underruns()), (0, 0, 3))
  assert_eq(s.played(), 0)
  fake.free = 80
  assert_eq(s.played(), 0.01)
}

///|
test "a stream follows its volume, its group, mute, pause and its scope" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let audio = @sound.Audio::new(scope, port=@sound.Port::new(() => Ok(())))
  audio.set_group_volume(Music, 0.5).unwrap()
  let fake = FakeStream::new()
  let part = scope.child()
  let s = audio
    .stream(part, fake.port(), rate=48000, channels=1, volume=0.5)
    .unwrap()
  audio.set_group_volume(Effects, 0).unwrap()
  audio.mute(true)
  s.set_volume(1)
  audio.mute(false)
  s.set_volume(2)
  s.set_volume(0.0 / 0.0)
  s.pause(true)
  s.pause(true)
  s.pause(false)
  assert_false(s.ended())
  s.finish()
  assert_eq((s.room(), s.write([1]), s.ended()), (0, 0, false))
  fake.ended = true
  assert_true(s.ended() && s.ended())
  part.dispose()
  audio.mute(true)
  s.close()
  assert_eq((s.output(), s.ended(), s.played()), (Closed, true, 0))
  assert_eq(fake.log, [
    "open 48000 1 12000 0.25", "run true", "gain 0.25", "gain 0", "gain 0", "gain 0.5",
    "run false", "run true", "finish", "run false", "close",
  ])
}

///|
test "closed streams leave nothing in their scope" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let audio = @sound.Audio::new(scope, port=@sound.Port::new(() => Ok(())))
  let before = scope.cleanup_count()
  for _ in 0..<100 {
    audio.stream(scope, FakeStream::new().port(), rate=8000).unwrap().close()
  }
  assert_eq(scope.cleanup_count(), before)
}

///|
test "a stream refuses formats out of range, a closed scope and a host without one" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let audio = @sound.Audio::new(scope, port=@sound.Port::new(() => Ok(())))
  let none = @sound.stream_port((_, _, _, _) => None)
  let nan = 0.0 / 0.0
  assert_true(audio.stream(scope, none, rate=48000) is Err(Unsupported))
  for rate in [0, 7999, 96001] {
    assert_true(audio.stream(scope, none, rate~) is Err(Invalid))
  }
  for channels in [0, 3] {
    assert_true(
      audio.stream(scope, none, rate=48000, channels~) is Err(Invalid),
    )
  }
  for seconds in [nan, 0, 0.09, 11] {
    assert_true(audio.stream(scope, none, rate=48000, seconds~) is Err(Invalid))
  }
  assert_true(audio.stream(scope, none, rate=48000, volume=nan) is Err(Invalid))
  let gone = scope.child()
  gone.dispose()
  assert_true(audio.stream(gone, none, rate=48000) is Err(Closed))
}

///|
test "a simulated app plays streams by its clock and never opens a device" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let mut now = 0UL
  let audio = @sound.Audio::new(scope, now_ns=() => now)
  let s = audio
    .stream(
      scope,
      @sound.stream_port((_, _, _, _) => abort("device")),
      rate=8000,
    )
    .unwrap()
  now += 1000000000
  assert_eq(s.underruns(), 0)
  assert_eq(s.write(Array::make(3200, Float::from_int(0))), 1600)
  now += 100000000
  assert_eq((s.room(), s.played()), (1200, 0.1))
  s.pause(true)
  now += 1000000000
  s.pause(false)
  assert_eq((s.room(), s.underruns()), (1200, 0))
  now += 200000000
  assert_eq((s.room(), s.underruns()), (2000, 1))
  now += 200000000
  assert_eq(s.underruns(), 1)
  assert_eq(s.write([0, 0]), 1)
  s.finish()
  assert_false(s.ended())
  now += 1000000000
  assert_true(s.ended())
  assert_eq(s.underruns(), 1)
}
